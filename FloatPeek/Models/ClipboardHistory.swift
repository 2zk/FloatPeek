import AppKit
import CryptoKit
import Foundation

/// 履歴のタブ。テキストと画像は別々に記録し、別々の上限で古いものから消す
enum ClipboardHistoryKind: String, CaseIterable, Identifiable {
    case text
    case image

    var id: Self {
        self
    }

    var titleKey: String {
        switch self {
        case .text:
            return "Text"
        case .image:
            return "Images"
        }
    }
}

struct TextClip: Codable, Equatable, Identifiable {
    let id: UUID
    let text: String
    var copiedAt: Date

    /// 一覧に出す1行。前後の空白を除き、改行は空白にまとめる
    var preview: String {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

struct ImageClip: Codable, Equatable, Identifiable {
    let id: UUID
    /// 履歴フォルダの images 内のファイル名
    let fileName: String
    let pixelWidth: Int
    let pixelHeight: Int
    /// 同じ画像を重ねて記録しないための PNG の SHA-256
    let sha256: String
    var copiedAt: Date
}

/// クリップボードから読んだ画像を、記録できる形にしたもの。変換とハッシュ計算はメインスレッド外で行う
struct PreparedClipboardImage: Sendable {
    let pngData: Data
    let pixelWidth: Int
    let pixelHeight: Int
    let sha256: String

    /// PNG / TIFF などのデータを PNG に変換する。画像として読めなければ nil
    nonisolated static func prepare(from data: Data) -> PreparedClipboardImage? {
        guard let bitmap = NSBitmapImageRep(data: data),
              bitmap.pixelsWide > 0,
              bitmap.pixelsHigh > 0,
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            return nil
        }

        let digest = SHA256.hash(data: pngData)
        return PreparedClipboardImage(
            pngData: pngData,
            pixelWidth: bitmap.pixelsWide,
            pixelHeight: bitmap.pixelsHigh,
            sha256: digest.map { String(format: "%02x", $0) }.joined()
        )
    }
}

/// クリップボード履歴の保存先。テキストは JSON、画像は PNG ファイルと一覧の JSON で保存する
@MainActor
final class ClipboardHistoryStore: ObservableObject {
    static let shared = ClipboardHistoryStore(directory: ClipboardHistoryStore.defaultDirectory)

    nonisolated static let defaultTextLimit = 100
    nonisolated static let defaultImageLimit = 50
    nonisolated static let textLimitRange = 1...500
    nonisolated static let imageLimitRange = 1...200
    /// これより長いテキストは記録しない。巨大なログなどで履歴ファイルが膨らまないようにする
    static let maximumTextLength = 1_000_000

    nonisolated static var defaultDirectory: URL {
        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
        // Debug 構成はバンドル ID を分けているので、履歴も配布版と混ざらないよう分ける
        let isDebugBuild = Bundle.main.bundleIdentifier?.hasSuffix(".debug") == true
        return applicationSupport
            .appendingPathComponent(isDebugBuild ? "FloatPeek Debug" : "FloatPeek", isDirectory: true)
            .appendingPathComponent("ClipboardHistory", isDirectory: true)
    }

    /// 新しいものが先頭
    @Published private(set) var textClips: [TextClip] = []
    @Published private(set) var imageClips: [ImageClip] = []
    private(set) var textLimit = ClipboardHistoryStore.defaultTextLimit
    private(set) var imageLimit = ClipboardHistoryStore.defaultImageLimit

    let directory: URL
    let imagesDirectory: URL
    private let fileManager = FileManager.default

    private var textFileURL: URL {
        directory.appendingPathComponent("text.json")
    }

    private var imageListFileURL: URL {
        directory.appendingPathComponent("images.json")
    }

    init(directory: URL) {
        self.directory = directory
        imagesDirectory = directory.appendingPathComponent("images", isDirectory: true)
        load()
    }

    func imageURL(for clip: ImageClip) -> URL {
        imagesDirectory.appendingPathComponent(clip.fileName)
    }

    nonisolated static func clampedTextLimit(_ limit: Int) -> Int {
        min(max(limit, textLimitRange.lowerBound), textLimitRange.upperBound)
    }

    nonisolated static func clampedImageLimit(_ limit: Int) -> Int {
        min(max(limit, imageLimitRange.lowerBound), imageLimitRange.upperBound)
    }

    func setLimits(text: Int, image: Int) {
        textLimit = Self.clampedTextLimit(text)
        imageLimit = Self.clampedImageLimit(image)
        if textClips.count > textLimit {
            textClips = Array(textClips.prefix(textLimit))
            saveTextClips()
        }
        trimImageClips()
    }

    // MARK: - 追加

    /// 空白だけのものと長すぎるものは記録しない。同じテキストは先頭へ移す
    func addText(_ text: String, date: Date = Date()) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              text.utf16.count <= Self.maximumTextLength else {
            return
        }

        if let index = textClips.firstIndex(where: { $0.text == text }) {
            var clip = textClips.remove(at: index)
            clip.copiedAt = date
            textClips.insert(clip, at: 0)
        } else {
            textClips.insert(TextClip(id: UUID(), text: text, copiedAt: date), at: 0)
            if textClips.count > textLimit {
                textClips.removeLast(textClips.count - textLimit)
            }
        }
        saveTextClips()
    }

    /// 同じ画像（PNG のハッシュが同じ）はファイルを書かずに先頭へ移す。書き込みに失敗したら記録しない
    @discardableResult
    func addImage(_ image: PreparedClipboardImage, date: Date = Date()) -> Bool {
        if let index = imageClips.firstIndex(where: { $0.sha256 == image.sha256 }) {
            var clip = imageClips.remove(at: index)
            clip.copiedAt = date
            imageClips.insert(clip, at: 0)
            saveImageClips()
            return true
        }

        let id = UUID()
        let clip = ImageClip(
            id: id,
            fileName: "\(id.uuidString).png",
            pixelWidth: image.pixelWidth,
            pixelHeight: image.pixelHeight,
            sha256: image.sha256,
            copiedAt: date
        )
        do {
            try fileManager.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
            try image.pngData.write(to: imageURL(for: clip), options: .atomic)
        } catch {
            NSLog("FloatPeek: failed to save clipboard image. %@", error.localizedDescription)
            return false
        }

        imageClips.insert(clip, at: 0)
        trimImageClips()
        saveImageClips()
        return true
    }

    // MARK: - 並べ替え・削除

    /// 履歴から貼り付けた項目を、Clipy と同じく先頭へ移す
    func moveToTop(_ item: ClipboardHistoryItem, date: Date = Date()) {
        switch item {
        case .text(let clip):
            guard let index = textClips.firstIndex(where: { $0.id == clip.id }) else {
                return
            }
            var clip = textClips.remove(at: index)
            clip.copiedAt = date
            textClips.insert(clip, at: 0)
            saveTextClips()
        case .image(let clip):
            guard let index = imageClips.firstIndex(where: { $0.id == clip.id }) else {
                return
            }
            var clip = imageClips.remove(at: index)
            clip.copiedAt = date
            imageClips.insert(clip, at: 0)
            saveImageClips()
        }
    }

    func remove(_ item: ClipboardHistoryItem) {
        switch item {
        case .text(let clip):
            textClips.removeAll { $0.id == clip.id }
            saveTextClips()
        case .image(let clip):
            imageClips.removeAll { $0.id == clip.id }
            try? fileManager.removeItem(at: imageURL(for: clip))
            saveImageClips()
        }
    }

    func removeAll() {
        textClips = []
        imageClips = []
        try? fileManager.removeItem(at: imagesDirectory)
        saveTextClips()
        saveImageClips()
    }

    // MARK: - 保存・読み込み

    private func trimImageClips() {
        guard imageClips.count > imageLimit else {
            return
        }

        let removedClips = imageClips[imageLimit...]
        for clip in removedClips {
            try? fileManager.removeItem(at: imageURL(for: clip))
        }
        imageClips.removeLast(removedClips.count)
        saveImageClips()
    }

    /// 壊れた JSON は空の履歴として扱う。一覧にあってファイルがない画像と、一覧にない画像ファイルは捨てる
    private func load() {
        let decoder = JSONDecoder()
        if let data = try? Data(contentsOf: textFileURL),
           let clips = try? decoder.decode([TextClip].self, from: data) {
            textClips = clips
        }

        if let data = try? Data(contentsOf: imageListFileURL),
           let clips = try? decoder.decode([ImageClip].self, from: data) {
            imageClips = clips.filter { fileManager.fileExists(atPath: imageURL(for: $0).path) }
        }

        let knownFileNames = Set(imageClips.map(\.fileName))
        let storedFileNames = (try? fileManager.contentsOfDirectory(atPath: imagesDirectory.path)) ?? []
        for fileName in storedFileNames where !knownFileNames.contains(fileName) {
            try? fileManager.removeItem(at: imagesDirectory.appendingPathComponent(fileName))
        }
    }

    private func saveTextClips() {
        write(textClips, to: textFileURL)
    }

    private func saveImageClips() {
        write(imageClips, to: imageListFileURL)
    }

    private func write<Value: Encodable>(_ value: Value, to url: URL) {
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: url, options: .atomic)
        } catch {
            NSLog("FloatPeek: failed to save clipboard history. %@", error.localizedDescription)
        }
    }
}

/// ポップアップで選ぶ1項目
enum ClipboardHistoryItem: Equatable, Identifiable {
    case text(TextClip)
    case image(ImageClip)

    var id: UUID {
        switch self {
        case .text(let clip):
            return clip.id
        case .image(let clip):
            return clip.id
        }
    }
}

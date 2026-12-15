import AppKit
import CryptoKit
import Foundation

/// 履歴のタブ。テキストと画像は別々に記録し、別々の上限で古いものから消す
enum ClipboardHistoryKind: String, CaseIterable, Identifiable {
    case text
    case image
    /// 履歴ではなく、自分で登録した定型文（SnippetStore）
    case snippet

    var id: Self {
        self
    }

    var titleKey: String {
        switch self {
        case .text:
            return "Text"
        case .image:
            return "Images"
        case .snippet:
            return "Snippets"
        }
    }
}

struct TextClip: Codable, Equatable, Identifiable {
    let id: UUID
    let text: String
    var copiedAt: Date

    /// 一覧に出す1行。前後の空白を除き、改行は空白にまとめる
    var preview: String {
        preview(maximumLength: .max)
    }

    /// `preview` の先頭部分。`maximumLength` 文字を超えた時点で読むのをやめるので、長いテキストでも軽い。
    /// 続きがあれば `maximumLength` より長い文字列を返すので、呼び出し側で省略記号を付けられる
    func preview(maximumLength: Int) -> String {
        var result = ""
        var resultCount = 0
        var line = ""
        // 行頭の空白を除いた文字数
        var lineCount = 0

        func appendLine() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            line = ""
            lineCount = 0
            guard !trimmed.isEmpty else {
                return
            }
            if !result.isEmpty {
                result.append(" ")
                resultCount += 1
            }
            result += trimmed
            resultCount += trimmed.count
        }

        for character in text {
            if character.isNewline {
                appendLine()
                if resultCount > maximumLength {
                    break
                }
                continue
            }
            line.append(character)
            if lineCount > 0 || !character.isWhitespace {
                lineCount += 1
            }
            // 空白でない文字で数えれば、行末の空白を削っても長さは変わらない。
            // 長さを超えたことが確かなところでだけ読むのをやめ、呼び出し側が省略記号を付けられるようにする
            if !character.isWhitespace,
               resultCount + (result.isEmpty ? 0 : 1) + lineCount > maximumLength {
                break
            }
        }
        appendLine()
        return result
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

    /// これより大きい画像ファイルは読まない。巨大なファイルで変換が長引いたり、メモリを使い切ったりしないようにする
    nonisolated static let maximumFileSize = 100 * 1024 * 1024

    /// 画像ファイルを読んで PNG に変換する。普通のファイルでない、大きすぎる、画像として読めなければ nil
    nonisolated static func prepare(contentsOf url: URL) -> PreparedClipboardImage? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let fileSize = values.fileSize,
              fileSize <= maximumFileSize,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return nil
        }
        return prepare(from: data)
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
    /// 同じ内容をもう一度コピーしたときの扱い
    var duplicateHandling: ClipboardDuplicateHandling = .moveToTop
    /// 履歴から貼り付けた項目を先頭へ移すか
    var sortOrder: ClipboardHistorySortOrder = .lastUsed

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

    /// 空白だけのものと長すぎるものは記録しない。同じテキストの扱いは `duplicateHandling` に従う
    func addText(_ text: String, date: Date = Date()) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              text.utf16.count <= Self.maximumTextLength else {
            return
        }

        if let index = textClips.firstIndex(where: { $0.text == text }) {
            switch duplicateHandling {
            case .ignore:
                return
            case .moveToTop:
                var clip = textClips.remove(at: index)
                clip.copiedAt = date
                textClips.insert(clip, at: 0)
                saveTextClips()
                return
            case .keepBoth:
                break
            }
        }

        textClips.insert(TextClip(id: UUID(), text: text, copiedAt: date), at: 0)
        if textClips.count > textLimit {
            textClips.removeLast(textClips.count - textLimit)
        }
        saveTextClips()
    }

    /// 同じ画像（PNG のハッシュが同じ）の扱いは `duplicateHandling` に従う。
    /// 別の項目として残すときは、消すときに互いを巻き込まないようファイルも別にする。書き込みに失敗したら記録しない
    @discardableResult
    func addImage(_ image: PreparedClipboardImage, date: Date = Date()) -> Bool {
        if let index = imageClips.firstIndex(where: { $0.sha256 == image.sha256 }) {
            switch duplicateHandling {
            case .ignore:
                return true
            case .moveToTop:
                var clip = imageClips.remove(at: index)
                clip.copiedAt = date
                imageClips.insert(clip, at: 0)
                saveImageClips()
                return true
            case .keepBoth:
                break
            }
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

    /// 履歴から貼り付けた。並び順が「最終使用日」なら先頭へ移す
    func recordUse(of item: ClipboardHistoryItem, date: Date = Date()) {
        guard sortOrder == .lastUsed else {
            return
        }
        moveToTop(item, date: date)
    }

    /// 項目を先頭へ移し、日時を新しくする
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

    /// クリップボードに載っていた画像（PNG / TIFF のデータ）と同じ画像を、履歴からすべて外す。
    /// 記録時と同じ変換でハッシュを求めるので、変換はメインスレッド外で行う
    func forgetImage(matching data: Data) async {
        let prepared = await Task.detached(priority: .utility) {
            PreparedClipboardImage.prepare(from: data)
        }.value
        guard let prepared else {
            return
        }
        for clip in imageClips where clip.sha256 == prepared.sha256 {
            remove(.image(clip))
        }
    }

    /// 全消去のたびに進む。消去前に始めた画像の変換結果を捨てるのに使う
    private(set) var removalGeneration = 0

    func removeAll() {
        removalGeneration += 1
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

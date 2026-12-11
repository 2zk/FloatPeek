import CoreGraphics
import Foundation
import UniformTypeIdentifiers

/// スクリーンショットを保存するファイル形式
enum ScreenshotFileFormat: String, CaseIterable, Identifiable, Sendable {
    case png
    case jpeg

    static let defaultFormat: ScreenshotFileFormat = .png

    var id: String { rawValue }

    var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        }
    }

    var utType: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        }
    }

    /// 形式の名前は固有名詞なので翻訳しない
    var displayName: String {
        switch self {
        case .png: "PNG"
        case .jpeg: "JPEG"
        }
    }

    /// JPEG の画質。PNG は可逆なので nil
    var compressionQuality: CGFloat? {
        switch self {
        case .png: nil
        case .jpeg: 0.9
        }
    }
}

/// スクリーンショットの切り抜き範囲、保存先、ファイル名を決める計算（画面や OS に依存しない）
enum ScreenshotGeometry {
    /// これより小さいドラッグはクリックとみなして撮影しない（ポイント）
    static let minimumSelectionSize: CGFloat = 3

    /// ドラッグの始点と現在位置から、画面内に収めた選択範囲（左上原点のポイント）を作る
    static func selectionRect(from start: CGPoint, to end: CGPoint, in bounds: CGRect) -> CGRect {
        let clampedEnd = CGPoint(
            x: min(max(end.x, bounds.minX), bounds.maxX),
            y: min(max(end.y, bounds.minY), bounds.maxY)
        )
        return CGRect(
            x: min(start.x, clampedEnd.x),
            y: min(start.y, clampedEnd.y),
            width: abs(clampedEnd.x - start.x),
            height: abs(clampedEnd.y - start.y)
        )
    }

    /// 画面のポイントに対する撮影画像の画素の倍率。Retina なら 2
    static func scale(screenSize: CGSize, imageSize: CGSize) -> CGFloat {
        guard screenSize.width > 0 else {
            return 1
        }
        return imageSize.width / screenSize.width
    }

    /// 選択範囲（画面内の左上原点のポイント）を撮影画像の画素範囲に変える。小さすぎる選択は nil
    static func pixelRect(forSelection selection: CGRect, screenSize: CGSize, imageSize: CGSize) -> CGRect? {
        let rect = selection.standardized
        guard rect.width >= minimumSelectionSize,
              rect.height >= minimumSelectionSize,
              screenSize.width > 0,
              screenSize.height > 0 else {
            return nil
        }

        let scaleX = imageSize.width / screenSize.width
        let scaleY = imageSize.height / screenSize.height
        let minX = floor(rect.minX * scaleX)
        let minY = floor(rect.minY * scaleY)
        let maxX = ceil(rect.maxX * scaleX)
        let maxY = ceil(rect.maxY * scaleY)
        let pixelRect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            .intersection(CGRect(origin: .zero, size: imageSize))

        guard !pixelRect.isNull, pixelRect.width >= 1, pixelRect.height >= 1 else {
            return nil
        }
        return pixelRect
    }

    /// 保存先: 設定したフォルダ、なければ表示中のタブのフォルダ、なければ最初のフォルダタブ、それもなければデスクトップ。
    /// 表示中のタブを優先するのは、撮った画像がすぐ一覧に出るようにするため
    static func resolveFolder(
        customPath: String,
        tabs: [FolderTab],
        selectedTabID: FolderTab.ID?,
        homeDirectory: URL
    ) -> URL {
        let trimmedPath = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedPath.isEmpty {
            return URL(fileURLWithPath: trimmedPath, isDirectory: true)
        }
        if let selectedFolder = tabs.first(where: { $0.id == selectedTabID })?.folderURL {
            return selectedFolder
        }
        if let tabFolder = tabs.lazy.compactMap(\.folderURL).first {
            return tabFolder
        }
        return homeDirectory.appendingPathComponent("Desktop", isDirectory: true)
    }

    /// 既定のファイル名の書式。「Screenshot 2026-12-11 13.05.12」のような、並べると撮影順になる名前になる
    static let defaultFileNameTemplate = "Screenshot {date} {time}"
    /// 拡張子を除いた名前の上限（UTF-8 のバイト数）。APFS の上限 255 バイトに「 99999.jpg」の余地を残す
    static let maxBaseNameUTF8Length = 200
    /// `{seq}` で探す番号の上限。これを超えたら「 2」「 3」を付ける方式に切り替える
    static let maxSequenceNumber = 9999

    /// 既定の書式で作った名前（拡張子なし）
    static func baseFileName(for date: Date, timeZone: TimeZone = .current) -> String {
        baseFileName(template: defaultFileNameTemplate, date: date, sequence: 1, timeZone: timeZone)
    }

    /// 書式の `{date}`、`{time}`、`{seq}` を置き換え、ファイル名に使えない文字を整えた名前（拡張子なし）。
    /// 置き換え文字は大文字小文字を区別せず、知らない `{…}` はそのまま残す。結果が空なら既定の書式で作る
    static func baseFileName(
        template: String,
        date: Date,
        sequence: Int,
        timeZone: TimeZone = .current
    ) -> String {
        baseFileName(template: template, stamp: Timestamp(date: date, timeZone: timeZone), sequence: sequence)
    }

    /// 展開に使う日付と時刻の文字列。連番を探す間は同じ値なので、DateFormatter を作るのは 1 回だけにする
    private struct Timestamp {
        let date: String
        let time: String

        init(date: Date, timeZone: TimeZone) {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = timeZone
            formatter.dateFormat = "yyyy-MM-dd"
            self.date = formatter.string(from: date)
            formatter.dateFormat = "HH.mm.ss"
            self.time = formatter.string(from: date)
        }
    }

    private static func baseFileName(template: String, stamp: Timestamp, sequence: Int) -> String {
        let name = sanitizedFileName(expand(template: template, stamp: stamp, sequence: sequence))
        if !name.isEmpty {
            return name
        }
        return sanitizedFileName(expand(template: defaultFileNameTemplate, stamp: stamp, sequence: sequence))
    }

    /// ファイル名として問題のある文字を除く。`/` と `:` は「-」に、先頭の「.」（隠しファイルになる）と末尾の「.」や空白は削る
    static func sanitizedFileName(_ name: String) -> String {
        var result = String(String.UnicodeScalarView(
            name.unicodeScalars.compactMap { scalar -> Unicode.Scalar? in
                if scalar == "/" || scalar == ":" {
                    return "-"
                }
                if isRemovedFromFileName(scalar) {
                    return nil
                }
                return scalar
            }
        ))
        result = trimmedEdges(result)

        if result.utf8.count > maxBaseNameUTF8Length {
            var truncated = ""
            var length = 0
            for character in result {
                let characterLength = String(character).utf8.count
                if length + characterLength > maxBaseNameUTF8Length {
                    break
                }
                truncated.append(character)
                length += characterLength
            }
            result = trimmedEdges(truncated)
        }
        return result
    }

    /// 保存するファイルの場所。`{seq}` があれば空いている最小の番号を使い、なければ同名に「 2」「 3」を付ける
    static func outputURL(
        in folderURL: URL,
        template: String = defaultFileNameTemplate,
        format: ScreenshotFileFormat = .png,
        date: Date,
        timeZone: TimeZone = .current,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> URL {
        func fileURL(_ baseName: String) -> URL {
            folderURL.appendingPathComponent("\(baseName).\(format.fileExtension)", isDirectory: false)
        }
        let stamp = Timestamp(date: date, timeZone: timeZone)
        func name(_ sequence: Int) -> String {
            baseFileName(template: template, stamp: stamp, sequence: sequence)
        }

        let firstName = name(1)
        // 展開結果で判定するので、書式に {seq} があっても切り詰めで消えた場合は番号を探さない
        if firstName != name(2) {
            var previousName: String?
            for sequence in 1...maxSequenceNumber {
                let candidateName = name(sequence)
                // 桁が増えて切り詰められ、前と同じ名前になったら、それ以上の番号は試しても同じになる
                if candidateName == previousName {
                    break
                }
                previousName = candidateName
                let candidate = fileURL(candidateName)
                if !fileExists(candidate) {
                    return candidate
                }
            }
        }

        var candidate = fileURL(firstName)
        var number = 2
        while fileExists(candidate) {
            candidate = fileURL("\(firstName) \(number)")
            number += 1
        }
        return candidate
    }

    /// 置き換え文字を 1 回の走査で展開する（置き換えた結果をもう一度解釈しない）
    private static func expand(template: String, stamp: Timestamp, sequence: Int) -> String {
        var result = ""
        var remainder = Substring(template)
        while let openIndex = remainder.firstIndex(of: "{") {
            result += remainder[..<openIndex]
            let afterOpen = remainder.index(after: openIndex)
            guard let closeIndex = remainder[afterOpen...].firstIndex(of: "}") else {
                remainder = remainder[openIndex...]
                break
            }
            let token = remainder[afterOpen..<closeIndex].lowercased()
            switch token {
            case "date":
                result += stamp.date
            case "time":
                result += stamp.time
            case "seq":
                result += String(format: "%03d", sequence)
            default:
                // 知らない置き換え文字は文字のまま残す。「{」の直後から読み直し、「{x{date}」の {date} も展開する
                result += "{"
                remainder = remainder[afterOpen...]
                continue
            }
            remainder = remainder[remainder.index(after: closeIndex)...]
        }
        result += remainder
        return result
    }

    /// 制御文字（Cc）、改行、文字の向きを変える制御文字は除く。絵文字をつなぐ ZWJ などの書式文字は残す
    private static func isRemovedFromFileName(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.generalCategory == .control
            || scalar.properties.generalCategory == .lineSeparator
            || scalar.properties.generalCategory == .paragraphSeparator {
            return true
        }
        switch scalar.value {
        case 0x202A...0x202E, 0x2066...0x2069:
            return true
        default:
            return false
        }
    }

    /// 先頭の「.」と空白、末尾の「.」と空白を削る。結合文字が続く「.」も見逃さないよう、Unicode スカラー単位で見る
    private static func trimmedEdges(_ name: String) -> String {
        func isTrimmed(_ scalar: Unicode.Scalar) -> Bool {
            scalar == "." || scalar.properties.isWhitespace
        }
        var scalars = Substring(name).unicodeScalars
        while let first = scalars.first, isTrimmed(first) {
            scalars = scalars.dropFirst()
        }
        while let last = scalars.last, isTrimmed(last) {
            scalars = scalars.dropLast()
        }
        return String(scalars)
    }
}

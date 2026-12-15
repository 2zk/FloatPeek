import Foundation

/// 同じ内容をもう一度コピーしたときの扱い。
/// Clipy の「重複した履歴をコピーする」「古い履歴を削除して置き換える」の組み合わせに当たる
enum ClipboardDuplicateHandling: Equatable {
    /// 記録しない。履歴の並びも変えない
    case ignore
    /// 古い方を消して先頭へ移す
    case moveToTop
    /// 古い方を残したまま、別の項目として先頭に足す
    case keepBoth
}

/// 履歴の並び順。Clipy の「最終使用日」と、コピーした順に当たる
enum ClipboardHistorySortOrder: String, CaseIterable, Identifiable {
    /// 履歴から貼り付けた項目も先頭へ移す
    case lastUsed
    /// コピーした順のまま。履歴から貼り付けても並びを変えない
    case copied

    var id: Self {
        self
    }

    var titleKey: String {
        switch self {
        case .lastUsed:
            return "Last Used"
        case .copied:
            return "Date Copied"
        }
    }
}

/// 履歴の定期削除の間隔
enum ClipboardHistoryClearInterval: Int, CaseIterable, Identifiable {
    case fifteenMinutes = 15
    case thirtyMinutes = 30
    case oneHour = 60
    case threeHours = 180
    case sixHours = 360
    case twelveHours = 720
    case oneDay = 1_440

    var id: Self {
        self
    }

    var timeInterval: TimeInterval {
        TimeInterval(rawValue * 60)
    }

    var titleKey: String {
        switch self {
        case .fifteenMinutes:
            return "Every 15 minutes"
        case .thirtyMinutes:
            return "Every 30 minutes"
        case .oneHour:
            return "Every hour"
        case .threeHours:
            return "Every 3 hours"
        case .sixHours:
            return "Every 6 hours"
        case .twelveHours:
            return "Every 12 hours"
        case .oneDay:
            return "Every day"
        }
    }
}

/// クリップボード履歴の記録と表示の細かな設定。Clipy の「一般」「メニュー」の設定に当たる
struct ClipboardHistoryOptions: Equatable {
    // MARK: 記録と貼り付け

    /// 重複した履歴をコピーする（オフなら同じ内容のコピーは記録しない）
    var recordsDuplicates = true
    /// 古い履歴を削除して置き換える（オフなら古い方も残す）
    var replacesDuplicates = true
    var sortOrder: ClipboardHistorySortOrder = .lastUsed
    /// 選んだ後に前面のアプリへ貼り付ける。オフならクリップボードへ戻すだけ
    var pastesAfterChoosing = true
    /// Finder でコピーした画像ファイルを、中身の画像として記録する
    var recordsFinderImageFiles = true
    var clearsOnQuit = false
    var clearsPeriodically = false
    var clearInterval: ClipboardHistoryClearInterval = .oneHour

    // MARK: 一覧の表示

    /// 最上位に並べる件数。これを超えた分はフォルダにまとめる。0 ならすべてフォルダにまとめる
    var inlineItemCount = 10
    /// フォルダ1つに入れる件数
    var folderItemCount = 10
    /// 一覧に出すテキストの最大文字数
    var maximumTitleLength = 40
    var showsIcons = true
    var showsNumbers = true
    var numbersStartAtZero = false
    /// 数字キーで番号の項目を選ぶ
    var usesNumberKeys = true
    /// ショートカットで開いたときに先頭の項目を選んでおく。オフなら何も選ばず、↑ で最後の項目へ移れる
    var selectsFirstItemOnOpen = true
    var showsClearHistoryItem = true
    var confirmsBeforeClearing = true
    var showsToolTips = true
    var maximumToolTipLength = 200
    var showsImagePreviews = true
    var imagePreviewWidth = 100
    var imagePreviewHeight = 64
    /// #RRGGBB などのカラーコードに色見本を添える
    var showsColorCodePreviews = true

    static let inlineItemCountRange = 0...100
    static let folderItemCountRange = 1...100
    static let titleLengthRange = 1...200
    static let toolTipLengthRange = 1...10_000
    /// パネルの幅（360pt）に収まる範囲にする
    static let imagePreviewWidthRange = 16...280
    static let imagePreviewHeightRange = 16...200

    var duplicateHandling: ClipboardDuplicateHandling {
        guard recordsDuplicates else {
            return .ignore
        }
        return replacesDuplicates ? .moveToTop : .keepBoth
    }

    /// 数値を範囲内に収めたもの
    func clamped() -> ClipboardHistoryOptions {
        var options = self
        options.inlineItemCount = Self.clamp(inlineItemCount, to: Self.inlineItemCountRange)
        options.folderItemCount = Self.clamp(folderItemCount, to: Self.folderItemCountRange)
        options.maximumTitleLength = Self.clamp(maximumTitleLength, to: Self.titleLengthRange)
        options.maximumToolTipLength = Self.clamp(maximumToolTipLength, to: Self.toolTipLengthRange)
        options.imagePreviewWidth = Self.clamp(imagePreviewWidth, to: Self.imagePreviewWidthRange)
        options.imagePreviewHeight = Self.clamp(imagePreviewHeight, to: Self.imagePreviewHeightRange)
        return options
    }

    // MARK: 表示用の値

    /// 履歴の位置（0 始まり）に付ける番号。番号を出さない設定なら nil
    func numberLabel(forIndex index: Int) -> String? {
        guard showsNumbers else {
            return nil
        }
        return String(index + (numbersStartAtZero ? 0 : 1))
    }

    /// 押した数字キー（0〜9）で選ぶ履歴の位置。数字キーを使わない設定か、当たる項目がなければ nil
    func itemIndex(forNumberKey digit: Int) -> Int? {
        guard usesNumberKeys, (0...9).contains(digit) else {
            return nil
        }
        if numbersStartAtZero {
            return digit
        }
        return digit == 0 ? nil : digit - 1
    }

    /// 数字キーで選べる範囲の表示（例: 1–9）。数字キーを使わない設定なら nil
    var numberKeyRangeLabel: String? {
        guard usesNumberKeys else {
            return nil
        }
        return numbersStartAtZero ? "0–9" : "1–9"
    }

    /// 一覧に出すテキスト。改行を空白にまとめ、最大文字数を超えた分は … にする
    func title(for clip: TextClip) -> String {
        Self.truncated(clip.preview(maximumLength: maximumTitleLength), to: maximumTitleLength)
    }

    /// ツールチップに出す全文。出さない設定なら nil
    func toolTip(for clip: TextClip) -> String? {
        guard showsToolTips else {
            return nil
        }
        return Self.truncated(clip.text, to: maximumToolTipLength)
    }

    /// フォルダの名前（例: 11 – 20）。番号を出さない設定でも位置がわかるよう番号の範囲で示す
    func folderTitle(for range: Range<Int>) -> String {
        let offset = numbersStartAtZero ? 0 : 1
        return "\(range.lowerBound + offset) – \(range.upperBound - 1 + offset)"
    }

    // MARK: 保存

    private enum Key {
        static let recordsDuplicates = "clipboardRecordsDuplicates"
        static let replacesDuplicates = "clipboardReplacesDuplicates"
        static let sortOrder = "clipboardHistorySortOrder"
        static let pastesAfterChoosing = "clipboardPastesAfterChoosing"
        static let recordsFinderImageFiles = "clipboardRecordsFinderImageFiles"
        static let clearsOnQuit = "clipboardClearsHistoryOnQuit"
        static let clearsPeriodically = "clipboardClearsHistoryPeriodically"
        static let clearInterval = "clipboardHistoryClearIntervalMinutes"
        static let inlineItemCount = "clipboardInlineItemCount"
        static let folderItemCount = "clipboardFolderItemCount"
        static let maximumTitleLength = "clipboardMaximumTitleLength"
        static let showsIcons = "clipboardShowsIcons"
        static let showsNumbers = "clipboardShowsNumbers"
        static let numbersStartAtZero = "clipboardNumbersStartAtZero"
        static let usesNumberKeys = "clipboardUsesNumberKeys"
        static let selectsFirstItemOnOpen = "clipboardSelectsFirstItemOnOpen"
        static let showsClearHistoryItem = "clipboardShowsClearHistoryItem"
        static let confirmsBeforeClearing = "clipboardConfirmsBeforeClearing"
        static let showsToolTips = "clipboardShowsToolTips"
        static let maximumToolTipLength = "clipboardMaximumToolTipLength"
        static let showsImagePreviews = "clipboardShowsImagePreviews"
        static let imagePreviewWidth = "clipboardImagePreviewWidth"
        static let imagePreviewHeight = "clipboardImagePreviewHeight"
        static let showsColorCodePreviews = "clipboardShowsColorCodePreviews"
    }

    /// 保存されていない項目と知らない値は既定値にする
    static func load(from userDefaults: PreferencesStoring = AppEnvironment.preferences) -> ClipboardHistoryOptions {
        let defaults = ClipboardHistoryOptions()
        func bool(_ key: String, _ defaultValue: Bool) -> Bool {
            userDefaults.object(forKey: key) as? Bool ?? defaultValue
        }
        func int(_ key: String, _ defaultValue: Int) -> Int {
            userDefaults.object(forKey: key) as? Int ?? defaultValue
        }

        var options = ClipboardHistoryOptions()
        options.recordsDuplicates = bool(Key.recordsDuplicates, defaults.recordsDuplicates)
        options.replacesDuplicates = bool(Key.replacesDuplicates, defaults.replacesDuplicates)
        options.sortOrder = userDefaults.string(forKey: Key.sortOrder)
            .flatMap(ClipboardHistorySortOrder.init(rawValue:)) ?? defaults.sortOrder
        options.pastesAfterChoosing = bool(Key.pastesAfterChoosing, defaults.pastesAfterChoosing)
        options.recordsFinderImageFiles = bool(Key.recordsFinderImageFiles, defaults.recordsFinderImageFiles)
        options.clearsOnQuit = bool(Key.clearsOnQuit, defaults.clearsOnQuit)
        options.clearsPeriodically = bool(Key.clearsPeriodically, defaults.clearsPeriodically)
        options.clearInterval = (userDefaults.object(forKey: Key.clearInterval) as? Int)
            .flatMap(ClipboardHistoryClearInterval.init(rawValue:)) ?? defaults.clearInterval
        options.inlineItemCount = int(Key.inlineItemCount, defaults.inlineItemCount)
        options.folderItemCount = int(Key.folderItemCount, defaults.folderItemCount)
        options.maximumTitleLength = int(Key.maximumTitleLength, defaults.maximumTitleLength)
        options.showsIcons = bool(Key.showsIcons, defaults.showsIcons)
        options.showsNumbers = bool(Key.showsNumbers, defaults.showsNumbers)
        options.numbersStartAtZero = bool(Key.numbersStartAtZero, defaults.numbersStartAtZero)
        options.usesNumberKeys = bool(Key.usesNumberKeys, defaults.usesNumberKeys)
        options.selectsFirstItemOnOpen = bool(Key.selectsFirstItemOnOpen, defaults.selectsFirstItemOnOpen)
        options.showsClearHistoryItem = bool(Key.showsClearHistoryItem, defaults.showsClearHistoryItem)
        options.confirmsBeforeClearing = bool(Key.confirmsBeforeClearing, defaults.confirmsBeforeClearing)
        options.showsToolTips = bool(Key.showsToolTips, defaults.showsToolTips)
        options.maximumToolTipLength = int(Key.maximumToolTipLength, defaults.maximumToolTipLength)
        options.showsImagePreviews = bool(Key.showsImagePreviews, defaults.showsImagePreviews)
        options.imagePreviewWidth = int(Key.imagePreviewWidth, defaults.imagePreviewWidth)
        options.imagePreviewHeight = int(Key.imagePreviewHeight, defaults.imagePreviewHeight)
        options.showsColorCodePreviews = bool(Key.showsColorCodePreviews, defaults.showsColorCodePreviews)
        return options.clamped()
    }

    func save(to userDefaults: PreferencesStoring = AppEnvironment.preferences) {
        let options = clamped()
        userDefaults.set(options.recordsDuplicates, forKey: Key.recordsDuplicates)
        userDefaults.set(options.replacesDuplicates, forKey: Key.replacesDuplicates)
        userDefaults.set(options.sortOrder.rawValue, forKey: Key.sortOrder)
        userDefaults.set(options.pastesAfterChoosing, forKey: Key.pastesAfterChoosing)
        userDefaults.set(options.recordsFinderImageFiles, forKey: Key.recordsFinderImageFiles)
        userDefaults.set(options.clearsOnQuit, forKey: Key.clearsOnQuit)
        userDefaults.set(options.clearsPeriodically, forKey: Key.clearsPeriodically)
        userDefaults.set(options.clearInterval.rawValue, forKey: Key.clearInterval)
        userDefaults.set(options.inlineItemCount, forKey: Key.inlineItemCount)
        userDefaults.set(options.folderItemCount, forKey: Key.folderItemCount)
        userDefaults.set(options.maximumTitleLength, forKey: Key.maximumTitleLength)
        userDefaults.set(options.showsIcons, forKey: Key.showsIcons)
        userDefaults.set(options.showsNumbers, forKey: Key.showsNumbers)
        userDefaults.set(options.numbersStartAtZero, forKey: Key.numbersStartAtZero)
        userDefaults.set(options.usesNumberKeys, forKey: Key.usesNumberKeys)
        userDefaults.set(options.selectsFirstItemOnOpen, forKey: Key.selectsFirstItemOnOpen)
        userDefaults.set(options.showsClearHistoryItem, forKey: Key.showsClearHistoryItem)
        userDefaults.set(options.confirmsBeforeClearing, forKey: Key.confirmsBeforeClearing)
        userDefaults.set(options.showsToolTips, forKey: Key.showsToolTips)
        userDefaults.set(options.maximumToolTipLength, forKey: Key.maximumToolTipLength)
        userDefaults.set(options.showsImagePreviews, forKey: Key.showsImagePreviews)
        userDefaults.set(options.imagePreviewWidth, forKey: Key.imagePreviewWidth)
        userDefaults.set(options.imagePreviewHeight, forKey: Key.imagePreviewHeight)
        userDefaults.set(options.showsColorCodePreviews, forKey: Key.showsColorCodePreviews)
    }

    // MARK: Helpers

    private static func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    /// 文字（書記素）単位で切り詰める。切ったときだけ … を付ける
    /// 長いテキストでも全文を数えないよう、先頭から `maximumLength` 文字だけ進めて判定する
    static func truncated(_ text: String, to maximumLength: Int) -> String {
        guard let end = text.index(text.startIndex, offsetBy: maximumLength, limitedBy: text.endIndex),
              end < text.endIndex else {
            return text
        }
        return String(text[..<end]) + "…"
    }
}

/// テキストがカラーコードなら、その色。#RGB / #RRGGBB / #RRGGBBAA を受け付ける。
/// "facade" のような英単語を色と取り違えないよう、# の付いたものだけを扱う
struct ClipboardColorCode: Equatable {
    let red: Double
    let green: Double
    let blue: Double
    let alpha: Double

    init?(text: String) {
        // 前後の空白を除いても 9 文字（#RRGGBBAA）に収まらない長さなら、全文を見ずに外す
        guard text.utf8.count <= 64 else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("#") else {
            return nil
        }

        let hex = trimmed.dropFirst()
        guard [3, 6, 8].contains(hex.count),
              hex.allSatisfy(\.isHexDigit),
              let value = UInt64(hex, radix: 16) else {
            return nil
        }

        switch hex.count {
        case 3:
            red = Double((value >> 8) & 0xF) / 15
            green = Double((value >> 4) & 0xF) / 15
            blue = Double(value & 0xF) / 15
            alpha = 1
        case 6:
            red = Double((value >> 16) & 0xFF) / 255
            green = Double((value >> 8) & 0xFF) / 255
            blue = Double(value & 0xFF) / 255
            alpha = 1
        default:
            red = Double((value >> 24) & 0xFF) / 255
            green = Double((value >> 16) & 0xFF) / 255
            blue = Double((value >> 8) & 0xFF) / 255
            alpha = Double(value & 0xFF) / 255
        }
    }
}

import Carbon
import Foundation

struct QuickLookBackgroundColor: Equatable {
    static let defaultColor = QuickLookBackgroundColor(
        red: 1,
        green: 149.0 / 255.0,
        blue: 0
    )

    var red: Double
    var green: Double
    var blue: Double

    var colorComponents: [Double] {
        [red, green, blue]
    }

    func normalized() -> QuickLookBackgroundColor {
        let defaultColor = Self.defaultColor
        let components = colorComponents
        let hasValidColor = components.allSatisfy { $0.isFinite && (0...1).contains($0) }

        return QuickLookBackgroundColor(
            red: hasValidColor ? red : defaultColor.red,
            green: hasValidColor ? green : defaultColor.green,
            blue: hasValidColor ? blue : defaultColor.blue
        )
    }
}

/// 一覧で編集できる画像をダブルクリックしたときの動作。PDF などの編集対象外のファイルは常に既定のアプリで開く
enum ImageDoubleClickAction: String, CaseIterable, Identifiable {
    case openInPreview
    case editInFloatPeek

    var id: Self {
        self
    }

    var titleKey: String {
        switch self {
        case .openInPreview:
            return "Open in Preview"
        case .editInFloatPeek:
            return "Edit in FloatPeek"
        }
    }
}

struct AppSettings {
    static let selectedFolderPathKey = "selectedFolderPath"
    static let shortcutKeyCodeKey = "shortcutKeyCode"
    static let shortcutModifiersKey = "shortcutModifiers"
    static let windowFrameKey = "windowFrame"
    static let languageKey = "language"
    static let folderTabsKey = "folderTabs"
    static let selectedFolderTabIDKey = "selectedFolderTabID"
    static let scaleImagesWithWindowKey = "scaleImagesWithWindow"
    static let displayedFileExtensionsKey = "displayedFileExtensions"
    static let displayedFileExtensionsMigrationVersionKey =
        "displayedFileExtensionsMigrationVersion"
    static let quickLookBackgroundColorComponentsKey = "quickLookBackgroundColorComponents"
    static let autoHideEnabledKey = "autoHideEnabled"
    static let autoHideDelaySecondsKey = "autoHideDelaySeconds"
    static let screenshotShortcutKeyCodeKey = "screenshotShortcutKeyCode"
    static let screenshotShortcutModifiersKey = "screenshotShortcutModifiers"
    static let screenshotFolderPathKey = "screenshotFolderPath"
    static let copyScreenshotToClipboardKey = "copyScreenshotToClipboard"
    static let screenshotFileFormatKey = "screenshotFileFormat"
    static let screenshotFileNameTemplateKey = "screenshotFileNameTemplate"
    static let openEditorAfterScreenshotKey = "openEditorAfterScreenshot"
    static let imageDoubleClickActionKey = "imageDoubleClickAction"
    /// 以前と同じく、ダブルクリックではアプリで開くのを既定にする
    static let defaultImageDoubleClickAction: ImageDoubleClickAction = .openInPreview
    /// 撮って貼るまでの手数を減らすため、コピーとエディタで開くのは既定で ON にする
    static let defaultCopyScreenshotToClipboard = true
    static let defaultOpenEditorAfterScreenshot = true
    /// 画面収録の許可をシステムに一度求めたか。2回目以降はシステムがダイアログを出さないため、自前で案内する
    static let screenCapturePermissionRequestedKey = "screenCapturePermissionRequested"
    static let defaultAutoHideDelaySeconds = 10
    static let autoHideDelayRange = 1...600
    private static let legacyQuickLookBorderColorComponentsKey =
        "quickLookBorderColorComponents"

    static let thumbnailFileExtensions = [
        "jpg",
        "jpeg",
        "png",
        "gif",
        "heic",
        "webp",
        "tif",
        "tiff",
        "bmp",
        "svg",
        "pdf"
    ]
    static let iconFileExtensions = [
        "txt",
        "md",
        "csv",
        "rtf",
        "doc",
        "docx",
        "xls",
        "xlsx",
        "ppt",
        "pptx"
    ]
    static let supportedFileExtensions = thumbnailFileExtensions + iconFileExtensions
    static let allThumbnailFileExtensions = Set(thumbnailFileExtensions)
    static let allIconFileExtensions = Set(iconFileExtensions)
    static let allSupportedFileExtensions = Set(supportedFileExtensions)
    static let defaultDisplayedFileExtensions = allThumbnailFileExtensions

    private static let newlyAddedThumbnailFileExtensions: Set<String> = [
        "webp",
        "tif",
        "tiff",
        "bmp",
        "svg"
    ]
    private static let displayedFileExtensionsMigrationVersion = 1

    static let defaultShortcut = KeyboardShortcut(
        keyCode: UInt32(kVK_ANSI_1),
        carbonModifiers: UInt32(cmdKey | shiftKey)
    )

    /// スクリーンショットのショートカット。既定は未設定
    static func loadScreenshotShortcut(
        from userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) -> KeyboardShortcut? {
        KeyboardShortcut.loadOptional(
            keyCodeKey: screenshotShortcutKeyCodeKey,
            modifiersKey: screenshotShortcutModifiersKey,
            from: userDefaults
        )
    }

    static func saveScreenshotShortcut(
        _ shortcut: KeyboardShortcut?,
        to userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) {
        if let shortcut {
            shortcut.save(
                keyCodeKey: screenshotShortcutKeyCodeKey,
                modifiersKey: screenshotShortcutModifiersKey,
                to: userDefaults
            )
        } else {
            KeyboardShortcut.clear(
                keyCodeKey: screenshotShortcutKeyCodeKey,
                modifiersKey: screenshotShortcutModifiersKey,
                in: userDefaults
            )
        }
    }

    /// スクリーンショットの保存先。空なら未設定（最初のフォルダタブ、なければデスクトップ）
    static func loadScreenshotFolderPath(
        from userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) -> String {
        userDefaults.string(forKey: screenshotFolderPathKey) ?? ""
    }

    static func saveScreenshotFolderPath(
        _ path: String,
        to userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) {
        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        userDefaults.set(trimmedPath.isEmpty ? nil : trimmedPath, forKey: screenshotFolderPathKey)
    }

    static func loadCopyScreenshotToClipboard(
        from userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) -> Bool {
        userDefaults.object(forKey: copyScreenshotToClipboardKey) as? Bool ?? defaultCopyScreenshotToClipboard
    }

    static func saveCopyScreenshotToClipboard(
        _ isEnabled: Bool,
        to userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) {
        userDefaults.set(isEnabled, forKey: copyScreenshotToClipboardKey)
    }

    static func loadOpenEditorAfterScreenshot(
        from userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) -> Bool {
        userDefaults.object(forKey: openEditorAfterScreenshotKey) as? Bool ?? defaultOpenEditorAfterScreenshot
    }

    /// 保存されていない値や知らない値は既定の動作として読む
    static func loadImageDoubleClickAction(
        from userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) -> ImageDoubleClickAction {
        userDefaults.string(forKey: imageDoubleClickActionKey)
            .flatMap(ImageDoubleClickAction.init(rawValue:))
            ?? defaultImageDoubleClickAction
    }

    static func saveImageDoubleClickAction(
        _ action: ImageDoubleClickAction,
        to userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) {
        userDefaults.set(action.rawValue, forKey: imageDoubleClickActionKey)
    }

    static func saveOpenEditorAfterScreenshot(
        _ isEnabled: Bool,
        to userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) {
        userDefaults.set(isEnabled, forKey: openEditorAfterScreenshotKey)
    }

    /// 保存されていない値や知らない値は PNG として読む
    static func loadScreenshotFileFormat(
        from userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) -> ScreenshotFileFormat {
        userDefaults.string(forKey: screenshotFileFormatKey)
            .flatMap(ScreenshotFileFormat.init(rawValue:)) ?? .defaultFormat
    }

    static func saveScreenshotFileFormat(
        _ format: ScreenshotFileFormat,
        to userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) {
        userDefaults.set(format.rawValue, forKey: screenshotFileFormatKey)
    }

    /// ファイル名の書式。保存されていないか空白だけなら既定の書式
    static func loadScreenshotFileNameTemplate(
        from userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) -> String {
        let template = userDefaults.string(forKey: screenshotFileNameTemplateKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return template.isEmpty ? ScreenshotGeometry.defaultFileNameTemplate : template
    }

    /// 前後の空白を除いて保存する。空か既定と同じならキーを消す
    static func saveScreenshotFileNameTemplate(
        _ template: String,
        to userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) {
        let trimmedTemplate = template.trimmingCharacters(in: .whitespacesAndNewlines)
        let isDefault = trimmedTemplate.isEmpty || trimmedTemplate == ScreenshotGeometry.defaultFileNameTemplate
        userDefaults.set(isDefault ? nil : trimmedTemplate, forKey: screenshotFileNameTemplateKey)
    }

    static func loadScaleImagesWithWindow(
        from userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) -> Bool {
        userDefaults.object(forKey: scaleImagesWithWindowKey) as? Bool ?? true
    }

    static func saveScaleImagesWithWindow(
        _ isEnabled: Bool,
        to userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) {
        userDefaults.set(isEnabled, forKey: scaleImagesWithWindowKey)
    }

    static func loadAutoHideEnabled(
        from userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) -> Bool {
        userDefaults.object(forKey: autoHideEnabledKey) as? Bool ?? false
    }

    static func saveAutoHideEnabled(
        _ isEnabled: Bool,
        to userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) {
        userDefaults.set(isEnabled, forKey: autoHideEnabledKey)
    }

    static func loadAutoHideDelaySeconds(
        from userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) -> Int {
        let storedSeconds = userDefaults.object(forKey: autoHideDelaySecondsKey) as? Int
        return clampedAutoHideDelaySeconds(storedSeconds ?? defaultAutoHideDelaySeconds)
    }

    static func saveAutoHideDelaySeconds(
        _ seconds: Int,
        to userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) {
        userDefaults.set(clampedAutoHideDelaySeconds(seconds), forKey: autoHideDelaySecondsKey)
    }

    static func clampedAutoHideDelaySeconds(_ seconds: Int) -> Int {
        min(max(seconds, autoHideDelayRange.lowerBound), autoHideDelayRange.upperBound)
    }

    static func loadDisplayedFileExtensions(
        from userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) -> Set<String> {
        let storedExtensions = userDefaults.object(
            forKey: displayedFileExtensionsKey
        ) as? [String]
        var displayedExtensions = storedExtensions.map {
            Set($0).intersection(allSupportedFileExtensions)
        } ?? defaultDisplayedFileExtensions

        let migrationVersion = userDefaults.integer(
            forKey: displayedFileExtensionsMigrationVersionKey
        )
        guard migrationVersion < displayedFileExtensionsMigrationVersion else {
            return displayedExtensions
        }

        if storedExtensions != nil {
            displayedExtensions.formUnion(newlyAddedThumbnailFileExtensions)
        }
        saveDisplayedFileExtensions(displayedExtensions, to: userDefaults)
        return displayedExtensions
    }

    static func saveDisplayedFileExtensions(
        _ extensions: Set<String>,
        to userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) {
        let storedExtensions = supportedFileExtensions.filter(extensions.contains)
        userDefaults.set(storedExtensions, forKey: displayedFileExtensionsKey)
        userDefaults.set(
            displayedFileExtensionsMigrationVersion,
            forKey: displayedFileExtensionsMigrationVersionKey
        )
    }

    static func loadQuickLookBackgroundColor(
        from userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) -> QuickLookBackgroundColor {
        let defaultColor = QuickLookBackgroundColor.defaultColor
        let storedComponents = (
            userDefaults.object(forKey: quickLookBackgroundColorComponentsKey)
                ?? userDefaults.object(forKey: legacyQuickLookBorderColorComponentsKey)
        ) as? [Double]

        guard let storedComponents,
              storedComponents.count == 3 else {
            return defaultColor
        }

        return QuickLookBackgroundColor(
            red: storedComponents[0],
            green: storedComponents[1],
            blue: storedComponents[2]
        ).normalized()
    }

    static func saveQuickLookBackgroundColor(
        _ color: QuickLookBackgroundColor,
        to userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) {
        let normalizedColor = color.normalized()
        userDefaults.set(
            normalizedColor.colorComponents,
            forKey: quickLookBackgroundColorComponentsKey
        )
    }

    // MARK: - 注釈エディタ

    static let annotationColorKey = "annotationColor"
    static let annotationStrokeWidthKey = "annotationStrokeWidth"
    static let annotationSaveFormatKey = "annotationSaveFormat"

    /// 前回使った注釈の色。保存されていないか知らない値なら赤
    static func loadAnnotationColor(
        from userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) -> AnnotationColor {
        (userDefaults.object(forKey: annotationColorKey) as? Int)
            .flatMap(AnnotationColor.init(rawValue:)) ?? .red
    }

    static func saveAnnotationColor(
        _ color: AnnotationColor,
        to userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) {
        userDefaults.set(color.rawValue, forKey: annotationColorKey)
    }

    /// 前回使った線の太さ。保存されていないか知らない値なら中
    static func loadAnnotationStrokeWidth(
        from userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) -> AnnotationStrokeWidth {
        (userDefaults.object(forKey: annotationStrokeWidthKey) as? Int)
            .flatMap(AnnotationStrokeWidth.init(rawValue:)) ?? .medium
    }

    static func saveAnnotationStrokeWidth(
        _ strokeWidth: AnnotationStrokeWidth,
        to userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) {
        userDefaults.set(strokeWidth.rawValue, forKey: annotationStrokeWidthKey)
    }

    /// 前回選んだ別名保存の形式。保存されていないか知らない値なら PNG
    static func loadAnnotationSaveFormat(
        from userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) -> ScreenshotFileFormat {
        userDefaults.string(forKey: annotationSaveFormatKey)
            .flatMap(ScreenshotFileFormat.init(rawValue:)) ?? .png
    }

    // MARK: - クリップボード履歴

    static let clipboardHistoryEnabledKey = "clipboardHistoryEnabled"
    static let clipboardTextHistoryLimitKey = "clipboardTextHistoryLimit"
    static let clipboardImageHistoryLimitKey = "clipboardImageHistoryLimit"
    static let clipboardHistoryShortcutKeyCodeKey = "clipboardHistoryShortcutKeyCode"
    static let clipboardHistoryShortcutModifiersKey = "clipboardHistoryShortcutModifiers"
    static let clipboardHistoryLastKindKey = "clipboardHistoryLastKind"
    static let snippetShortcutKeyCodeKey = "snippetShortcutKeyCode"
    static let snippetShortcutModifiersKey = "snippetShortcutModifiers"

    /// 表示切り替えの ⌘⇧1 と並べる。⌘⇧V は多くのアプリの「スタイルなしで貼り付け」とぶつかるため避ける
    static let defaultClipboardHistoryShortcut = KeyboardShortcut(
        keyCode: UInt32(kVK_ANSI_2),
        carbonModifiers: UInt32(cmdKey | shiftKey)
    )

    static func loadClipboardHistoryEnabled(
        from userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) -> Bool {
        userDefaults.object(forKey: clipboardHistoryEnabledKey) as? Bool ?? true
    }

    static func saveClipboardHistoryEnabled(
        _ isEnabled: Bool,
        to userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) {
        userDefaults.set(isEnabled, forKey: clipboardHistoryEnabledKey)
    }

    static func loadClipboardTextHistoryLimit(
        from userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) -> Int {
        ClipboardHistoryStore.clampedTextLimit(
            userDefaults.object(forKey: clipboardTextHistoryLimitKey) as? Int
                ?? ClipboardHistoryStore.defaultTextLimit
        )
    }

    static func saveClipboardTextHistoryLimit(
        _ limit: Int,
        to userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) {
        userDefaults.set(ClipboardHistoryStore.clampedTextLimit(limit), forKey: clipboardTextHistoryLimitKey)
    }

    static func loadClipboardImageHistoryLimit(
        from userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) -> Int {
        ClipboardHistoryStore.clampedImageLimit(
            userDefaults.object(forKey: clipboardImageHistoryLimitKey) as? Int
                ?? ClipboardHistoryStore.defaultImageLimit
        )
    }

    static func saveClipboardImageHistoryLimit(
        _ limit: Int,
        to userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) {
        userDefaults.set(ClipboardHistoryStore.clampedImageLimit(limit), forKey: clipboardImageHistoryLimitKey)
    }

    static func loadClipboardHistoryShortcut(
        from userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) -> KeyboardShortcut {
        KeyboardShortcut.loadOptional(
            keyCodeKey: clipboardHistoryShortcutKeyCodeKey,
            modifiersKey: clipboardHistoryShortcutModifiersKey,
            from: userDefaults
        ) ?? defaultClipboardHistoryShortcut
    }

    static func saveClipboardHistoryShortcut(
        _ shortcut: KeyboardShortcut,
        to userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) {
        shortcut.save(
            keyCodeKey: clipboardHistoryShortcutKeyCodeKey,
            modifiersKey: clipboardHistoryShortcutModifiersKey,
            to: userDefaults
        )
    }

    /// スニペットのタブでポップアップを開くショートカット。既定は未設定
    static func loadSnippetShortcut(
        from userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) -> KeyboardShortcut? {
        KeyboardShortcut.loadOptional(
            keyCodeKey: snippetShortcutKeyCodeKey,
            modifiersKey: snippetShortcutModifiersKey,
            from: userDefaults
        )
    }

    static func saveSnippetShortcut(
        _ shortcut: KeyboardShortcut?,
        to userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) {
        if let shortcut {
            shortcut.save(
                keyCodeKey: snippetShortcutKeyCodeKey,
                modifiersKey: snippetShortcutModifiersKey,
                to: userDefaults
            )
        } else {
            KeyboardShortcut.clear(
                keyCodeKey: snippetShortcutKeyCodeKey,
                modifiersKey: snippetShortcutModifiersKey,
                in: userDefaults
            )
        }
    }

    /// 前回開いていた履歴のタブ。保存されていないか知らない値ならテキスト
    static func loadClipboardHistoryLastKind(
        from userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) -> ClipboardHistoryKind {
        userDefaults.string(forKey: clipboardHistoryLastKindKey)
            .flatMap(ClipboardHistoryKind.init(rawValue:)) ?? .text
    }

    static func saveClipboardHistoryLastKind(
        _ kind: ClipboardHistoryKind,
        to userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) {
        userDefaults.set(kind.rawValue, forKey: clipboardHistoryLastKindKey)
    }

    static func saveAnnotationSaveFormat(
        _ format: ScreenshotFileFormat,
        to userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) {
        userDefaults.set(format.rawValue, forKey: annotationSaveFormatKey)
    }
}

import Combine
import Foundation

/// 保存済みの設定値を保持し、変更を利用側へ公開する唯一の保存先
@MainActor
final class AppPreferences: ObservableObject {
    static let shared = AppPreferences()

    @Published private(set) var shortcut: KeyboardShortcut
    @Published private(set) var scaleImagesWithWindow: Bool
    @Published private(set) var displayedFileExtensions: Set<String>
    @Published private(set) var quickLookBackgroundColor: QuickLookBackgroundColor
    @Published private(set) var autoHideEnabled: Bool
    @Published private(set) var autoHideDelaySeconds: Int
    @Published private(set) var screenshotShortcut: KeyboardShortcut?
    @Published private(set) var screenshotFolderPath: String
    @Published private(set) var copyScreenshotToClipboard: Bool
    @Published private(set) var screenshotFileFormat: ScreenshotFileFormat
    @Published private(set) var screenshotFileNameTemplate: String
    @Published private(set) var openEditorAfterScreenshot: Bool
    @Published private(set) var imageDoubleClickAction: ImageDoubleClickAction
    @Published private(set) var clipboardHistoryEnabled: Bool
    @Published private(set) var clipboardTextHistoryLimit: Int
    @Published private(set) var clipboardImageHistoryLimit: Int
    @Published private(set) var clipboardHistoryShortcut: KeyboardShortcut
    @Published private(set) var clipboardHistoryOptions: ClipboardHistoryOptions
    @Published private(set) var snippetShortcut: KeyboardShortcut?

    private let userDefaults: PreferencesStoring

    init(userDefaults: PreferencesStoring = AppEnvironment.preferences) {
        self.userDefaults = userDefaults
        shortcut = KeyboardShortcut.load(from: userDefaults)
        scaleImagesWithWindow = AppSettings.loadScaleImagesWithWindow(from: userDefaults)
        displayedFileExtensions = AppSettings.loadDisplayedFileExtensions(from: userDefaults)
        quickLookBackgroundColor = AppSettings.loadQuickLookBackgroundColor(from: userDefaults)
        autoHideEnabled = AppSettings.loadAutoHideEnabled(from: userDefaults)
        autoHideDelaySeconds = AppSettings.loadAutoHideDelaySeconds(from: userDefaults)
        screenshotShortcut = AppSettings.loadScreenshotShortcut(from: userDefaults)
        screenshotFolderPath = AppSettings.loadScreenshotFolderPath(from: userDefaults)
        copyScreenshotToClipboard = AppSettings.loadCopyScreenshotToClipboard(from: userDefaults)
        screenshotFileFormat = AppSettings.loadScreenshotFileFormat(from: userDefaults)
        screenshotFileNameTemplate = AppSettings.loadScreenshotFileNameTemplate(from: userDefaults)
        openEditorAfterScreenshot = AppSettings.loadOpenEditorAfterScreenshot(from: userDefaults)
        imageDoubleClickAction = AppSettings.loadImageDoubleClickAction(from: userDefaults)
        clipboardHistoryEnabled = AppSettings.loadClipboardHistoryEnabled(from: userDefaults)
        clipboardTextHistoryLimit = AppSettings.loadClipboardTextHistoryLimit(from: userDefaults)
        clipboardImageHistoryLimit = AppSettings.loadClipboardImageHistoryLimit(from: userDefaults)
        clipboardHistoryShortcut = AppSettings.loadClipboardHistoryShortcut(from: userDefaults)
        clipboardHistoryOptions = ClipboardHistoryOptions.load(from: userDefaults)
        snippetShortcut = AppSettings.loadSnippetShortcut(from: userDefaults)
    }

    func setShortcut(_ shortcut: KeyboardShortcut) {
        shortcut.save(to: userDefaults)
        self.shortcut = shortcut
    }

    func setScaleImagesWithWindow(_ isEnabled: Bool) {
        AppSettings.saveScaleImagesWithWindow(isEnabled, to: userDefaults)
        scaleImagesWithWindow = isEnabled
    }

    func setDisplayedFileExtensions(_ extensions: Set<String>) {
        AppSettings.saveDisplayedFileExtensions(extensions, to: userDefaults)
        displayedFileExtensions = extensions.intersection(AppSettings.allSupportedFileExtensions)
    }

    func setQuickLookBackgroundColor(_ color: QuickLookBackgroundColor) {
        let normalizedColor = color.normalized()
        AppSettings.saveQuickLookBackgroundColor(normalizedColor, to: userDefaults)
        quickLookBackgroundColor = normalizedColor
    }

    func setAutoHideEnabled(_ isEnabled: Bool) {
        AppSettings.saveAutoHideEnabled(isEnabled, to: userDefaults)
        autoHideEnabled = isEnabled
    }

    func setAutoHideDelaySeconds(_ seconds: Int) {
        AppSettings.saveAutoHideDelaySeconds(seconds, to: userDefaults)
        autoHideDelaySeconds = AppSettings.clampedAutoHideDelaySeconds(seconds)
    }

    func setScreenshotShortcut(_ shortcut: KeyboardShortcut?) {
        AppSettings.saveScreenshotShortcut(shortcut, to: userDefaults)
        screenshotShortcut = shortcut
    }

    func setScreenshotFolderPath(_ path: String) {
        AppSettings.saveScreenshotFolderPath(path, to: userDefaults)
        screenshotFolderPath = AppSettings.loadScreenshotFolderPath(from: userDefaults)
    }

    func setCopyScreenshotToClipboard(_ isEnabled: Bool) {
        AppSettings.saveCopyScreenshotToClipboard(isEnabled, to: userDefaults)
        copyScreenshotToClipboard = isEnabled
    }

    func setScreenshotFileFormat(_ format: ScreenshotFileFormat) {
        AppSettings.saveScreenshotFileFormat(format, to: userDefaults)
        screenshotFileFormat = format
    }

    func setScreenshotFileNameTemplate(_ template: String) {
        AppSettings.saveScreenshotFileNameTemplate(template, to: userDefaults)
        screenshotFileNameTemplate = AppSettings.loadScreenshotFileNameTemplate(from: userDefaults)
    }

    func setOpenEditorAfterScreenshot(_ isEnabled: Bool) {
        AppSettings.saveOpenEditorAfterScreenshot(isEnabled, to: userDefaults)
        openEditorAfterScreenshot = isEnabled
    }

    func setImageDoubleClickAction(_ action: ImageDoubleClickAction) {
        AppSettings.saveImageDoubleClickAction(action, to: userDefaults)
        imageDoubleClickAction = action
    }

    // MARK: - クリップボード履歴

    func setClipboardHistoryEnabled(_ isEnabled: Bool) {
        AppSettings.saveClipboardHistoryEnabled(isEnabled, to: userDefaults)
        clipboardHistoryEnabled = isEnabled
    }

    func setClipboardHistoryLimits(text: Int, image: Int) {
        AppSettings.saveClipboardTextHistoryLimit(text, to: userDefaults)
        AppSettings.saveClipboardImageHistoryLimit(image, to: userDefaults)
        clipboardTextHistoryLimit = AppSettings.loadClipboardTextHistoryLimit(from: userDefaults)
        clipboardImageHistoryLimit = AppSettings.loadClipboardImageHistoryLimit(from: userDefaults)
    }

    func setClipboardHistoryShortcut(_ shortcut: KeyboardShortcut) {
        AppSettings.saveClipboardHistoryShortcut(shortcut, to: userDefaults)
        clipboardHistoryShortcut = shortcut
    }

    func setClipboardHistoryOptions(_ options: ClipboardHistoryOptions) {
        options.save(to: userDefaults)
        clipboardHistoryOptions = options.clamped()
    }

    func setSnippetShortcut(_ shortcut: KeyboardShortcut?) {
        AppSettings.saveSnippetShortcut(shortcut, to: userDefaults)
        snippetShortcut = shortcut
    }

    /// 登録するショートカット。記録をオフにしているときは登録しない
    var registeredClipboardHistoryShortcut: KeyboardShortcut? {
        clipboardHistoryEnabled ? clipboardHistoryShortcut : nil
    }

    /// 登録するスニペットのショートカット。履歴と同じポップアップを使うので、記録をオフにしているときは登録しない
    var registeredSnippetShortcut: KeyboardShortcut? {
        clipboardHistoryEnabled ? snippetShortcut : nil
    }

    // MARK: - 注釈エディタ

    /// エディタを開くときの初期値として読むだけなので、変更は公開しない
    private(set) lazy var annotationColor: AnnotationColor = AppSettings.loadAnnotationColor(from: userDefaults)
    private(set) lazy var annotationStrokeWidth: AnnotationStrokeWidth =
        AppSettings.loadAnnotationStrokeWidth(from: userDefaults)
    private(set) lazy var annotationSaveFormat: ScreenshotFileFormat =
        AppSettings.loadAnnotationSaveFormat(from: userDefaults)

    func setAnnotationColor(_ color: AnnotationColor) {
        AppSettings.saveAnnotationColor(color, to: userDefaults)
        annotationColor = color
    }

    func setAnnotationStrokeWidth(_ strokeWidth: AnnotationStrokeWidth) {
        AppSettings.saveAnnotationStrokeWidth(strokeWidth, to: userDefaults)
        annotationStrokeWidth = strokeWidth
    }

    func setAnnotationSaveFormat(_ format: ScreenshotFileFormat) {
        AppSettings.saveAnnotationSaveFormat(format, to: userDefaults)
        annotationSaveFormat = format
    }
}

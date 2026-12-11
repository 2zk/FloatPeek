import Foundation

@MainActor
protocol ShortcutRegistering: AnyObject {
    /// `nil` を渡すと登録を外す。失敗したときは以前の登録を残す
    @discardableResult
    func registerShortcut(
        _ shortcut: KeyboardShortcut?,
        for id: HotKeyAction,
        action: @escaping @MainActor () -> Void
    ) -> Bool
}

extension HotKeyManager: ShortcutRegistering {}

@MainActor
protocol FolderChoosing {
    func chooseFolder(initialURL: URL?) -> URL?
}

extension FolderManager: FolderChoosing {}

/// 設定画面の上部タブ。並び順は表示順
enum SettingsPane: String, CaseIterable, Identifiable {
    case general
    case folders
    case display
    case screenshot
    case updates

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .general:
            return "General"
        case .folders:
            return "Tabs"
        case .display:
            return "Display"
        case .screenshot:
            return "Screenshot"
        case .updates:
            return "Updates"
        }
    }

    var systemImage: String {
        switch self {
        case .general:
            return "gearshape"
        case .folders:
            return "folder"
        case .display:
            return "photo.on.rectangle"
        case .screenshot:
            return "camera.viewfinder"
        case .updates:
            return "arrow.triangle.2.circlepath"
        }
    }
}

@MainActor
final class SettingsViewModel: ObservableObject {
    /// 記録し直したら前回の保存エラーは当てはまらないので消す
    @Published var shortcut: KeyboardShortcut {
        didSet { errorMessage = nil }
    }
    @Published var language: AppLanguage
    @Published var scaleImagesWithWindow: Bool
    @Published var displayedFileExtensions: Set<String>
    @Published var quickLookBackgroundColor: QuickLookBackgroundColor
    @Published var autoHideEnabled: Bool
    @Published var autoHideDelaySeconds: Int
    @Published var automaticallyChecksForUpdates: Bool
    @Published var updateCheckFrequency: UpdateCheckFrequency
    @Published var screenshotShortcut: KeyboardShortcut? {
        didSet { screenshotErrorMessage = nil }
    }
    @Published var screenshotFolderPath: String
    @Published var copyScreenshotToClipboard: Bool
    @Published var screenshotFileFormat: ScreenshotFileFormat
    @Published var screenshotFileNameTemplate: String
    @Published private(set) var screenshotErrorMessage: String?
    @Published var tabs: [FolderTab]
    @Published var selectedTabID: FolderTab.ID?
    @Published private(set) var errorMessage: String?

    /// 保存に失敗した項目があるタブ。なければ nil
    var errorPane: SettingsPane? {
        if errorMessage != nil {
            return .general
        }
        if screenshotErrorMessage != nil {
            return .screenshot
        }
        return nil
    }

    var canReloadCurrentTab: Bool {
        tabManager.selectedTab?.folderURL != nil
    }

    private let preferences: AppPreferences
    private let localization: LocalizationManager
    private let tabManager: FolderTabManager
    private let updateSettings: UpdateSettingsManaging
    private let shortcutRegistrar: ShortcutRegistering
    private let folderChooser: FolderChoosing
    private let onReloadCurrentTab: @MainActor () -> Void
    private let onToggleWindow: @MainActor () -> Void
    private let onCaptureScreenshot: @MainActor () -> Void

    /// 保存済みの設定値から下書きを作る。保存するまで各設定には反映しない
    init(
        preferences: AppPreferences,
        localization: LocalizationManager,
        tabManager: FolderTabManager,
        updateSettings: UpdateSettingsManaging,
        shortcutRegistrar: ShortcutRegistering = HotKeyManager.shared,
        folderChooser: FolderChoosing = FolderManager(),
        onReloadCurrentTab: @escaping @MainActor () -> Void,
        onToggleWindow: @escaping @MainActor () -> Void,
        onCaptureScreenshot: @escaping @MainActor () -> Void = {}
    ) {
        shortcut = preferences.shortcut
        language = localization.language
        scaleImagesWithWindow = preferences.scaleImagesWithWindow
        displayedFileExtensions = preferences.displayedFileExtensions
        quickLookBackgroundColor = preferences.quickLookBackgroundColor
        autoHideEnabled = preferences.autoHideEnabled
        autoHideDelaySeconds = preferences.autoHideDelaySeconds
        screenshotShortcut = preferences.screenshotShortcut
        screenshotFolderPath = preferences.screenshotFolderPath
        copyScreenshotToClipboard = preferences.copyScreenshotToClipboard
        screenshotFileFormat = preferences.screenshotFileFormat
        screenshotFileNameTemplate = preferences.screenshotFileNameTemplate
        automaticallyChecksForUpdates = updateSettings.automaticallyChecksForUpdates
        updateCheckFrequency = updateSettings.updateCheckFrequency
        tabs = tabManager.tabs
        selectedTabID = tabManager.selectedTabID
        self.preferences = preferences
        self.localization = localization
        self.tabManager = tabManager
        self.updateSettings = updateSettings
        self.shortcutRegistrar = shortcutRegistrar
        self.folderChooser = folderChooser
        self.onReloadCurrentTab = onReloadCurrentTab
        self.onToggleWindow = onToggleWindow
        self.onCaptureScreenshot = onCaptureScreenshot
    }

    func selectTab(id: FolderTab.ID) {
        guard tabs.contains(where: { $0.id == id }) else {
            return
        }
        selectedTabID = id
    }

    func addTab() {
        let tab = FolderTab(
            name: localization.localizedFormat("Tab %d", tabs.count + 1)
        )
        tabs.append(tab)
        selectedTabID = tab.id
    }

    func removeTab(id: FolderTab.ID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else {
            return
        }

        tabs.remove(at: index)
        if selectedTabID == id {
            selectedTabID = tabs.indices.contains(index) ? tabs[index].id : tabs.last?.id
        }
    }

    func moveTab(id: FolderTab.ID, to targetID: FolderTab.ID) {
        guard let sourceIndex = tabs.firstIndex(where: { $0.id == id }),
              let targetIndex = tabs.firstIndex(where: { $0.id == targetID }),
              sourceIndex != targetIndex else {
            return
        }

        let movedTab = tabs.remove(at: sourceIndex)
        tabs.insert(movedTab, at: min(targetIndex, tabs.count))
    }

    func chooseFolder(for id: FolderTab.ID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }),
              let folderURL = folderChooser.chooseFolder(initialURL: tabs[index].folderURL) else {
            return
        }

        tabs[index].folderPath = folderURL.path
        if tabs[index].name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            tabs[index].name = folderURL.lastPathComponent
        }
        selectedTabID = id
    }

    func chooseScreenshotFolder() {
        let currentPath = screenshotFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let initialURL = currentPath.isEmpty ? nil : URL(fileURLWithPath: currentPath, isDirectory: true)
        guard let folderURL = folderChooser.chooseFolder(initialURL: initialURL) else {
            return
        }
        screenshotFolderPath = folderURL.path
    }

    /// 保存先を未設定に戻す（最初のフォルダタブ、なければデスクトップ）
    func clearScreenshotFolder() {
        screenshotFolderPath = ""
    }

    var isDefaultScreenshotFileNameTemplate: Bool {
        screenshotFileNameTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
            == ScreenshotGeometry.defaultFileNameTemplate
    }

    func resetScreenshotFileNameTemplate() {
        screenshotFileNameTemplate = ScreenshotGeometry.defaultFileNameTemplate
    }

    /// 今の書式と形式で保存したときの名前の例（連番は 1）
    func screenshotFileNamePreview(date: Date = Date(), timeZone: TimeZone = .current) -> String {
        let baseName = ScreenshotGeometry.baseFileName(
            template: screenshotFileNameTemplate,
            date: date,
            sequence: 1,
            timeZone: timeZone
        )
        return "\(baseName).\(screenshotFileFormat.fileExtension)"
    }

    func clearScreenshotShortcut() {
        screenshotShortcut = nil
    }

    func restoreDefaultShortcut() {
        shortcut = AppSettings.defaultShortcut
    }

    func setDisplayedFileExtensions(
        _ fileExtensions: [String],
        isDisplayed: Bool
    ) {
        if isDisplayed {
            displayedFileExtensions.formUnion(fileExtensions)
        } else {
            displayedFileExtensions.subtract(fileExtensions)
        }
    }

    func reloadCurrentTab() {
        guard canReloadCurrentTab else {
            return
        }
        onReloadCurrentTab()
    }

    @discardableResult
    func save() -> Bool {
        errorMessage = nil
        screenshotErrorMessage = nil

        guard shortcut.isValid else {
            errorMessage = localization.localized("Unsupported shortcut.")
            return false
        }
        if let screenshotShortcut {
            guard screenshotShortcut.isValid else {
                screenshotErrorMessage = localization.localized("Unsupported shortcut.")
                return false
            }
            guard screenshotShortcut != shortcut else {
                screenshotErrorMessage = localization.localized(
                    "This shortcut is already used to show or hide FloatPeek."
                )
                return false
            }
        }

        // 2つを入れ替えたときに古い登録とぶつからないよう、撮影側をいったん外してから登録し直す
        shortcutRegistrar.registerShortcut(nil, for: .captureScreenshot, action: onCaptureScreenshot)

        let didRegister = shortcutRegistrar.registerShortcut(
            shortcut,
            for: .toggleWindow,
            action: onToggleWindow
        )
        guard didRegister else {
            restoreSavedScreenshotShortcut()
            errorMessage = localization.localized(
                "Could not register this shortcut. It may already be used by another app."
            )
            return false
        }

        let didRegisterScreenshot = shortcutRegistrar.registerShortcut(
            screenshotShortcut,
            for: .captureScreenshot,
            action: onCaptureScreenshot
        )
        guard didRegisterScreenshot else {
            // 表示切り替えも保存済みの値へ戻し、設定を何も変えない
            shortcutRegistrar.registerShortcut(
                preferences.shortcut,
                for: .toggleWindow,
                action: onToggleWindow
            )
            restoreSavedScreenshotShortcut()
            screenshotErrorMessage = localization.localized(
                "Could not register this shortcut. It may already be used by another app."
            )
            return false
        }

        preferences.setShortcut(shortcut)
        preferences.setScreenshotShortcut(screenshotShortcut)
        preferences.setScreenshotFolderPath(screenshotFolderPath)
        preferences.setCopyScreenshotToClipboard(copyScreenshotToClipboard)
        preferences.setScreenshotFileFormat(screenshotFileFormat)
        preferences.setScreenshotFileNameTemplate(screenshotFileNameTemplate)
        // 空欄で保存したときは既定の書式が欄に戻る
        screenshotFileNameTemplate = preferences.screenshotFileNameTemplate
        localization.language = language
        tabManager.replaceTabs(tabs, selectedTabID: selectedTabID)
        preferences.setScaleImagesWithWindow(scaleImagesWithWindow)
        preferences.setDisplayedFileExtensions(displayedFileExtensions)
        quickLookBackgroundColor = quickLookBackgroundColor.normalized()
        preferences.setQuickLookBackgroundColor(quickLookBackgroundColor)
        autoHideDelaySeconds = AppSettings.clampedAutoHideDelaySeconds(autoHideDelaySeconds)
        preferences.setAutoHideDelaySeconds(autoHideDelaySeconds)
        preferences.setAutoHideEnabled(autoHideEnabled)
        updateSettings.setAutomaticallyChecksForUpdates(automaticallyChecksForUpdates)
        updateSettings.setUpdateCheckFrequency(updateCheckFrequency)
        errorMessage = nil
        return true
    }

    private func restoreSavedScreenshotShortcut() {
        shortcutRegistrar.registerShortcut(
            preferences.screenshotShortcut,
            for: .captureScreenshot,
            action: onCaptureScreenshot
        )
    }
}

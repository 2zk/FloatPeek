import AppKit
import Combine

@MainActor
protocol ShortcutRegistering: AnyObject {
    /// `nil` を渡すと登録を外す。失敗したときは以前の登録を残す
    @discardableResult
    func registerShortcut(
        _ shortcut: KeyboardShortcut?,
        for id: HotKeyAction,
        action: @escaping @MainActor () -> Void
    ) -> Bool

    /// ショートカットの記録中は、登録済みのキーも記録できるよう一時的に外す。
    /// 止めていたものを戻したときは、戻せなかった用途を返す
    @discardableResult
    func setSuspended(_ isSuspended: Bool) -> [HotKeyAction]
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
    case display
    case screenshot
    case clipboard
    case clipboardList
    case updates

    var id: String { rawValue }

    /// Ctrl+Tab で移る次のタブ。最後のタブの次は最初へ戻る
    var next: SettingsPane {
        let panes = Self.allCases
        let index = panes.firstIndex(of: self) ?? 0
        return panes[(index + 1) % panes.count]
    }

    /// Ctrl+Shift+Tab で移る前のタブ。最初のタブの前は最後へ戻る
    var previous: SettingsPane {
        let panes = Self.allCases
        let index = panes.firstIndex(of: self) ?? 0
        return panes[(index - 1 + panes.count) % panes.count]
    }

    var titleKey: String {
        switch self {
        case .general:
            return "General"
        case .display:
            return "Display"
        case .screenshot:
            return "Screenshot"
        case .clipboard:
            return "Clipboard"
        case .clipboardList:
            return "History List"
        case .updates:
            return "Updates"
        }
    }

    var systemImage: String {
        switch self {
        case .general:
            return "gearshape"
        case .display:
            return "photo.on.rectangle"
        case .screenshot:
            return "camera.viewfinder"
        case .clipboard:
            return "list.clipboard"
        case .clipboardList:
            return "list.bullet.rectangle"
        case .updates:
            return "arrow.triangle.2.circlepath"
        }
    }
}

@MainActor
final class SettingsViewModel: ObservableObject {
    /// 記録し直したら前回の保存エラーは当てはまらないので消す。
    /// 撮影側の「表示切り替えと同じ」エラーも、こちらを変えれば解消し得るので消す
    @Published var shortcut: KeyboardShortcut {
        didSet {
            errorMessage = nil
            screenshotErrorMessage = nil
        }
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
    @Published var openEditorAfterScreenshot: Bool
    @Published var imageDoubleClickAction: ImageDoubleClickAction
    @Published var clipboardHistoryEnabled: Bool {
        didSet { clipboardErrorMessage = nil }
    }
    @Published var clipboardHistoryShortcut: KeyboardShortcut {
        didSet { clipboardErrorMessage = nil }
    }
    @Published var clipboardTextHistoryLimit: Int
    @Published var clipboardImageHistoryLimit: Int
    @Published var clipboardHistoryOptions: ClipboardHistoryOptions
    /// スニペットのタブで開くショートカット。未設定なら nil
    @Published var snippetShortcut: KeyboardShortcut? {
        didSet { clipboardErrorMessage = nil }
    }
    @Published private(set) var hasAccessibilityPermission: Bool
    @Published private(set) var clipboardErrorMessage: String?
    /// ショートカットの記録欄が記録中か。記録中は Ctrl+Tab などのキーを記録欄へ渡す
    @Published private(set) var isRecordingShortcut = false
    @Published private(set) var hasScreenCapturePermission: Bool
    @Published private(set) var screenshotErrorMessage: String?
    @Published var tabs: [FolderTab]
    @Published var selectedTabID: FolderTab.ID?
    @Published private(set) var errorMessage: String?

    /// 保存に失敗した項目があるタブ。なければ nil。
    /// ショートカットはどちらも General に置いているので、撮影側のエラーも General に出す
    var errorPane: SettingsPane? {
        if errorMessage != nil || screenshotErrorMessage != nil {
            return .general
        }
        if clipboardErrorMessage != nil {
            return .clipboard
        }
        return nil
    }

    private let preferences: AppPreferences
    private let localization: LocalizationManager
    private let tabManager: FolderTabManager
    private let updateSettings: UpdateSettingsManaging
    private let shortcutRegistrar: ShortcutRegistering
    private let folderChooser: FolderChoosing
    private let screenCapturePermission: ScreenCapturePermissionProviding
    private let openURL: @MainActor (URL) -> Void
    private let directoryExists: (String) -> Bool
    private let homeDirectory: URL
    private let onToggleWindow: @MainActor () -> Void
    private let onCaptureScreenshot: @MainActor () -> Void
    private let accessibilityPermission: AccessibilityPermissionProviding
    private let onShowClipboardHistory: @MainActor () -> Void
    private let onClearClipboardHistory: @MainActor () -> Void
    private let onShowSnippets: @MainActor () -> Void
    private let onEditSnippets: @MainActor () -> Void
    private var cancellables: Set<AnyCancellable> = []

    /// 保存済みの設定値から下書きを作る。保存するまで各設定には反映しない
    init(
        preferences: AppPreferences,
        localization: LocalizationManager,
        tabManager: FolderTabManager,
        updateSettings: UpdateSettingsManaging,
        shortcutRegistrar: ShortcutRegistering = HotKeyManager.shared,
        folderChooser: FolderChoosing = FolderManager(),
        screenCapturePermission: ScreenCapturePermissionProviding = ScreenCapturer(),
        openURL: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) },
        directoryExists: @escaping (String) -> Bool = SettingsViewModel.directoryExists(atPath:),
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        onToggleWindow: @escaping @MainActor () -> Void,
        onCaptureScreenshot: @escaping @MainActor () -> Void = {},
        accessibilityPermission: AccessibilityPermissionProviding = SystemAccessibilityPermission(),
        onShowClipboardHistory: @escaping @MainActor () -> Void = {},
        onClearClipboardHistory: @escaping @MainActor () -> Void = {},
        onShowSnippets: @escaping @MainActor () -> Void = {},
        onEditSnippets: @escaping @MainActor () -> Void = {}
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
        openEditorAfterScreenshot = preferences.openEditorAfterScreenshot
        imageDoubleClickAction = preferences.imageDoubleClickAction
        clipboardHistoryEnabled = preferences.clipboardHistoryEnabled
        clipboardHistoryShortcut = preferences.clipboardHistoryShortcut
        clipboardTextHistoryLimit = preferences.clipboardTextHistoryLimit
        clipboardImageHistoryLimit = preferences.clipboardImageHistoryLimit
        clipboardHistoryOptions = preferences.clipboardHistoryOptions
        snippetShortcut = preferences.snippetShortcut
        hasAccessibilityPermission = accessibilityPermission.isTrusted()
        hasScreenCapturePermission = screenCapturePermission.hasPermission()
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
        self.screenCapturePermission = screenCapturePermission
        self.openURL = openURL
        self.directoryExists = directoryExists
        self.homeDirectory = homeDirectory
        self.onToggleWindow = onToggleWindow
        self.onCaptureScreenshot = onCaptureScreenshot
        self.accessibilityPermission = accessibilityPermission
        self.onShowClipboardHistory = onShowClipboardHistory
        self.onClearClipboardHistory = onClearClipboardHistory
        self.onShowSnippets = onShowSnippets
        self.onEditSnippets = onEditSnippets

        // 設定を開いたまま一覧でタブを切り替えても、保存で元のタブへ戻さないよう下書きの選択を合わせる
        tabManager.$selectedTabID
            .dropFirst()
            .sink { [weak self] selectedID in
                MainActor.assumeIsolated {
                    self?.followListSelection(selectedID)
                }
            }
            .store(in: &cancellables)
    }

    /// 一覧で選んだタブが下書きにも残っていれば、下書きの選択もそのタブにする
    private func followListSelection(_ selectedID: FolderTab.ID?) {
        guard let selectedID,
              tabs.contains(where: { $0.id == selectedID }) else {
            return
        }
        selectedTabID = selectedID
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

    /// 保存先を未設定に戻す（表示中のフォルダ、なければデスクトップ）
    func clearScreenshotFolder() {
        screenshotFolderPath = ""
    }

    /// 保存先が未設定のときに実際に使うフォルダ。下書きのタブと選択に従う
    var defaultScreenshotFolderPath: String {
        ScreenshotGeometry.resolveFolder(
            customPath: "",
            tabs: tabs,
            selectedTabID: selectedTabID,
            homeDirectory: homeDirectory
        ).path
    }

    /// 設定したフォルダが見つからないときの警告。外付けディスクの取り外しなどもあるので、保存は止めない
    var screenshotFolderWarning: String? {
        let path = screenshotFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty, !directoryExists(path) else {
            return nil
        }
        return localization.localized(
            "This folder does not exist. Screenshots cannot be saved until you choose another folder."
        )
    }

    nonisolated static func directoryExists(atPath path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    func refreshScreenCapturePermission() {
        hasScreenCapturePermission = screenCapturePermission.hasPermission()
    }

    /// システムの許可ダイアログを出す。システムが出さない2回目以降は、システム設定の画面収録を開く
    func requestScreenCapturePermission() {
        if !screenCapturePermission.requestPermission(),
           let url = ScreenCapturer.screenRecordingSettingsURL {
            openURL(url)
        }
        refreshScreenCapturePermission()
    }

    func refreshAccessibilityPermission() {
        hasAccessibilityPermission = accessibilityPermission.isTrusted()
    }

    /// システムの許可ダイアログを出し、システム設定のアクセシビリティも開く
    func requestAccessibilityPermission() {
        accessibilityPermission.requestPermission()
        if let url = SystemAccessibilityPermission.settingsURL {
            openURL(url)
        }
        refreshAccessibilityPermission()
    }

    func restoreDefaultClipboardHistoryShortcut() {
        clipboardHistoryShortcut = AppSettings.defaultClipboardHistoryShortcut
    }

    func clearSnippetShortcut() {
        snippetShortcut = nil
    }

    /// スニペットの編集ウィンドウを開く。スニペットは設定の下書きにせず、編集ウィンドウですぐ保存する
    func editSnippets() {
        onEditSnippets()
    }

    /// 履歴の消去は下書きにせず、確認のうえすぐ行う
    func clearClipboardHistory() {
        onClearClipboardHistory()
    }

    /// 記録欄の記録の開始・終了。記録中は登録済みのグローバルショートカットを止める
    func setRecordingShortcut(_ isRecording: Bool) {
        isRecordingShortcut = isRecording
        let failedActions = shortcutRegistrar.setSuspended(isRecording)
        showRestoreFailures(failedActions)
    }

    /// 記録中にほかのアプリが同じキーを取ると、記録を終えても戻せない。黙って効かなくならないよう、その欄に知らせる
    private func showRestoreFailures(_ actions: [HotKeyAction]) {
        let message = localization.localized(
            "Could not turn this shortcut back on. It may now be used by another app."
        )
        for action in actions {
            switch action {
            case .toggleWindow:
                errorMessage = message
            case .captureScreenshot:
                screenshotErrorMessage = message
            case .showClipboardHistory, .showSnippets:
                clipboardErrorMessage = message
            case .cancelScreenshot:
                break
            }
        }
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

    @discardableResult
    func save() -> Bool {
        // 記録中のまま保存されても、止めたショートカットを必ず戻す
        isRecordingShortcut = false
        // 戻せなかったものは、変えていなければこのあと登録し直し、変えていれば新しいキーで登録する
        shortcutRegistrar.setSuspended(false)
        errorMessage = nil
        screenshotErrorMessage = nil
        clipboardErrorMessage = nil

        let toggleChanged = shortcut != preferences.shortcut
        let screenshotChanged = screenshotShortcut != preferences.screenshotShortcut

        if toggleChanged, !shortcut.isValid {
            errorMessage = localization.localized("Unsupported shortcut.")
            return false
        }
        if let screenshotShortcut {
            if screenshotChanged, !screenshotShortcut.isValid {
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

        let clipboardShortcut = clipboardHistoryEnabled ? clipboardHistoryShortcut : nil
        let clipboardChanged = clipboardShortcut != preferences.registeredClipboardHistoryShortcut
        if let clipboardShortcut {
            if clipboardChanged, !clipboardShortcut.isValid {
                clipboardErrorMessage = localization.localized("Unsupported shortcut.")
                return false
            }
            guard clipboardShortcut != shortcut, clipboardShortcut != screenshotShortcut else {
                clipboardErrorMessage = localization.localized(
                    "This shortcut is already used by another FloatPeek shortcut."
                )
                return false
            }
        }

        // スニペットも履歴と同じポップアップを使うので、記録をオフにしている間は登録しない
        let snippetShortcutToRegister = clipboardHistoryEnabled ? snippetShortcut : nil
        let snippetChanged = snippetShortcutToRegister != preferences.registeredSnippetShortcut
        if let snippetShortcutToRegister {
            if snippetChanged, !snippetShortcutToRegister.isValid {
                clipboardErrorMessage = localization.localized("Unsupported shortcut.")
                return false
            }
            guard snippetShortcutToRegister != shortcut,
                  snippetShortcutToRegister != screenshotShortcut,
                  snippetShortcutToRegister != clipboardShortcut else {
                clipboardErrorMessage = localization.localized(
                    "This shortcut is already used by another FloatPeek shortcut."
                )
                return false
            }
        }

        // ほかのショートカットと入れ替えたときにぶつからないよう、先に外しておく
        if clipboardChanged {
            shortcutRegistrar.registerShortcut(nil, for: .showClipboardHistory, action: onShowClipboardHistory)
        }
        if snippetChanged {
            shortcutRegistrar.registerShortcut(nil, for: .showSnippets, action: onShowSnippets)
        }
        guard registerChangedShortcuts(toggleChanged: toggleChanged, screenshotChanged: screenshotChanged) else {
            if clipboardChanged || snippetChanged {
                restoreSavedShortcuts(toggle: false, screenshot: false, clipboard: clipboardChanged, snippet: snippetChanged)
            }
            return false
        }
        let didRegisterClipboard = shortcutRegistrar.registerShortcut(
            clipboardShortcut,
            for: .showClipboardHistory,
            action: onShowClipboardHistory
        )
        if clipboardChanged, !didRegisterClipboard {
            // ほかのショートカットも保存済みの値へ戻し、設定を何も変えない
            restoreSavedShortcuts(
                toggle: toggleChanged,
                screenshot: screenshotChanged,
                clipboard: true,
                snippet: snippetChanged
            )
            clipboardErrorMessage = localization.localized(
                "Could not register this shortcut. It may already be used by another app."
            )
            return false
        }
        let didRegisterSnippet = shortcutRegistrar.registerShortcut(
            snippetShortcutToRegister,
            for: .showSnippets,
            action: onShowSnippets
        )
        if snippetChanged, !didRegisterSnippet {
            restoreSavedShortcuts(
                toggle: toggleChanged,
                screenshot: screenshotChanged,
                clipboard: clipboardChanged,
                snippet: true
            )
            clipboardErrorMessage = localization.localized(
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
        preferences.setOpenEditorAfterScreenshot(openEditorAfterScreenshot)
        preferences.setImageDoubleClickAction(imageDoubleClickAction)
        preferences.setClipboardHistoryShortcut(clipboardHistoryShortcut)
        preferences.setSnippetShortcut(snippetShortcut)
        preferences.setClipboardHistoryEnabled(clipboardHistoryEnabled)
        preferences.setClipboardHistoryLimits(text: clipboardTextHistoryLimit, image: clipboardImageHistoryLimit)
        clipboardTextHistoryLimit = preferences.clipboardTextHistoryLimit
        clipboardImageHistoryLimit = preferences.clipboardImageHistoryLimit
        preferences.setClipboardHistoryOptions(clipboardHistoryOptions)
        clipboardHistoryOptions = preferences.clipboardHistoryOptions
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

    /// 変えたショートカットだけを登録し直す。変えていないものの登録に失敗しても保存は止めない
    /// （起動時に登録できなかったキーが残っていても、言語などほかの設定を保存できるようにする）
    private func registerChangedShortcuts(toggleChanged: Bool, screenshotChanged: Bool) -> Bool {
        // 2つを入れ替えたときに古い登録とぶつからないよう、撮影側をいったん外してから登録し直す
        if toggleChanged, screenshotChanged {
            shortcutRegistrar.registerShortcut(nil, for: .captureScreenshot, action: onCaptureScreenshot)
        }

        let didRegisterToggle = shortcutRegistrar.registerShortcut(
            shortcut,
            for: .toggleWindow,
            action: onToggleWindow
        )
        if toggleChanged, !didRegisterToggle {
            restoreSavedShortcuts(toggle: true, screenshot: screenshotChanged, clipboard: false)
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
        if screenshotChanged, !didRegisterScreenshot {
            // 表示切り替えも保存済みの値へ戻し、設定を何も変えない
            restoreSavedShortcuts(toggle: toggleChanged, screenshot: true, clipboard: false)
            screenshotErrorMessage = localization.localized(
                "Could not register this shortcut. It may already be used by another app."
            )
            return false
        }
        return true
    }

    /// 指定したショートカットを保存済みの値へ戻す。
    /// 入れ替えた値どうしがぶつからないよう、戻す前に対象をまとめて外す
    private func restoreSavedShortcuts(toggle: Bool, screenshot: Bool, clipboard: Bool, snippet: Bool = false) {
        if toggle {
            shortcutRegistrar.registerShortcut(nil, for: .toggleWindow, action: onToggleWindow)
        }
        if screenshot {
            shortcutRegistrar.registerShortcut(nil, for: .captureScreenshot, action: onCaptureScreenshot)
        }
        if clipboard {
            shortcutRegistrar.registerShortcut(nil, for: .showClipboardHistory, action: onShowClipboardHistory)
        }
        if snippet {
            shortcutRegistrar.registerShortcut(nil, for: .showSnippets, action: onShowSnippets)
        }

        if toggle {
            shortcutRegistrar.registerShortcut(preferences.shortcut, for: .toggleWindow, action: onToggleWindow)
        }
        if screenshot {
            shortcutRegistrar.registerShortcut(
                preferences.screenshotShortcut,
                for: .captureScreenshot,
                action: onCaptureScreenshot
            )
        }
        if clipboard {
            shortcutRegistrar.registerShortcut(
                preferences.registeredClipboardHistoryShortcut,
                for: .showClipboardHistory,
                action: onShowClipboardHistory
            )
        }
        if snippet {
            shortcutRegistrar.registerShortcut(
                preferences.registeredSnippetShortcut,
                for: .showSnippets,
                action: onShowSnippets
            )
        }
    }
}

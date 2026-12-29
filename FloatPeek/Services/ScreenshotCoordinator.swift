import AppKit

/// 範囲選択の結果。切り抜いた画像と、画面のポイントに対する画素の倍率
struct ScreenshotSelection {
    let image: CGImage
    let scale: CGFloat
}

/// 撮影した画面を表示して範囲を選ばせる。キャンセルなら nil を返す
@MainActor
protocol ScreenshotSelecting: AnyObject {
    func selectArea(on screens: [CapturedScreen], completion: @escaping @MainActor (ScreenshotSelection?) -> Void)
}

/// 撮影や保存に失敗したときの知らせ方
@MainActor
protocol ScreenshotAlerting {
    func showPermissionRequired()
    func showCaptureFailed()
    func showSaveFailed(folderURL: URL, copiedToClipboard: Bool)
}

/// ショートカットから、撮影、範囲選択、保存、コピーまでを進める
@MainActor
final class ScreenshotCoordinator {
    static let shared = ScreenshotCoordinator()

    private let capturer: ScreenCapturing
    private let selector: ScreenshotSelecting
    private let alerts: ScreenshotAlerting
    private let preferences: AppPreferences
    private let tabsProvider: @MainActor () -> (tabs: [FolderTab], selectedTabID: FolderTab.ID?)
    private let pasteboard: NSPasteboard
    private let homeDirectory: URL
    private let now: () -> Date
    private let onSaved: @MainActor (URL) -> Void
    private let openEditor: @MainActor (URL, _ copiedToClipboard: Bool) -> Void

    /// 撮影中にもう一度ショートカットを押しても、重ねて始めない
    private(set) var isCapturing = false

    init(
        capturer: ScreenCapturing = ScreenCapturer(),
        selector: ScreenshotSelecting = ScreenshotOverlayController(),
        alerts: ScreenshotAlerting = ScreenshotAlertPresenter(),
        preferences: AppPreferences = .shared,
        tabsProvider: @escaping @MainActor () -> (tabs: [FolderTab], selectedTabID: FolderTab.ID?) = {
            (ScreenshotCoordinator.savedTabs(), ScreenshotCoordinator.savedSelectedTabID())
        },
        pasteboard: NSPasteboard = .general,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        now: @escaping () -> Date = Date.init,
        onSaved: @escaping @MainActor (URL) -> Void = { url in
            ScreenshotCoordinator.playCaptureSound()
            AppCoordinator.shared.requestReveal(of: url)
        },
        openEditor: @escaping @MainActor (URL, _ copiedToClipboard: Bool) -> Void = { url, copiedToClipboard in
            // 撮ったばかりの画像なので、-edited の複製を作らずそのまま上書きする
            ImageEditorWindowController.shared.openCapturedScreenshot(at: url, copiedToClipboard: copiedToClipboard)
        }
    ) {
        self.capturer = capturer
        self.selector = selector
        self.alerts = alerts
        self.preferences = preferences
        self.tabsProvider = tabsProvider
        self.pasteboard = pasteboard
        self.homeDirectory = homeDirectory
        self.now = now
        self.onSaved = onSaved
        self.openEditor = openEditor
    }

    /// ショートカットから呼ぶ
    func beginCapture() {
        Task {
            await capture()
        }
    }

    /// 撮影から保存までを行う。保存したファイルを返す（キャンセルや失敗なら nil）
    @discardableResult
    func capture() async -> URL? {
        guard !isCapturing else {
            return nil
        }
        // アラート表示中にショートカットを押しても重ねて始めないよう、権限の確認より先に立てる
        isCapturing = true
        defer { isCapturing = false }

        guard capturer.hasPermission() else {
            // 初回はシステムのダイアログだけを出す。2回目以降はシステムが出さないので、設定への案内を出す
            if !capturer.requestPermission() {
                alerts.showPermissionRequired()
            }
            return nil
        }

        let screens: [CapturedScreen]
        do {
            screens = try await capturer.captureScreens()
        } catch {
            NSLog("FloatPeek: failed to capture the screen. %@", String(describing: error))
            if capturer.hasPermission() {
                alerts.showCaptureFailed()
            } else {
                alerts.showPermissionRequired()
            }
            return nil
        }

        let selection = await withCheckedContinuation { continuation in
            selector.selectArea(on: screens) { selection in
                continuation.resume(returning: selection)
            }
        }
        guard let selection else {
            return nil
        }
        return save(selection)
    }

    /// 保存先へ保存する。設定が ON なら、保存より先にクリップボードへコピーする
    @discardableResult
    func save(_ selection: ScreenshotSelection) -> URL? {
        // 貼り付け先で Retina の画像が 2 倍の大きさにならないよう、クリップボードにも DPI を書く
        let dpi = 72 * selection.scale
        var copiedToClipboard = false
        if preferences.copyScreenshotToClipboard {
            copiedToClipboard = AnnotatedImageExporter.copyToPasteboard(selection.image, dpi: dpi, pasteboard: pasteboard)
        }

        let savedTabs = tabsProvider()
        let folderURL = ScreenshotGeometry.resolveFolder(
            customPath: preferences.screenshotFolderPath,
            tabs: savedTabs.tabs,
            selectedTabID: savedTabs.selectedTabID,
            homeDirectory: homeDirectory
        )
        do {
            let savedURL = try AnnotatedImageExporter.saveScreenshot(
                selection.image,
                in: folderURL,
                date: now(),
                dpi: dpi,
                format: preferences.screenshotFileFormat,
                template: preferences.screenshotFileNameTemplate
            )
            onSaved(savedURL)
            if preferences.openEditorAfterScreenshot {
                openEditor(savedURL, copiedToClipboard)
            }
            return savedURL
        } catch {
            NSLog("FloatPeek: failed to save the screenshot. %@", String(describing: error))
            // 撮った画像を失わないよう、保存できなかったときは設定にかかわらずクリップボードに残す
            if !copiedToClipboard {
                copiedToClipboard = AnnotatedImageExporter.copyToPasteboard(selection.image, dpi: dpi, pasteboard: pasteboard)
            }
            alerts.showSaveFailed(folderURL: folderURL, copiedToClipboard: copiedToClipboard)
            return nil
        }
    }

    /// 設定に保存されたフォルダタブ。タブ導入前の単一フォルダの設定も読む
    static func savedTabs(from userDefaults: PreferencesStoring = AppEnvironment.preferences) -> [FolderTab] {
        if let data = userDefaults.data(forKey: AppSettings.folderTabsKey),
           let tabs = try? JSONDecoder().decode([FolderTab].self, from: data) {
            return tabs
        }
        if let legacyPath = userDefaults.string(forKey: AppSettings.selectedFolderPathKey), !legacyPath.isEmpty {
            return [FolderTab(folderPath: legacyPath)]
        }
        return []
    }

    /// 一覧で表示中のタブ。撮った画像がすぐ一覧に出るよう、保存先の既定に使う
    static func savedSelectedTabID(from userDefaults: PreferencesStoring = AppEnvironment.preferences) -> FolderTab.ID? {
        userDefaults.string(forKey: AppSettings.selectedFolderTabIDKey).flatMap(UUID.init(uuidString:))
    }

    /// システムの撮影音。見つからなければ短い効果音にする
    static func playCaptureSound() {
        let systemSoundURL = URL(
            fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
        )
        let sound = NSSound(contentsOf: systemSoundURL, byReference: true) ?? NSSound(named: "Tink")
        sound?.play()
    }
}

/// 失敗をアラートで知らせる
@MainActor
struct ScreenshotAlertPresenter: ScreenshotAlerting {
    func showPermissionRequired() {
        let alert = makeAlert(
            title: localized("Screen Recording permission is required"),
            message: localized(
                "Allow FloatPeek in System Settings > Privacy & Security > Screen Recording, then try again. You may need to restart FloatPeek."
            )
        )
        alert.addButton(withTitle: localized("Open System Settings"))
        alert.addButton(withTitle: localized("Cancel"))
        if run(alert) == .alertFirstButtonReturn, let url = ScreenCapturer.screenRecordingSettingsURL {
            NSWorkspace.shared.open(url)
        }
    }

    func showCaptureFailed() {
        let alert = makeAlert(title: localized("Could not capture the screen."), message: "")
        alert.addButton(withTitle: localized("OK"))
        run(alert)
    }

    func showSaveFailed(folderURL: URL, copiedToClipboard: Bool) {
        var message = localizedFormat("The screenshot could not be saved to %@.", folderURL.path)
        if copiedToClipboard {
            message += "\n" + localized("The image was copied to the clipboard instead.")
        }
        let alert = makeAlert(
            title: localized("Could not save the screenshot."),
            message: message
        )
        alert.addButton(withTitle: localized("OK"))
        run(alert)
    }

    private func makeAlert(title: String, message: String) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        return alert
    }

    /// 他のアプリの前でも見えるよう、アプリを前面に出してから表示する
    @discardableResult
    private func run(_ alert: NSAlert) -> NSApplication.ModalResponse {
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal()
    }
}

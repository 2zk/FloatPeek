import AppKit
import CoreServices
import SwiftUI

@main
struct FloatPeekApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var localization = LocalizationManager.shared
    @StateObject private var preferences = AppPreferences.shared
    @StateObject private var tabManager = FolderTabManager()
    @StateObject private var appCoordinator = AppCoordinator.shared
    @StateObject private var updateManager = UpdateManager()

    var body: some Scene {
        Window("FloatPeek", id: "main") {
            ContentView()
                .frame(minWidth: WindowManager.defaultWindowSize.width, minHeight: 480)
                .environmentObject(localization)
                .environmentObject(preferences)
                .environmentObject(tabManager)
                .environmentObject(appCoordinator)
                .environmentObject(updateManager)
                .environment(\.locale, localization.locale)
        }
        .defaultSize(WindowManager.defaultWindowSize)
        .commands {
            CommandGroup(replacing: .newItem) {}

            CommandGroup(replacing: .appInfo) {
                Button(localization.localized("About FloatPeek")) {
                    AboutPanelPresenter.show()
                }
            }

            CommandGroup(replacing: .appSettings) {
                // ボタンを押した時点ではなく、メニューを組み立てる時点の参照を渡す
                let preferences = preferences
                let localization = localization
                let tabManager = tabManager
                let updateManager = updateManager
                Button(localization.localized("Settings…")) {
                    SettingsWindowController.shared.show(
                        preferences: preferences,
                        localization: localization,
                        tabManager: tabManager,
                        updateManager: updateManager
                    )
                }
                .keyboardShortcut(",", modifiers: [.command])
            }
        }
    }
}

@MainActor
enum AboutPanelPresenter {
    static var credits: NSAttributedString {
        let credits = NSMutableAttributedString(string: AppLinks.repositoryName)
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .center
        credits.addAttributes(
            [
                .link: AppLinks.repositoryURL,
                .paragraphStyle: paragraphStyle
            ],
            range: NSRange(location: 0, length: credits.length)
        )
        return credits
    }

    static func show() {
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        // AppKit の既定の処理より先に受け取るため、起動完了前に登録する
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleQuitAppleEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kCoreEventClass),
            andEventID: AEEventID(kAEQuitApplication)
        )
    }

    /// 更新後の再起動と同じく、設定画面とシートを閉じてから終了する
    private lazy var sheetClosingTerminator = SparkleUpdateLifecycleDelegate(
        dismissSettings: { AppCoordinator.shared.dismissSettings() }
    )

    /// システム設定の「終了して再度開く」などの外部からの終了要求。
    /// AppKit はシートを開いているウィンドウがあると終了を断るため、設定画面とシートを閉じてから終了する。
    /// 保存していない設定の変更は破棄する
    @objc private func handleQuitAppleEvent(
        _ event: NSAppleEventDescriptor,
        withReplyEvent replyEvent: NSAppleEventDescriptor
    ) {
        if Self.confirmsQuit(fromSenderBundleIdentifier: Self.senderBundleIdentifier(of: event)) {
            // Dock の「終了」は ⌘Q と同じく、未コピーの注釈を確かめる。ダイアログの表示中は終了しない
            guard NSApp.modalWindow == nil,
                  ImageEditorWindowController.shared.confirmTermination() else {
                return
            }
        } else if NSApp.modalWindow != nil {
            // 警告ダイアログなどのモーダルを開いていれば止める。終了はモーダルが終わってから行われる
            NSApp.abortModal()
        }
        sheetClosingTerminator.requestTerminationForRelaunch()
    }

    /// 終了要求の送り元が、ユーザーの操作（Dock の「終了」、⌘Tab 中の Q）か
    nonisolated static func confirmsQuit(fromSenderBundleIdentifier bundleIdentifier: String?) -> Bool {
        bundleIdentifier == "com.apple.dock"
    }

    private static func senderBundleIdentifier(of event: NSAppleEventDescriptor) -> String? {
        guard let pid = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value,
              pid > 0 else {
            return nil
        }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// ⌘Q などで終了するとき、コピーも保存もしていない注釈があれば破棄してよいか確かめる。
    /// 更新後の再起動や外部からの終了要求では、終了が止まらないよう確かめない（Dock からの終了は送り元で確かめ済み）
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if SparkleUpdateLifecycleDelegate.isTerminatingWithoutConfirmation
            || ImageEditorWindowController.shared.confirmTermination() {
            return .terminateNow
        }
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard !AppEnvironment.isRunningTests else {
            return
        }
        ClipboardHistoryController.shared.clearOnQuitIfNeeded()
    }

    /// Dock アイコンのクリックなどで再度開かれたとき、隠しているウィンドウを表示する
    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        !WindowManager.shared.showWindowIfHidden()
    }

    func applicationWillHide(_ notification: Notification) {
        QuickLookManager.shared.closePreviewIfVisible()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !AppEnvironment.isRunningTests else {
            return
        }

        let shortcut = AppPreferences.shared.shortcut
        let didRegisterShortcut = HotKeyManager.shared.registerShortcut(shortcut, for: .toggleWindow) {
            WindowManager.shared.toggleWindow()
        }
        if !didRegisterShortcut {
            showShortcutUnavailableAlert(for: shortcut)
        }

        // スクリーンショットのショートカットは、設定画面で登録したときだけ使う
        if let screenshotShortcut = AppPreferences.shared.screenshotShortcut {
            let didRegisterScreenshot = HotKeyManager.shared.registerShortcut(
                screenshotShortcut,
                for: .captureScreenshot
            ) {
                ScreenshotCoordinator.shared.beginCapture()
            }
            if !didRegisterScreenshot {
                showShortcutUnavailableAlert(for: screenshotShortcut)
            }
        }

        // クリップボード履歴は記録をオンにしているときだけショートカットを登録する
        ClipboardHistoryController.shared.start()
        if let clipboardShortcut = AppPreferences.shared.registeredClipboardHistoryShortcut {
            let didRegisterClipboard = HotKeyManager.shared.registerShortcut(
                clipboardShortcut,
                for: .showClipboardHistory
            ) {
                ClipboardHistoryPanelController.shared.toggle()
            }
            if !didRegisterClipboard {
                showShortcutUnavailableAlert(for: clipboardShortcut)
            }
        }
        if let snippetShortcut = AppPreferences.shared.registeredSnippetShortcut {
            let didRegisterSnippet = HotKeyManager.shared.registerShortcut(
                snippetShortcut,
                for: .showSnippets
            ) {
                ClipboardHistoryPanelController.shared.toggleSnippets()
            }
            if !didRegisterSnippet {
                showShortcutUnavailableAlert(for: snippetShortcut)
            }
        }
    }

    private func showShortcutUnavailableAlert(for shortcut: KeyboardShortcut) {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = localized("Global shortcut unavailable")
            alert.informativeText = localizedFormat(
                "%@ could not be registered. Choose another shortcut in Settings.",
                shortcut.displayName
            )
            alert.addButton(withTitle: localized("OK"))
            alert.runModal()
        }
    }
}

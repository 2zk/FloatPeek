import AppKit
import ApplicationServices
import Carbon

/// アクセシビリティの許可。前面のアプリへの貼り付けとキャレット位置の取得に要る
@MainActor
protocol AccessibilityPermissionProviding {
    func isTrusted() -> Bool
    /// 未許可なら、システムの許可ダイアログを出す
    func requestPermission()
}

struct SystemAccessibilityPermission: AccessibilityPermissionProviding {
    static let settingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )

    func isTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    func requestPermission() {
        // kAXTrustedCheckOptionPrompt の値。グローバル変数を参照すると並行処理の検査に掛かるため文字列で渡す
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
}

/// 履歴の項目をクリップボードへ戻し、前面のアプリへ ⌘V を送る
@MainActor
final class ClipboardPaster {
    static let shared = ClipboardPaster()

    enum Result: Equatable {
        /// クリップボードへ戻して ⌘V を送った
        case pasted
        /// アクセシビリティが未許可なので、クリップボードへ戻すだけにした
        case copiedOnly
        /// 画像ファイルが読めないなど、クリップボードへ戻せなかった
        case failed
    }

    private let pasteboard: NSPasteboard
    private let store: ClipboardHistoryStore
    private let monitor: ClipboardMonitor
    private let accessibility: AccessibilityPermissionProviding
    private let sendPasteKey: @MainActor () -> Void
    /// 「選択後に自動でペースト」。オフならクリップボードへ戻すだけにする
    private let pastesAfterChoosing: @MainActor () -> Bool

    init(
        pasteboard: NSPasteboard = .general,
        store: ClipboardHistoryStore = .shared,
        monitor: ClipboardMonitor = .shared,
        accessibility: AccessibilityPermissionProviding = SystemAccessibilityPermission(),
        sendPasteKey: @escaping @MainActor () -> Void = ClipboardPaster.postCommandV,
        pastesAfterChoosing: @escaping @MainActor () -> Bool = {
            AppPreferences.shared.clipboardHistoryOptions.pastesAfterChoosing
        }
    ) {
        self.pasteboard = pasteboard
        self.store = store
        self.monitor = monitor
        self.accessibility = accessibility
        self.sendPasteKey = sendPasteKey
        self.pastesAfterChoosing = pastesAfterChoosing
    }

    /// ポップアップを閉じてから呼ぶ。キー入力が元のアプリへ戻るよう、⌘V は少し待ってから送る
    @discardableResult
    func paste(_ item: ClipboardHistoryItem) -> Result {
        // まだ記録していないコピーがあれば先に記録する。書き戻しで変更回数を上書きすると、そのコピーを取りこぼす
        if monitor.isRunning {
            monitor.checkForChanges()
        }
        guard write(item) else {
            // 画像ファイルが外から消されていれば、二度と戻せないので履歴から外す
            if case .image(let clip) = item,
               !FileManager.default.fileExists(atPath: store.imageURL(for: clip).path) {
                store.remove(item)
            }
            return .failed
        }
        monitor.ignoreCurrentChange()
        store.recordUse(of: item)
        return pasteIntoFrontApp()
    }

    /// スニペットの本文をクリップボードへ載せて貼り付ける。スニペットはコピーの履歴には残さない
    @discardableResult
    func paste(_ snippet: Snippet) -> Result {
        if monitor.isRunning {
            monitor.checkForChanges()
        }
        pasteboard.clearContents()
        guard pasteboard.setString(snippet.content, forType: .string) else {
            return .failed
        }
        monitor.ignoreCurrentChange()
        return pasteIntoFrontApp()
    }

    /// クリップボードへ載せたあと、設定と許可に応じて ⌘V を送る
    private func pasteIntoFrontApp() -> Result {
        // 自動で貼り付けない設定なら、アクセシビリティの許可も求めない
        guard pastesAfterChoosing() else {
            return .copiedOnly
        }
        guard accessibility.isTrusted() else {
            accessibility.requestPermission()
            return .copiedOnly
        }

        let sendPasteKey = sendPasteKey
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            MainActor.assumeIsolated {
                sendPasteKey()
            }
        }
        return .pasted
    }

    private func write(_ item: ClipboardHistoryItem) -> Bool {
        switch item {
        case .text(let clip):
            pasteboard.clearContents()
            return pasteboard.setString(clip.text, forType: .string)
        case .image(let clip):
            guard let pngData = try? Data(contentsOf: store.imageURL(for: clip)) else {
                return false
            }
            pasteboard.clearContents()
            // TIFF しか受け取らないアプリもあるので両方を載せる
            let tiffData = NSBitmapImageRep(data: pngData)?.tiffRepresentation
            var didWrite = pasteboard.setData(pngData, forType: .png)
            if let tiffData {
                didWrite = pasteboard.setData(tiffData, forType: .tiff) || didWrite
            }
            return didWrite
        }
    }

    /// 前面のアプリへ ⌘V を送る。V は US 配列の位置のキーコードを使う
    static func postCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let keyCode = CGKeyCode(kVK_ANSI_V)
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        keyDown?.flags = .maskCommand
        keyUp?.flags = .maskCommand
        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)
    }
}

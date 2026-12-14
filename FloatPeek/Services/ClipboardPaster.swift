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

    init(
        pasteboard: NSPasteboard = .general,
        store: ClipboardHistoryStore = .shared,
        monitor: ClipboardMonitor = .shared,
        accessibility: AccessibilityPermissionProviding = SystemAccessibilityPermission(),
        sendPasteKey: @escaping @MainActor () -> Void = ClipboardPaster.postCommandV
    ) {
        self.pasteboard = pasteboard
        self.store = store
        self.monitor = monitor
        self.accessibility = accessibility
        self.sendPasteKey = sendPasteKey
    }

    /// ポップアップを閉じてから呼ぶ。キー入力が元のアプリへ戻るよう、⌘V は少し待ってから送る
    @discardableResult
    func paste(_ item: ClipboardHistoryItem) -> Result {
        guard write(item) else {
            return .failed
        }
        monitor.ignoreCurrentChange()
        store.moveToTop(item)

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

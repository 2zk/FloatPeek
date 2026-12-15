import Carbon
import Foundation

/// グローバルショートカットの種類。値は Carbon のホットキー ID に使う
enum HotKeyAction: UInt32, CaseIterable {
    /// FloatPeek の表示・非表示
    case toggleWindow = 1
    /// 範囲を選んでスクリーンショットを撮る
    case captureScreenshot = 2
    /// 範囲選択中の Esc。選択画面がキー入力を受け取れなくなっても閉じられるよう、選択中だけ登録する
    case cancelScreenshot = 3
    /// クリップボード履歴のポップアップ
    case showClipboardHistory = 4
    /// スニペットのタブでポップアップを開く
    case showSnippets = 5
}

@MainActor
final class HotKeyManager {
    static let shared = HotKeyManager()

    nonisolated private static let signature = HotKeyManager.fourCharacterCode("FlPk")

    private struct Registration {
        let hotKey: EventHotKeyRef
        let shortcut: KeyboardShortcut
    }

    private var eventHandler: EventHandlerRef?
    private var registrations: [HotKeyAction: Registration] = [:]
    private var actions: [HotKeyAction: @MainActor () -> Void] = [:]
    /// 一時停止中に外したショートカット。nil なら停止していない
    private var suspendedShortcuts: [HotKeyAction: KeyboardShortcut]?

    private init() {}

    /// ショートカットを登録する。`nil` なら登録を外す。失敗したときは以前の登録と動作を残す
    @discardableResult
    func registerShortcut(
        _ shortcut: KeyboardShortcut?,
        for id: HotKeyAction,
        action: @escaping @MainActor () -> Void
    ) -> Bool {
        // 停止中に登録し直したものは、再開時に古い値で戻さない
        suspendedShortcuts?[id] = nil

        guard let shortcut else {
            unregisterHotKey(for: id)
            actions[id] = nil
            return true
        }

        guard installEventHandlerIfNeeded() else {
            return false
        }

        if registrations[id]?.shortcut == shortcut {
            actions[id] = action
            return true
        }

        let previousShortcut = registrations[id]?.shortcut
        unregisterHotKey(for: id)

        let status = registerHotKey(shortcut, for: id)
        guard status == noErr else {
            NSLog("FloatPeek: failed to register global shortcut %@. status=%d", shortcut.displayName, status)
            if let previousShortcut,
               registerHotKey(previousShortcut, for: id) != noErr {
                NSLog("FloatPeek: failed to restore global shortcut %@.", previousShortcut.displayName)
            }
            return false
        }

        actions[id] = action
        return true
    }

    /// ショートカットの記録中は、登録済みのキーを押しても記録できるよう一時的に外す。
    /// 再開したときは、戻せなかった用途を返す（記録中にほかのアプリが同じキーを取った場合など）
    @discardableResult
    func setSuspended(_ isSuspended: Bool) -> [HotKeyAction] {
        if isSuspended {
            guard suspendedShortcuts == nil else {
                return []
            }
            suspendedShortcuts = registrations.mapValues(\.shortcut)
            HotKeyAction.allCases.forEach(unregisterHotKey(for:))
            return []
        }

        guard let shortcuts = suspendedShortcuts else {
            return []
        }
        suspendedShortcuts = nil
        var failedActions: [HotKeyAction] = []
        for (id, shortcut) in shortcuts where registrations[id] == nil {
            let status = registerHotKey(shortcut, for: id)
            if status != noErr {
                NSLog("FloatPeek: failed to restore global shortcut %@. status=%d", shortcut.displayName, status)
                failedActions.append(id)
            }
        }
        return failedActions.sorted { $0.rawValue < $1.rawValue }
    }

    private func installEventHandlerIfNeeded() -> Bool {
        if eventHandler != nil {
            return true
        }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        var handlerReference: EventHandlerRef?
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let event,
                      let userData else {
                    return OSStatus(eventNotHandledErr)
                }

                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )

                guard status == noErr,
                      hotKeyID.signature == HotKeyManager.signature,
                      let id = HotKeyAction(rawValue: hotKeyID.id) else {
                    return OSStatus(eventNotHandledErr)
                }

                let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in
                    manager.actions[id]?()
                }
                return noErr
            },
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &handlerReference
        )

        guard status == noErr else {
            NSLog("FloatPeek: failed to install global shortcut handler. status=%d", status)
            return false
        }

        eventHandler = handlerReference
        return true
    }

    /// 成功した場合だけ登録状態を更新する
    @discardableResult
    private func registerHotKey(_ shortcut: KeyboardShortcut, for id: HotKeyAction) -> OSStatus {
        var hotKeyReference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.carbonModifiers,
            EventHotKeyID(signature: Self.signature, id: id.rawValue),
            GetApplicationEventTarget(),
            0,
            &hotKeyReference
        )

        guard status == noErr, let hotKeyReference else {
            return status == noErr ? OSStatus(eventInternalErr) : status
        }

        registrations[id] = Registration(hotKey: hotKeyReference, shortcut: shortcut)
        return status
    }

    private func unregisterHotKey(for id: HotKeyAction) {
        guard let registration = registrations.removeValue(forKey: id) else {
            return
        }

        UnregisterEventHotKey(registration.hotKey)
    }

    nonisolated private static func fourCharacterCode(_ string: String) -> OSType {
        string.utf8.reduce(0) { result, character in
            (result << 8) + OSType(character)
        }
    }

}

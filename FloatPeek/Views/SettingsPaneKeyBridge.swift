@preconcurrency import AppKit
import Carbon
import SwiftUI

/// 設定画面で Ctrl+Tab（Shift で逆順）を受け取り、タブを切り替える。
/// 文字入力欄にフォーカスがあっても効くよう、ウィンドウへ届く前のキー入力を見る
struct SettingsPaneKeyBridge: NSViewRepresentable {
    enum Direction: Equatable {
        case next
        case previous
    }

    /// 記録欄が記録中のときは false にして、キーを記録欄へ渡す
    let isEnabled: Bool
    let onSwitch: (Direction) -> Void

    /// Ctrl+Tab は次、Ctrl+Shift+Tab は前。ほかのキーは nil。
    /// キー監視のクロージャから呼ぶため、状態を持たない判定としてメインアクターから外す
    nonisolated static func direction(keyCode: Int, modifiers: NSEvent.ModifierFlags) -> Direction? {
        guard keyCode == kVK_Tab else {
            return nil
        }

        switch modifiers.intersection([.command, .option, .control, .shift]) {
        case .control:
            return .next
        case [.control, .shift]:
            return .previous
        default:
            return nil
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(isEnabled: isEnabled, onSwitch: onSwitch)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.hostView = view
        context.coordinator.installMonitor()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.isEnabled = isEnabled
        context.coordinator.onSwitch = onSwitch
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.removeMonitor()
    }

    final class Coordinator: @unchecked Sendable {
        var isEnabled: Bool
        var onSwitch: (Direction) -> Void
        weak var hostView: NSView?
        private var monitor: Any?

        init(isEnabled: Bool, onSwitch: @escaping (Direction) -> Void) {
            self.isEnabled = isEnabled
            self.onSwitch = onSwitch
        }

        func installMonitor() {
            guard monitor == nil else {
                return
            }

            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let direction = SettingsPaneKeyBridge.direction(
                    keyCode: Int(event.keyCode),
                    modifiers: event.modifierFlags
                ) else {
                    return event
                }

                let windowNumber = event.windowNumber
                let didHandle = MainActor.assumeIsolated { [weak self] in
                    // 設定画面のウィンドウへの入力だけを扱う
                    guard let self,
                          self.isEnabled,
                          let hostWindow = self.hostView?.window,
                          NSApp.window(withWindowNumber: windowNumber) === hostWindow else {
                        return false
                    }

                    self.onSwitch(direction)
                    return true
                }

                return didHandle ? nil : event
            }
        }

        func removeMonitor() {
            guard let monitor else {
                return
            }

            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }

        deinit {
            removeMonitor()
        }
    }
}

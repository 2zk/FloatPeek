@preconcurrency import AppKit
import Carbon
import SwiftUI

struct KeyboardEventBridge: NSViewRepresentable {
    let onKeyDown: (HandledKey) -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(onKeyDown: onKeyDown)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.hostView = view
        context.coordinator.installMonitor()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onKeyDown = onKeyDown
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.removeMonitor()
    }

    /// 一覧のあるウィンドウか Quick Look パネルへのキー入力だけを一覧操作として扱う。
    /// ウィンドウ非表示中の入力や、シート・更新ダイアログなど別ウィンドウへの入力は処理しない
    @MainActor
    static func shouldHandleKeyEvent(
        eventWindow: NSWindow?,
        hostWindow: NSWindow?,
        previewPanel: NSWindow?
    ) -> Bool {
        guard let eventWindow else {
            return false
        }

        if eventWindow === previewPanel {
            return true
        }

        return eventWindow === hostWindow && eventWindow.attachedSheet == nil
    }

    final class Coordinator: @unchecked Sendable {
        var onKeyDown: (HandledKey) -> Bool
        weak var hostView: NSView?
        private var monitor: Any?

        init(onKeyDown: @escaping (HandledKey) -> Bool) {
            self.onKeyDown = onKeyDown
        }

        func installMonitor() {
            guard monitor == nil else {
                return
            }

            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let handledKey = HandledKey(event: event) else {
                    return event
                }

                let windowNumber = event.windowNumber
                let didHandle = MainActor.assumeIsolated { [weak self] in
                    guard let self,
                          NSApp.modalWindow == nil,
                          KeyboardEventBridge.shouldHandleKeyEvent(
                            eventWindow: NSApp.window(withWindowNumber: windowNumber),
                            hostWindow: self.hostView?.window,
                            previewPanel: QuickLookManager.shared.visiblePreviewPanel
                          ) else {
                        return false
                    }

                    return self.onKeyDown(handledKey)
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

enum HandledKey: Sendable {
    case `return`
    case escape
    case space
    case arrow(FileSelection.Direction, extendingSelection: Bool)
    case selectAll
    case copy
    case editImage
    case moveToTrash
    case selectNextTab
    case selectPreviousTab

    init?(event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let extendingSelection = modifiers.contains(.shift)

        switch Int(event.keyCode) {
        case kVK_Return, kVK_ANSI_KeypadEnter:
            self = .return
        case kVK_Escape:
            self = .escape
        case kVK_Space:
            self = .space
        case kVK_LeftArrow:
            self = .arrow(.left, extendingSelection: extendingSelection)
        case kVK_RightArrow:
            self = .arrow(.right, extendingSelection: extendingSelection)
        case kVK_DownArrow:
            self = .arrow(.down, extendingSelection: extendingSelection)
        case kVK_UpArrow:
            self = .arrow(.up, extendingSelection: extendingSelection)
        case kVK_ANSI_A where modifiers == .command || modifiers == .control:
            self = .selectAll
        case kVK_ANSI_C where modifiers == .command:
            self = .copy
        case kVK_ANSI_E where modifiers.isEmpty && !event.isARepeat:
            self = .editImage
        case kVK_Tab where modifiers == .control:
            self = .selectNextTab
        case kVK_Tab where modifiers == [.control, .shift]:
            self = .selectPreviousTab
        case kVK_Delete, kVK_ForwardDelete:
            guard modifiers.isEmpty || modifiers == .command, !event.isARepeat else {
                return nil
            }
            self = .moveToTrash
        default:
            return nil
        }
    }
}

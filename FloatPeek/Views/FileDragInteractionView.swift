import AppKit
import SwiftUI

struct FileDragInteractionView: NSViewRepresentable {
    let isSelected: Bool
    let canEditImage: Bool
    let dragURLs: () -> [URL]
    let onSelect: (FileBrowserViewModel.SelectionMode) -> Void
    let onAction: (FileAction) -> Void

    func makeNSView(context: Context) -> FileDragInteractionNSView {
        let view = FileDragInteractionNSView()
        update(view)
        return view
    }

    func updateNSView(_ nsView: FileDragInteractionNSView, context: Context) {
        update(nsView)
    }

    private func update(_ view: FileDragInteractionNSView) {
        view.isSelected = isSelected
        view.canEditImage = canEditImage
        view.dragURLs = dragURLs
        view.onSelect = onSelect
        view.onAction = onAction
    }
}

final class FileDragInteractionNSView: NSView, NSDraggingSource {
    var isSelected = false
    var canEditImage = false
    var dragURLs: (() -> [URL])?
    var onSelect: ((FileBrowserViewModel.SelectionMode) -> Void)?
    var onAction: ((FileAction) -> Void)?

    /// クリック時のわずかなポインタ移動をドラッグと誤認しないための移動量
    static let dragThreshold: CGFloat = 4

    private var didStartDrag = false
    private var mouseDownLocation: NSPoint?

    static func exceedsDragThreshold(from start: NSPoint, to current: NSPoint) -> Bool {
        hypot(current.x - start.x, current.y - start.y) >= dragThreshold
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        didStartDrag = false
        mouseDownLocation = event.locationInWindow
        endTextEditing()
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag,
              let mouseDownLocation,
              Self.exceedsDragThreshold(
                from: mouseDownLocation,
                to: event.locationInWindow
              ) else {
            return
        }

        didStartDrag = true

        // 未選択の項目は先に単独選択し、選択状態に応じた対象を取得する
        if !isSelected {
            onSelect?(.replace)
        }

        let dragURLs = dragURLs?() ?? []
        guard !dragURLs.isEmpty else {
            return
        }

        beginDraggingSession(
            with: dragURLs.map(makeDraggingItem),
            event: event,
            source: self
        )
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownLocation = nil
        guard !didStartDrag else {
            return
        }

        // 長押し後に離した場合の clickCount は 0 になるため、2回目以外は選択として扱う
        switch event.clickCount {
        case 2:
            onAction?(.doubleClick)
        case 3...:
            // 3回目以降のクリックで同じファイルを重ねて開かない
            break
        default:
            onSelect?(selectionMode(for: event))
        }
    }

    /// このビューはファーストレスポンダにならないため、名前変更中の入力欄は
    /// 他のタイルをクリックしても編集中のまま残る。明示的にフォーカスを外して確定させる
    private func endTextEditing() {
        guard let window, window.firstResponder is NSText else {
            return
        }

        window.makeFirstResponder(nil)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        if !isSelected {
            onSelect?(.replace)
        }

        let menu = NSMenu()
        menu.addItem(makeMenuItem(for: .open))
        menu.addItem(makeMenuItem(for: .preview))
        if canEditImage {
            menu.addItem(makeMenuItem(for: .edit))
        }
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(for: .copy))
        menu.addItem(makeMenuItem(for: .copyPath))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(for: .revealInFinder))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(for: .moveToTrash))
        return menu
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .copy
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool {
        true
    }

    private func makeDraggingItem(for url: URL) -> NSDraggingItem {
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 64, height: 64)
        let frame = NSRect(
            x: bounds.midX - 32,
            y: bounds.midY - 32,
            width: 64,
            height: 64
        )
        item.setDraggingFrame(frame, contents: icon)
        return item
    }

    private func makeMenuItem(for action: FileAction) -> NSMenuItem {
        let item = NSMenuItem(
            title: Self.menuTitle(for: action),
            action: #selector(performMenuAction(_:)),
            keyEquivalent: Self.keyEquivalent(for: action)
        )
        // 既定の修飾キーは ⌘ のため、修飾なしの E は明示的に空にする
        item.keyEquivalentModifierMask = action == .copy ? .command : []
        item.target = self
        item.representedObject = action
        return item
    }

    @objc private func performMenuAction(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? FileAction else {
            return
        }
        onAction?(action)
    }

    private static func keyEquivalent(for action: FileAction) -> String {
        switch action {
        case .copy: "c"
        case .edit: "e"
        default: ""
        }
    }

    private static func menuTitle(for action: FileAction) -> String {
        switch action {
        case .open, .doubleClick:
            localized("Open")
        case .preview:
            localized("Quick Look")
        case .edit:
            localized("Edit Image")
        case .copy:
            localized("Copy")
        case .copyPath:
            localized("Copy File Path")
        case .revealInFinder:
            localized("Reveal in Finder")
        case .moveToTrash:
            localized("Move to Trash")
        }
    }

    private func selectionMode(for event: NSEvent) -> FileBrowserViewModel.SelectionMode {
        if event.modifierFlags.contains(.shift) {
            return .range
        }

        if event.modifierFlags.contains(.command) {
            return .toggle
        }

        return .replace
    }
}

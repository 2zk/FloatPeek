import AppKit
import Carbon
import SwiftUI

struct ShortcutRecorderView: NSViewRepresentable {
    @Binding var shortcut: KeyboardShortcut?
    /// Delete キーで未設定に戻せるか
    private let allowsClearing: Bool

    /// 未設定にできないショートカット用
    init(shortcut: Binding<KeyboardShortcut>) {
        _shortcut = Binding(
            get: { shortcut.wrappedValue },
            set: { newValue in
                if let newValue {
                    shortcut.wrappedValue = newValue
                }
            }
        )
        allowsClearing = false
    }

    /// 未設定にできるショートカット用。Delete キーで消せる
    init(optionalShortcut: Binding<KeyboardShortcut?>) {
        _shortcut = optionalShortcut
        allowsClearing = true
    }

    func makeNSView(context: Context) -> ShortcutRecorderNSView {
        let view = ShortcutRecorderNSView()
        view.onShortcutChange = { shortcut in
            self.shortcut = shortcut
        }
        view.allowsClearing = allowsClearing
        view.displayText = shortcut?.displayName ?? ""
        return view
    }

    func updateNSView(_ nsView: ShortcutRecorderNSView, context: Context) {
        nsView.onShortcutChange = { shortcut in
            self.shortcut = shortcut
        }
        nsView.allowsClearing = allowsClearing
        nsView.displayText = shortcut?.displayName ?? ""
    }
}

final class ShortcutRecorderNSView: NSView {
    var onShortcutChange: ((KeyboardShortcut?) -> Void)?
    var allowsClearing = false
    var displayText = "" {
        didSet {
            needsDisplay = true
        }
    }

    override var acceptsFirstResponder: Bool {
        true
    }

    // 枠の色で選択中の欄が分かるよう、フォーカスが移ったら描き直す
    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
    }

    override func keyDown(with event: NSEvent) {
        if passesThroughDialogKey(event) {
            super.keyDown(with: event)
            return
        }
        captureShortcut(from: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // 入力欄が複数あるため、選択中の欄だけがショートカットを受け取る
        guard window?.firstResponder === self else {
            return super.performKeyEquivalent(with: event)
        }
        if passesThroughDialogKey(event) {
            return super.performKeyEquivalent(with: event)
        }
        captureShortcut(from: event)
        return true
    }

    /// 修飾キーなしの Esc と Return は記録できないので、選択を外して画面のキャンセル・保存へ渡す
    private func passesThroughDialogKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard modifiers.isEmpty,
              [kVK_Escape, kVK_Return, kVK_ANSI_KeypadEnter].contains(Int(event.keyCode)) else {
            return false
        }
        window?.makeFirstResponder(nil)
        return true
    }

    private func captureShortcut(from event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if allowsClearing,
           modifiers.isEmpty,
           [kVK_Delete, kVK_ForwardDelete].contains(Int(event.keyCode)) {
            onShortcutChange?(nil)
            return
        }

        guard let shortcut = KeyboardShortcut(event: event),
              shortcut.isValid else {
            NSSound.beep()
            return
        }

        onShortcutChange?(shortcut)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let borderColor = window?.firstResponder === self ? NSColor.controlAccentColor : NSColor.separatorColor
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 8, yRadius: 8)
        NSColor.controlBackgroundColor.setFill()
        path.fill()
        borderColor.setStroke()
        path.lineWidth = 2
        path.stroke()

        let isPlaceholder = displayText.isEmpty
        let text = isPlaceholder ? localized("Click and type shortcut") : displayText
        let attributedText = fittingText(text, isPlaceholder: isPlaceholder)
        let textSize = attributedText.size()
        let textRect = NSRect(
            x: bounds.midX - textSize.width / 2,
            y: bounds.midY - textSize.height / 2,
            width: textSize.width,
            height: textSize.height
        )
        attributedText.draw(in: textRect)
    }

    /// 欄の幅に収まる大きさにする。案内文は狭い欄からはみ出しやすいため、小さめから始めて縮める
    private func fittingText(_ text: String, isPlaceholder: Bool) -> NSAttributedString {
        let availableWidth = bounds.width - 16
        let color = isPlaceholder ? NSColor.secondaryLabelColor : NSColor.labelColor
        var size: CGFloat = isPlaceholder ? 13 : 18
        while true {
            let font = isPlaceholder
                ? NSFont.systemFont(ofSize: size)
                : NSFont.monospacedSystemFont(ofSize: size, weight: .medium)
            let attributedText = NSAttributedString(
                string: text,
                attributes: [.font: font, .foregroundColor: color]
            )
            if size <= 9 || attributedText.size().width <= availableWidth {
                return attributedText
            }
            size -= 1
        }
    }
}

import AppKit
import Carbon
import SwiftUI

/// ショートカットの記録欄。クリックか Space で記録を始め、1回押すか Esc で終わる
struct ShortcutRecorderView: NSViewRepresentable {
    @Binding var shortcut: KeyboardShortcut?
    /// Delete キーで未設定に戻せるか
    private let allowsClearing: Bool
    /// VoiceOver で読み上げる欄の名前
    private let label: String
    /// 記録の開始・終了。記録中はアプリのグローバルショートカットを止める
    private let onRecordingChange: (Bool) -> Void

    /// 未設定にできないショートカット用
    init(
        shortcut: Binding<KeyboardShortcut>,
        label: String,
        onRecordingChange: @escaping (Bool) -> Void = { _ in }
    ) {
        _shortcut = Binding(
            get: { shortcut.wrappedValue },
            set: { newValue in
                if let newValue {
                    shortcut.wrappedValue = newValue
                }
            }
        )
        allowsClearing = false
        self.label = label
        self.onRecordingChange = onRecordingChange
    }

    /// 未設定にできるショートカット用。Delete キーで消せる
    init(
        optionalShortcut: Binding<KeyboardShortcut?>,
        label: String,
        onRecordingChange: @escaping (Bool) -> Void = { _ in }
    ) {
        _shortcut = optionalShortcut
        allowsClearing = true
        self.label = label
        self.onRecordingChange = onRecordingChange
    }

    func makeNSView(context: Context) -> ShortcutRecorderNSView {
        let view = ShortcutRecorderNSView()
        configure(view)
        return view
    }

    func updateNSView(_ nsView: ShortcutRecorderNSView, context: Context) {
        configure(nsView)
    }

    static func dismantleNSView(_ nsView: ShortcutRecorderNSView, coordinator: ()) {
        nsView.endRecording()
    }

    private func configure(_ view: ShortcutRecorderNSView) {
        view.onShortcutChange = { shortcut in
            self.shortcut = shortcut
        }
        view.onRecordingChange = onRecordingChange
        view.allowsClearing = allowsClearing
        view.accessibilityTitle = label
        view.displayText = shortcut?.displayName ?? ""
    }
}

final class ShortcutRecorderNSView: NSView {
    var onShortcutChange: ((KeyboardShortcut?) -> Void)?
    var onRecordingChange: ((Bool) -> Void)?
    var allowsClearing = false
    var accessibilityTitle = ""
    var displayText = "" {
        didSet {
            guard displayText != oldValue else {
                return
            }
            needsDisplay = true
            NSAccessibility.post(element: self, notification: .valueChanged)
        }
    }

    private(set) var isRecording = false
    private var eventMonitor: Any?
    private var resignKeyObserver: NSObjectProtocol?

    override var acceptsFirstResponder: Bool {
        true
    }

    /// ボタンと同じく、フルキーボードアクセスが ON のときだけ Tab で止まる。
    /// 設定画面を開いた直後に記録欄が選ばれた状態にならないようにするため
    override var canBecomeKeyView: Bool {
        NSApp.isFullKeyboardAccessEnabled
    }

    override var focusRingMaskBounds: NSRect {
        bounds
    }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 8, yRadius: 8).fill()
    }

    override func resignFirstResponder() -> Bool {
        endRecording()
        return super.resignFirstResponder()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            endRecording()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if isRecording {
            endRecording()
        } else {
            beginRecording()
        }
    }

    /// 記録中はイベントモニターが先に受け取るので、ここに来るのは待機中だけ
    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers.isEmpty {
            let keyCode = Int(event.keyCode)
            if keyCode == kVK_Space {
                beginRecording()
                return
            }
            if allowsClearing, [kVK_Delete, kVK_ForwardDelete].contains(keyCode) {
                onShortcutChange?(nil)
                return
            }
        }
        // Tab・Esc・Return はウィンドウへ渡し、フォーカス移動・キャンセル・保存に使う
        super.keyDown(with: event)
    }

    func beginRecording() {
        guard !isRecording, window != nil else {
            return
        }

        isRecording = true
        // 記録中は、メニューや Save・Cancel のキーより先にすべてのキーを受け取る
        eventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            // NSEvent は Sendable ではないため、メインアクターの外へは「消費したか」だけを返す
            let consumed = MainActor.assumeIsolated { [weak self] in
                guard let self else {
                    return false
                }
                return self.handleWhileRecording(event) == nil
            }
            return consumed ? nil : event
        }
        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.endRecording()
            }
        }
        onRecordingChange?(true)
        needsDisplay = true
        NSAccessibility.post(element: self, notification: .valueChanged)
    }

    /// 何度呼んでもよい
    func endRecording() {
        guard isRecording else {
            return
        }

        isRecording = false
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
        }
        eventMonitor = nil
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
        }
        resignKeyObserver = nil
        onRecordingChange?(false)
        needsDisplay = true
        NSAccessibility.post(element: self, notification: .valueChanged)
    }

    private func handleWhileRecording(_ event: NSEvent) -> NSEvent? {
        guard event.window === window else {
            endRecording()
            return event
        }

        guard event.type == .keyDown else {
            // 欄の外をクリックしたら記録をやめる。欄の中のクリックは mouseDown が切り替える
            if !bounds.contains(convert(event.locationInWindow, from: nil)) {
                endRecording()
            }
            return event
        }

        if event.isARepeat {
            return nil
        }

        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let keyCode = Int(event.keyCode)
        if modifiers.isEmpty {
            if keyCode == kVK_Escape {
                endRecording()
                return nil
            }
            if allowsClearing, [kVK_Delete, kVK_ForwardDelete].contains(keyCode) {
                onShortcutChange?(nil)
                endRecording()
                return nil
            }
        }

        // Tab・⇧Tab は記録をやめてフォーカスを移す
        if keyCode == kVK_Tab, modifiers.subtracting(.shift).isEmpty {
            endRecording()
            return event
        }

        guard let shortcut = KeyboardShortcut(event: event),
              shortcut.isValid else {
            // 使えないキーは飲み込み、記録を続ける
            NSSound.beep()
            return nil
        }

        onShortcutChange?(shortcut)
        endRecording()
        return nil
    }

    // MARK: - アクセシビリティ

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .button
    }

    override func accessibilityLabel() -> String? {
        accessibilityTitle
    }

    override func accessibilityValue() -> Any? {
        if isRecording {
            return localized("Type shortcut…")
        }
        return displayText.isEmpty ? localized("Not set") : displayText
    }

    override func accessibilityHelp() -> String? {
        localized("Press Space to record a new shortcut. Press Esc to cancel.")
    }

    override func accessibilityPerformPress() -> Bool {
        window?.makeFirstResponder(self)
        beginRecording()
        return true
    }

    // MARK: - 描画

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 8, yRadius: 8)
        NSColor.controlBackgroundColor.setFill()
        path.fill()
        if isRecording {
            NSColor.controlAccentColor.withAlphaComponent(0.12).setFill()
            path.fill()
        }
        (isRecording ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        path.lineWidth = isRecording ? 2 : 1
        path.stroke()

        let isPlaceholder = isRecording || displayText.isEmpty
        let text: String
        if isRecording {
            text = localized("Type shortcut…")
        } else if displayText.isEmpty {
            text = localized("Click and type shortcut")
        } else {
            text = displayText
        }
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

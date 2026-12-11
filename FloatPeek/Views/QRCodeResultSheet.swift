import AppKit
import SwiftUI

/// エディタでの QR コード読み取りの状態
enum QRScanState: Equatable {
    case scanning
    case found(String)
    case notFound
    case failed
}

/// 読み取った QR コードの文字列を表示するダイアログ。コピーは ⌘C かボタンを押したときだけ行う
struct QRCodeResultSheet: View {
    let state: QRScanState
    let onClose: () -> Void

    @State private var showsCopied = false
    @State private var copiedResetTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(localized("QR Code"))
                .font(.headline)

            content

            HStack(spacing: 10) {
                if showsCopied {
                    Label(localized("Copied"), systemImage: "checkmark")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .transition(.opacity)
                }

                Spacer(minLength: 8)

                if case .found(let text) = state {
                    // ⌘C はテキスト欄が受けるので、ボタンにはキーを割り当てない（二重にコピーしない）
                    Button("\(localized("Copy"))  ⌘C") {
                        if QRCodeReader.copy(text) {
                            markCopied()
                        }
                    }
                    .fixedSize()
                }

                Button(localized("Close"), action: onClose)
                    .keyboardShortcut(.cancelAction)
                    .fixedSize()
            }
            .animation(.easeOut(duration: 0.2), value: showsCopied)
        }
        .padding(20)
        .frame(width: 420)
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .scanning:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(localized("Reading QR code…"))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        case .found(let text):
            QRCodeTextView(text: text, onCopied: markCopied, onClose: onClose)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.secondary.opacity(0.3), lineWidth: 1)
                )
        case .notFound:
            Text(localized("No QR code found."))
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        case .failed:
            Text(localized("Could not read the QR code."))
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
    }

    private func markCopied() {
        copiedResetTask?.cancel()
        showsCopied = true
        AccessibilityNotification.Announcement(localized("Copied")).post()
        copiedResetTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else {
                return
            }
            showsCopied = false
        }
    }
}

/// 読み取り専用で選択できるテキスト欄。⌘C は選択がなければ全文、あれば選択部分をコピーする
struct QRCodeTextView: NSViewRepresentable {
    let text: String
    let onCopied: () -> Void
    let onClose: () -> Void

    static let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    static let inset = NSSize(width: 6, height: 6)
    static let minHeight: CGFloat = 44
    static let maxHeight: CGFloat = 240

    func makeNSView(context: Context) -> NSScrollView {
        let textView = QRCodeNSTextView(frame: .zero)
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.font = Self.font
        textView.textColor = .labelColor
        textView.textContainerInset = Self.inset
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.setAccessibilityLabel(localized("QR Code"))

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.documentView = textView

        update(textView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? QRCodeNSTextView else {
            return
        }
        update(textView)
    }

    /// 文字列の高さに合わせ、最小〜最大の範囲に収める。はみ出す分はスクロールで見せる
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else {
            return nil
        }
        let padding = (nsView.documentView as? NSTextView)?.textContainer?.lineFragmentPadding ?? 5
        let textWidth = max(width - Self.inset.width * 2 - padding * 2, 1)
        let bounds = (text as NSString).boundingRect(
            with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: Self.font]
        )
        let height = ceil(bounds.height) + Self.inset.height * 2
        return CGSize(width: width, height: min(max(height, Self.minHeight), Self.maxHeight))
    }

    private func update(_ textView: QRCodeNSTextView) {
        if textView.string != text {
            textView.string = text
        }
        textView.onCopied = onCopied
        textView.onClose = onClose
    }
}

/// ⌘C と Esc をダイアログ向けに受ける NSTextView
final class QRCodeNSTextView: NSTextView {
    /// テストではペーストボードを差し替える
    var pasteboard: NSPasteboard = .general
    var onCopied: (() -> Void)?
    var onClose: (() -> Void)?

    private var hasTakenInitialFocus = false

    /// 選択していなければ全文、選択していればその部分を、プレーンテキストでコピーする
    override func copy(_ sender: Any?) {
        let selectedText = selectedRanges
            .map(\.rangeValue)
            .filter { $0.length > 0 }
            .map { (string as NSString).substring(with: $0) }
            .joined(separator: "\n")
        let text = selectedText.isEmpty ? string : selectedText
        if QRCodeReader.copy(text, to: pasteboard) {
            onCopied?()
        }
    }

    /// Tab でフォーカスが外れると ⌘C が効かなくなるので、Tab と Shift+Tab は無視する。
    /// キーボードでは ⌘C でコピー、Esc で閉じられるので、ボタンへ移れなくても困らない
    override func insertTab(_ sender: Any?) {}

    override func insertBacktab(_ sender: Any?) {}

    /// テキスト欄が Esc を受けたときも、ダイアログを閉じる
    override func cancelOperation(_ sender: Any?) {
        onClose?()
    }

    /// 選択がなくても全文をコピーできるので、編集メニューの「コピー」を有効にしておく
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(copy(_:)) {
            return !string.isEmpty
        }
        return super.validateUserInterfaceItem(item)
    }

    /// 開いた直後から ⌘C が効くよう、最初にキー入力を受ける部品になる
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !hasTakenInitialFocus else {
            return
        }
        hasTakenInitialFocus = true
        Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            self.window?.makeFirstResponder(self)
        }
    }
}

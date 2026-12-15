import AppKit
import SwiftUI

/// FloatPeek をアクティブにせずにキー入力を受け取るパネル。前面のアプリと入力欄のフォーカスはそのまま残る
final class ClipboardHistoryPanel: NSPanel {
    /// true を返したキーはパネルの中で処理済みとして、ほかへ渡さない
    var keyHandler: ((NSEvent) -> Bool)?
    /// パネルで使わない ⌘ 付きのキーを押したとき
    var onUnhandledKeyEquivalent: (() -> Void)?

    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        false
    }

    /// ⌘ 付きのキーは sendEvent より前に FloatPeek のメニューへ回る。
    /// 表示中に ⌘Q や ⌘, を押しても FloatPeek を終了したり設定を開いたりしないよう、ここで止める
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown,
              event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command) else {
            return super.performKeyEquivalent(with: event)
        }
        if keyHandler?(event) != true {
            onUnhandledKeyEquivalent?()
        }
        return true
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, keyHandler?(event) == true {
            return
        }
        super.sendEvent(event)
    }
}

/// 履歴ポップアップの表示・位置・貼り付けを受け持つ
@MainActor
final class ClipboardHistoryPanelController: NSObject, NSWindowDelegate {
    static let shared = ClipboardHistoryPanelController()

    private var panel: ClipboardHistoryPanel?
    private lazy var viewModel: ClipboardHistoryViewModel = {
        let viewModel = ClipboardHistoryViewModel()
        viewModel.onChoose = { [weak self] item in
            self?.paste(item)
        }
        viewModel.onClose = { [weak self] in
            self?.close()
        }
        return viewModel
    }()

    var isVisible: Bool {
        panel?.isVisible == true
    }

    /// ショートカットから呼ぶ。表示中なら閉じる
    func toggle() {
        if isVisible {
            close()
        } else {
            show()
        }
    }

    func show() {
        let anchor = CaretLocator.anchorRect()
        let panel = panel ?? makePanel()
        self.panel = panel
        // 0.5 秒ごとの確認を待たずに、直前のコピーを一覧へ入れておく
        if ClipboardMonitor.shared.isRunning {
            ClipboardMonitor.shared.checkForChanges()
        }
        viewModel.options = AppPreferences.shared.clipboardHistoryOptions
        viewModel.prepareForDisplay()

        let screen = CaretLocator.screen(containing: anchor)
        let visibleFrame = screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        let origin = CaretLocator.panelOrigin(
            anchor: anchor,
            panelSize: ClipboardHistoryView.size,
            visibleFrame: visibleFrame
        )
        panel.setFrame(CGRect(origin: origin, size: ClipboardHistoryView.size), display: true)
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    func close() {
        panel?.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        // ほかのアプリやウィンドウをクリックしたら閉じる
        close()
    }

    private func paste(_ item: ClipboardHistoryItem) {
        close()
        // パネルは閉じているので、戻せなかったことは音で知らせる
        if ClipboardPaster.shared.paste(item) == .failed {
            NSSound.beep()
        }
    }

    private func makePanel() -> ClipboardHistoryPanel {
        let panel = ClipboardHistoryPanel(
            contentRect: CGRect(origin: .zero, size: ClipboardHistoryView.size),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        for buttonType in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(buttonType)?.isHidden = true
        }
        panel.isMovable = false
        // FloatPeek のメインウィンドウ（floating）より手前に出す
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        // FloatPeek はアクティブにならないので、非アクティブ時に隠す動作は切る
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // FloatPeek はアクティブにならないので、ツールチップを出すにはこれが要る
        panel.allowsToolTipsWhenApplicationIsInactive = true
        panel.delegate = self
        panel.onUnhandledKeyEquivalent = { [weak self] in
            MainActor.assumeIsolated {
                self?.close()
            }
        }
        panel.keyHandler = { [weak self] event in
            guard let self, let key = ClipboardHistoryKey.key(for: event) else {
                return false
            }
            return MainActor.assumeIsolated {
                self.viewModel.handle(key)
            }
        }

        let rootView = ClipboardHistoryView(viewModel: viewModel, store: viewModel.store)
            .environmentObject(LocalizationManager.shared)
            .environment(\.locale, LocalizationManager.shared.locale)
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.sizingOptions = []
        panel.contentView = hostingView
        return panel
    }
}

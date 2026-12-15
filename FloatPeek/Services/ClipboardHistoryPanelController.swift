import AppKit
import Combine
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

/// 履歴ポップアップの表示・位置・大きさ・全文表示・貼り付けを受け持つ
@MainActor
final class ClipboardHistoryPanelController: NSObject, NSWindowDelegate {
    static let shared = ClipboardHistoryPanelController()

    /// 行を選んでから全文を出すまでの待ち時間（システムのツールチップより少し早くする）
    static let detailDelay: TimeInterval = 0.6
    /// パネルと全文の間
    static let detailGap: CGFloat = 4

    private var panel: ClipboardHistoryPanel?
    private var detailPanel: NSPanel?
    private var detailHostingController: NSHostingController<ClipboardHistoryDetailView>?
    /// 出している全文と、出す予定の全文
    private var shownDetail: ClipboardHistoryDetail?
    private var pendingDetail: ClipboardHistoryDetail?
    private var detailTimer: Timer?
    /// 文字カーソルの上に開いたときは、高さが変わったら上へ伸ばし、カーソルを覆わないようにする
    private var growsUpward = false
    private var cancellables: Set<AnyCancellable> = []
    private lazy var viewModel: ClipboardHistoryViewModel = {
        let viewModel = ClipboardHistoryViewModel()
        viewModel.onChoose = { [weak self] item in
            self?.paste(item)
        }
        viewModel.onChooseSnippet = { [weak self] snippet in
            self?.paste(snippet)
        }
        viewModel.onEditSnippets = { [weak self] in
            self?.close()
            SnippetEditorWindowController.shared.show()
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

    /// スニペットのショートカットから呼ぶ。スニペットのタブを出していれば閉じ、ほかのタブならスニペットへ切り替える
    func toggleSnippets() {
        if isVisible {
            if viewModel.kind == .snippet {
                close()
            } else {
                viewModel.prepareForDisplay(kind: .snippet)
            }
        } else {
            show(kind: .snippet)
        }
    }

    /// kind を渡すとそのタブで開く（次に開くときのタブとしては覚えない）
    func show(kind: ClipboardHistoryKind? = nil) {
        let anchor = CaretLocator.anchorRect()
        let panel = panel ?? makePanel()
        self.panel = panel
        // 0.5 秒ごとの確認を待たずに、直前のコピーを一覧へ入れておく
        if ClipboardMonitor.shared.isRunning {
            ClipboardMonitor.shared.checkForChanges()
        }
        viewModel.options = AppPreferences.shared.clipboardHistoryOptions
        viewModel.prepareForDisplay(kind: kind)

        let screen = CaretLocator.screen(containing: anchor)
        let visibleFrame = screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        let size = CGSize(width: ClipboardHistoryLayout.width, height: viewModel.panelHeight)
        let origin = CaretLocator.panelOrigin(
            anchor: anchor,
            panelSize: size,
            visibleFrame: visibleFrame
        )
        growsUpward = origin.y >= anchor.maxY
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    func close() {
        hideDetail()
        panel?.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        // ほかのアプリやウィンドウをクリックしたら閉じる
        close()
    }

    // MARK: - 大きさと全文表示

    /// 中身が変わったら、パネルの高さと全文表示を合わせる
    private func contentDidChange() {
        guard let panel, panel.isVisible else {
            return
        }
        let visibleFrame = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? panel.frame
        let frame = Self.resizedFrame(
            panel.frame,
            toHeight: viewModel.panelHeight,
            growsUpward: growsUpward,
            visibleFrame: visibleFrame
        )
        if frame != panel.frame {
            panel.setFrame(frame, display: true)
        }
        updateDetail()
    }

    /// 高さだけを変える。下へ伸ばすときは上端を、上へ伸ばすときは下端を保ち、画面からはみ出さないようにする
    nonisolated static func resizedFrame(
        _ frame: CGRect,
        toHeight height: CGFloat,
        growsUpward: Bool,
        visibleFrame: CGRect
    ) -> CGRect {
        var result = frame
        result.size.height = height
        result.origin.y = growsUpward ? frame.minY : frame.maxY - height
        if result.minY < visibleFrame.minY {
            result.origin.y = visibleFrame.minY
        }
        if result.maxY > visibleFrame.maxY {
            result.origin.y = max(visibleFrame.maxY - height, visibleFrame.minY)
        }
        return result
    }

    /// 選んだ行が変わったら全文を隠し、同じ行を選び続けていれば少し待ってから出す
    private func updateDetail() {
        guard isVisible, let detail = viewModel.selectedDetail else {
            hideDetail()
            return
        }
        if detail == shownDetail {
            positionDetail()
            return
        }
        if detail == pendingDetail {
            return
        }
        hideDetail()
        pendingDetail = detail
        let timer = Timer(timeInterval: Self.detailDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.showPendingDetail()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        detailTimer = timer
    }

    private func showPendingDetail() {
        detailTimer = nil
        guard let detail = pendingDetail,
              detail == viewModel.selectedDetail,
              let panel,
              panel.isVisible else {
            pendingDetail = nil
            return
        }
        pendingDetail = nil

        let detailPanel = detailPanel ?? makeDetailPanel()
        self.detailPanel = detailPanel
        let rootView = ClipboardHistoryDetailView(detail: detail, locale: LocalizationManager.shared.locale)
        let hostingController = detailHostingController ?? NSHostingController(rootView: rootView)
        hostingController.rootView = rootView
        if detailHostingController == nil {
            hostingController.sizingOptions = []
            detailPanel.contentViewController = hostingController
            detailHostingController = hostingController
        }
        shownDetail = detail
        positionDetail()
        if detailPanel.parent == nil {
            panel.addChildWindow(detailPanel, ordered: .above)
        }
        detailPanel.orderFront(nil)
    }

    /// 選んだ行の横に、画面に収まるよう置く
    private func positionDetail() {
        guard let panel,
              let detailPanel,
              let hostingController = detailHostingController,
              shownDetail != nil else {
            return
        }
        let visibleFrame = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? panel.frame
        let fitting = hostingController.sizeThatFits(in: CGSize(
            width: ClipboardHistoryDetailView.maximumWidth,
            height: CGFloat.greatestFiniteMagnitude
        ))
        let size = CGSize(
            width: min(ceil(fitting.width), ClipboardHistoryDetailView.maximumWidth),
            height: min(ceil(fitting.height), visibleFrame.height)
        )
        let rowFrame = viewModel.selectedRowFrame
            ?? CGRect(x: 0, y: ClipboardHistoryLayout.tabBarHeight, width: panel.frame.width, height: 0)
        let origin = Self.detailOrigin(
            rowFrame: rowFrame,
            panelFrame: panel.frame,
            detailSize: size,
            visibleFrame: visibleFrame
        )
        detailPanel.setFrame(CGRect(origin: origin, size: size), display: true)
    }

    /// 全文の位置。行の上端に揃えてパネルの右に出し、右に収まらなければ左に出す。
    /// rowFrame はパネルの左上を原点にした行の位置
    nonisolated static func detailOrigin(
        rowFrame: CGRect,
        panelFrame: CGRect,
        detailSize: CGSize,
        visibleFrame: CGRect
    ) -> CGPoint {
        var x = panelFrame.maxX + detailGap
        if x + detailSize.width > visibleFrame.maxX {
            x = panelFrame.minX - detailGap - detailSize.width
        }
        x = min(max(x, visibleFrame.minX), max(visibleFrame.maxX - detailSize.width, visibleFrame.minX))

        // スクロールで行が半分隠れていても、パネルの中に収まる位置にする
        let rowTop = min(max(panelFrame.maxY - rowFrame.minY, panelFrame.minY), panelFrame.maxY)
        var y = rowTop - detailSize.height
        y = min(max(y, visibleFrame.minY), max(visibleFrame.maxY - detailSize.height, visibleFrame.minY))
        return CGPoint(x: x, y: y)
    }

    private func hideDetail() {
        detailTimer?.invalidate()
        detailTimer = nil
        pendingDetail = nil
        shownDetail = nil
        if let detailPanel {
            detailPanel.parent?.removeChildWindow(detailPanel)
            detailPanel.orderOut(nil)
        }
    }

    // MARK: - 貼り付け

    private func paste(_ item: ClipboardHistoryItem) {
        close()
        // パネルは閉じているので、戻せなかったことは音で知らせる
        if ClipboardPaster.shared.paste(item) == .failed {
            NSSound.beep()
        }
    }

    private func paste(_ snippet: Snippet) {
        close()
        if ClipboardPaster.shared.paste(snippet) == .failed {
            NSSound.beep()
        }
    }

    // MARK: - パネル

    private func makePanel() -> ClipboardHistoryPanel {
        let panel = ClipboardHistoryPanel(
            contentRect: CGRect(
                origin: .zero,
                size: CGSize(width: ClipboardHistoryLayout.width, height: ClipboardHistoryLayout.maximumHeight)
            ),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        for buttonType in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(buttonType)?.isHidden = true
        }
        // タブの帯（WindowDragArea）をつかんだときだけ動かす。一覧の行はクリックで選ぶので、背景では動かさない
        panel.isMovable = true
        panel.isMovableByWindowBackground = false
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

        let rootView = ClipboardHistoryView(
            viewModel: viewModel,
            store: viewModel.store,
            snippetStore: viewModel.snippetStore
        )
        .environmentObject(LocalizationManager.shared)
        .environment(\.locale, LocalizationManager.shared.locale)
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.sizingOptions = []
        panel.contentView = hostingView

        // 選択・タブ・フォルダ・履歴が変わったら、高さと全文表示を合わせる
        viewModel.objectWillChange
            .merge(with: viewModel.store.objectWillChange, viewModel.snippetStore.objectWillChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] in
                MainActor.assumeIsolated {
                    self?.contentDidChange()
                }
            }
            .store(in: &cancellables)
        return panel
    }

    /// 全文表示の窓。クリックを受けず、キー入力も奪わない
    private func makeDetailPanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        return panel
    }
}

/// 選んだ行の全文。経過時間は一覧には出さず、ここにだけ出す
struct ClipboardHistoryDetailView: View {
    static let maximumWidth: CGFloat = 360

    let detail: ClipboardHistoryDetail
    let locale: Locale

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(detail.text)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
            if let date = detail.date {
                Text(date, format: .relative(presentation: .named))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .frame(maxWidth: Self.maximumWidth, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
        .environment(\.locale, locale)
    }
}

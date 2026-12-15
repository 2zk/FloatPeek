import AppKit
import Combine
import SwiftUI

/// 設定画面のウィンドウ。一覧ウィンドウとは別に動かせ、タブの内容に合わせて高さを変える。
/// ウィンドウは使い回し、開くたびに今の設定から下書きを作り直す
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()

    /// 幅は全タブ共通
    static let contentWidth: CGFloat = 640
    /// 内容の高さを測るまでに使う高さ
    private static let initialContentHeight: CGFloat = 560
    /// タブを切り替えたときに高さを変える時間
    private static let resizeAnimationDuration: TimeInterval = 0.2

    private let coordinator: AppCoordinator
    /// 次に開いたときも同じ位置に出すため、位置を保存する名前。nil なら保存しない
    private let frameAutosaveName: String?
    private(set) var window: NSWindow?
    private var cancellables: Set<AnyCancellable> = []
    /// 開いてから最初の高さを反映したか。最初は動きをつけずに合わせる
    private var hasAppliedInitialHeight = false
    /// まだウィンドウに反映していない内容の高さ
    private var pendingContentHeight: CGFloat?
    /// 閉じる処理の途中で、閉じる依頼がもう一度届いても無視する
    private var isClosing = false

    init(
        coordinator: AppCoordinator = .shared,
        frameAutosaveName: String? = "SettingsWindow"
    ) {
        self.coordinator = coordinator
        self.frameAutosaveName = frameAutosaveName
        super.init()

        // 更新後の再起動などで設定を閉じる依頼が来たら、ウィンドウも閉じる
        coordinator.$isShowingSettings
            .removeDuplicates()
            .sink { [weak self] isShowing in
                MainActor.assumeIsolated {
                    if !isShowing {
                        self?.closeWindow()
                    }
                }
            }
            .store(in: &cancellables)
    }

    /// 内容が収まる高さのウィンドウ枠。上端を保ったまま伸び縮みさせ、
    /// 画面の下にはみ出すときは上へずらし、画面より高くなるときは画面の高さに抑える。
    /// ディスプレイを外した後などで横にはみ出しているときも、画面内へ戻す
    static func frame(
        fittingContentHeight contentHeight: CGFloat,
        currentFrame: CGRect,
        chromeHeight: CGFloat,
        visibleFrame: CGRect?
    ) -> CGRect {
        var height = (contentHeight + chromeHeight).rounded(.up)
        var top = currentFrame.maxY
        var x = currentFrame.minX

        if let visibleFrame {
            height = min(height, visibleFrame.height)
            top = min(top, visibleFrame.maxY)
            top = max(top, visibleFrame.minY + height)
            x = min(x, visibleFrame.maxX - currentFrame.width)
            x = max(x, visibleFrame.minX)
        }

        return CGRect(
            x: x,
            y: top - height,
            width: currentFrame.width,
            height: height
        )
    }

    /// 設定画面を開く。開いていれば、編集中の内容を残したまま前に出す
    func show(
        preferences: AppPreferences,
        localization: LocalizationManager,
        tabManager: FolderTabManager,
        updateManager: UpdateManager
    ) {
        if let window, window.contentView != nil, window.isVisible || window.isMiniaturized {
            bringToFront(window)
            return
        }

        let window = window ?? makeWindow()
        self.window = window
        hasAppliedInitialHeight = false
        pendingContentHeight = nil

        let rootView = SettingsView(
            viewModel: SettingsViewModel(
                preferences: preferences,
                localization: localization,
                tabManager: tabManager,
                updateSettings: updateManager,
                onToggleWindow: WindowManager.shared.toggleWindow,
                onCaptureScreenshot: { ScreenshotCoordinator.shared.beginCapture() },
                onShowClipboardHistory: { ClipboardHistoryPanelController.shared.toggle() },
                onClearClipboardHistory: { ClipboardHistoryStore.shared.removeAll() },
                onShowSnippets: { ClipboardHistoryPanelController.shared.toggleSnippets() },
                onEditSnippets: { SnippetEditorWindowController.shared.show() }
            ),
            updateManager: updateManager,
            onPaneChange: { [weak self] pane in
                self?.window?.title = localization.localized(pane.titleKey)
            },
            onPreferredHeightChange: { [weak self] height in
                self?.scheduleContentHeight(height)
            },
            onCommitPendingEdits: { [weak window] in
                window?.makeFirstResponder(nil)
            },
            onClose: { [weak self] in
                self?.closeWindow()
            }
        )
        .environmentObject(localization)
        .environment(\.locale, localization.locale)

        let hostingView = NSHostingView(rootView: rootView)
        // 高さはタブの内容に合わせてこちらで変えるので、SwiftUI に勝手に変えさせない
        hostingView.sizingOptions = []
        window.contentView = hostingView
        // 前回のタブの高さで一瞬表示されないよう、測れていれば表示前に高さを合わせる
        hostingView.layoutSubtreeIfNeeded()
        applyPendingContentHeight()
        coordinator.requestSettings()
        bringToFront(window)
    }

    func windowWillClose(_ notification: Notification) {
        isClosing = true
        defer { isClosing = false }

        // 画面を破棄して、記録中に止めたショートカットを戻す。保存していない変更は捨てる
        window?.contentView = nil
        pendingContentHeight = nil
        coordinator.dismissSettings()
    }

    private func closeWindow() {
        guard !isClosing,
              let window,
              window.contentView != nil else {
            return
        }

        window.close()
    }

    /// SwiftUI の更新の途中でウィンドウの大きさを変えないよう、次の処理の順番で反映する。
    /// 続けて届いたときは最後の高さだけを使う
    private func scheduleContentHeight(_ contentHeight: CGFloat) {
        let isAlreadyScheduled = pendingContentHeight != nil
        pendingContentHeight = contentHeight
        guard !isAlreadyScheduled else {
            return
        }

        DispatchQueue.main.async { [weak self] in
            self?.applyPendingContentHeight()
        }
    }

    private func applyPendingContentHeight() {
        guard let contentHeight = pendingContentHeight,
              let window,
              window.contentView != nil else {
            return
        }
        pendingContentHeight = nil

        let currentFrame = window.frame
        let chromeHeight = currentFrame.height - window.contentRect(forFrameRect: currentFrame).height
        let newFrame = Self.frame(
            fittingContentHeight: contentHeight,
            currentFrame: currentFrame,
            chromeHeight: chromeHeight,
            visibleFrame: visibleFrame(for: window)
        )
        let shouldAnimate = hasAppliedInitialHeight && window.isVisible
        hasAppliedInitialHeight = true

        guard newFrame != currentFrame else {
            return
        }

        guard shouldAnimate else {
            window.setFrame(newFrame, display: true)
            return
        }

        // 終わるまで処理を止める setFrame(_:display:animate:) ではなく、止めない書き方で動かす
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.resizeAnimationDuration
            context.allowsImplicitAnimation = true
            window.animator().setFrame(newFrame, display: true)
        }
    }

    /// ウィンドウが載っている画面。ディスプレイを外した後などで画面外にあるときは、主画面に収める
    private func visibleFrame(for window: NSWindow) -> CGRect? {
        let screen = window.screen
            ?? NSScreen.screens.first { $0.visibleFrame.intersects(window.frame) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        return screen?.visibleFrame
    }

    private func bringToFront(_ window: NSWindow) {
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(
                origin: .zero,
                size: CGSize(width: Self.contentWidth, height: Self.initialContentHeight)
            ),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        // 更新の確認や「FloatPeek について」の画面を覆わないよう、通常のレベルにする。
        // 常に前面の一覧ウィンドウと重なると一覧が上になるが、一覧は幅が狭く画面の端に置かれる想定
        window.level = .normal
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.collectionBehavior.insert(.fullScreenAuxiliary)
        window.delegate = self

        if let frameAutosaveName {
            if !window.setFrameUsingName(frameAutosaveName) {
                window.center()
            }
            window.setFrameAutosaveName(frameAutosaveName)
        } else {
            window.center()
        }
        return window
    }
}

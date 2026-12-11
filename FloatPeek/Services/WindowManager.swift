import AppKit

@MainActor
final class WindowManager: NSObject, NSWindowDelegate {
    static let shared = WindowManager()
    static let defaultWindowSize = CGSize(width: 160, height: 600)

    private let userDefaults: PreferencesStoring
    private let coordinator: AppCoordinator
    private let quickLookManager: QuickLookManager
    private weak var managedWindow: NSWindow?
    private var autoHideController: AutoHideController?
    private var applicationObservers: [NSObjectProtocol] = []

    init(
        userDefaults: PreferencesStoring = AppEnvironment.preferences,
        coordinator: AppCoordinator = .shared,
        quickLookManager: QuickLookManager = .shared,
        preferences: AppPreferences = .shared,
        notificationCenter: NotificationCenter = .default
    ) {
        self.userDefaults = userDefaults
        self.coordinator = coordinator
        self.quickLookManager = quickLookManager
        super.init()

        autoHideController = AutoHideController(
            preferences: preferences,
            canHide: { [weak self] in
                self?.canAutoHide() ?? false
            },
            hide: { [weak self] in
                self?.autoHideWindow()
            }
        )
        observeApplicationActivation(notificationCenter: notificationCenter)
    }

    func configure(window: NSWindow) {
        let isNewWindow = managedWindow !== window
        managedWindow = window
        window.tabbingMode = .disallowed
        window.level = .floating
        window.collectionBehavior.insert(.canJoinAllSpaces)
        window.collectionBehavior.insert(.fullScreenAuxiliary)
        window.isReleasedWhenClosed = false
        window.delegate = self
        PoCBranding.apply(to: window)

        if isNewWindow {
            restoreSavedFrame(to: window)
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        autoHideController?.cancel()
        saveFrame(of: sender)
        notifyMonitoringShouldStop()
        sender.orderOut(nil)
        return false
    }

    func windowDidMiniaturize(_ notification: Notification) {
        autoHideController?.cancel()
        notifyMonitoringShouldStop()
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        notifyWindowBecameVisible()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        syncVisibility(from: notification)
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        syncVisibility(from: notification)
    }

    func windowDidMove(_ notification: Notification) {
        saveFrame(from: notification)
    }

    func windowDidResize(_ notification: Notification) {
        saveFrame(from: notification)
    }

    func toggleWindow() {
        // 範囲選択中に本体を前面に出すと、選択画面が Esc を受け取れなくなるため何もしない
        guard !ScreenshotCoordinator.shared.isCapturing else {
            return
        }

        let window = resolvedWindow()

        // 設定画面を開いている間は、シートごと隠さず前面に出すだけにする
        if coordinator.isShowingSettings || window?.attachedSheet != nil {
            showWindow()
            return
        }

        if window?.isVisible == true {
            hideWindow()
        } else {
            showWindow()
        }
    }

    func showWindow() {
        guard let window = resolvedWindow() else {
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        autoHideController?.cancel()
        configure(window: window)
        applySavedOrDefaultFrame(to: window)
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        notifyWindowBecameVisible()
    }

    /// ウィンドウが隠れている場合だけ表示する。表示した場合は true を返す
    @discardableResult
    func showWindowIfHidden() -> Bool {
        guard let window = resolvedWindow(), !window.isVisible else {
            return false
        }

        showWindow()
        return true
    }

    func hideWindow() {
        autoHideController?.cancel()
        guard let window = resolvedWindow() else {
            return
        }

        saveFrame(of: window)
        notifyMonitoringShouldStop()
        window.orderOut(nil)
    }

    private func observeApplicationActivation(notificationCenter: NotificationCenter) {
        let resignObserver = notificationCenter.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.autoHideController?.appDidResignActive()
            }
        }
        let becomeObserver = notificationCenter.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.autoHideController?.appDidBecomeActive()
            }
        }
        applicationObservers = [resignObserver, becomeObserver]
    }

    /// Quick Look 表示中、ポインタがウィンドウ上にある間、ドラッグ中、設定画面を開いている間は隠さない。
    /// 設定画面から「システム設定を開く」とアプリが非アクティブになるため、シートごと隠れないようにする
    static func shouldAutoHide(
        isWindowVisible: Bool,
        isPreviewing: Bool,
        isPointerInWindow: Bool,
        isMouseButtonPressed: Bool,
        hasAttachedSheet: Bool = false
    ) -> Bool {
        guard isWindowVisible else {
            return true
        }

        return !isPreviewing && !isPointerInWindow && !isMouseButtonPressed && !hasAttachedSheet
    }

    private func canAutoHide() -> Bool {
        guard let window = managedWindow else {
            return true
        }

        return Self.shouldAutoHide(
            isWindowVisible: window.isVisible,
            isPreviewing: quickLookManager.isPreviewing,
            isPointerInWindow: NSMouseInRect(NSEvent.mouseLocation, window.frame, false),
            isMouseButtonPressed: NSEvent.pressedMouseButtons != 0,
            hasAttachedSheet: window.attachedSheet != nil
        )
    }

    private func autoHideWindow() {
        guard managedWindow?.isVisible == true else {
            return
        }

        hideWindow()
    }

    /// Dock やウインドウメニュー、アプリの非表示・再表示など、
    /// WindowManager を経由しない表示状態の変化にも一覧の更新と監視を追従させる
    private func syncVisibility(from notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === managedWindow else {
            return
        }

        if window.isVisible, !window.isMiniaturized {
            notifyWindowBecameVisible()
        } else {
            coordinator.windowBecameHidden()
        }
    }

    private func notifyWindowBecameVisible() {
        coordinator.windowBecameVisible()
    }

    private func notifyMonitoringShouldStop() {
        quickLookManager.closePreviewIfVisible()
        coordinator.windowBecameHidden()
    }

    private func resolvedWindow() -> NSWindow? {
        if let managedWindow {
            return managedWindow
        }

        let window = NSApp.windows.first { window in
            window.contentViewController != nil || window.contentView != nil
        }

        if let window {
            configure(window: window)
        }

        return window
    }

    private func applySavedOrDefaultFrame(to window: NSWindow) {
        if restoreSavedFrame(to: window) {
            return
        }

        position(window: window)
        saveFrame(of: window)
    }

    @discardableResult
    private func restoreSavedFrame(to window: NSWindow) -> Bool {
        guard let frame = loadSavedFrame() else {
            return false
        }

        window.setFrame(adjustedFrame(frame), display: true)
        return true
    }

    private func loadSavedFrame() -> NSRect? {
        guard let frameString = userDefaults.string(forKey: AppSettings.windowFrameKey) else {
            return nil
        }

        let frame = NSRectFromString(frameString)
        guard frame.width > 0, frame.height > 0 else {
            return nil
        }

        return frame
    }

    private func saveFrame(from notification: Notification) {
        guard let window = notification.object as? NSWindow else {
            return
        }

        saveFrame(of: window)
    }

    private func saveFrame(of window: NSWindow) {
        userDefaults.set(NSStringFromRect(window.frame), forKey: AppSettings.windowFrameKey)
    }

    private func adjustedFrame(_ frame: NSRect) -> NSRect {
        // ディスプレイ構成の変更中など、画面が1つも取得できない場合は補正しない
        guard let screen = screen(containing: frame) ?? targetScreen() else {
            return frame
        }

        let visibleFrame = screen.visibleFrame
        let width = min(frame.width, visibleFrame.width)
        let height = min(frame.height, visibleFrame.height)
        let x = min(max(frame.minX, visibleFrame.minX), visibleFrame.maxX - width)
        let y = min(max(frame.minY, visibleFrame.minY), visibleFrame.maxY - height)

        return NSRect(x: x, y: y, width: width, height: height)
    }

    private func position(window: NSWindow) {
        guard let visibleFrame = targetScreen()?.visibleFrame else {
            return
        }

        let width = min(Self.defaultWindowSize.width, visibleFrame.width)
        let height = min(Self.defaultWindowSize.height, visibleFrame.height)
        let frame = NSRect(
            x: visibleFrame.minX,
            y: visibleFrame.maxY - height,
            width: width,
            height: height
        )

        window.setFrame(frame, display: true)
    }

    private func screen(containing frame: NSRect) -> NSScreen? {
        NSScreen.screens.first { screen in
            screen.visibleFrame.intersects(frame)
        }
    }

    private func targetScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation

        return NSScreen.screens.first { screen in
            NSMouseInRect(mouseLocation, screen.frame, false)
        } ?? NSScreen.main ?? NSScreen.screens.first
    }
}

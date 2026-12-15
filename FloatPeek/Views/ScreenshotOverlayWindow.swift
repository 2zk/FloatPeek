import AppKit
import Carbon

/// 撮影した画面を全面に表示し、ドラッグで範囲を選ばせる
@MainActor
final class ScreenshotOverlayController: ScreenshotSelecting {
    private var windows: [ScreenshotOverlayWindow] = []
    private var completion: (@MainActor (ScreenshotSelection?) -> Void)?
    private var screenChangeObserver: NSObjectProtocol?
    private var workspaceObservers: [NSObjectProtocol] = []

    func selectArea(on screens: [CapturedScreen], completion: @escaping @MainActor (ScreenshotSelection?) -> Void) {
        // 前回の選択が残っていたらキャンセル扱いで閉じる
        finish(with: nil)
        self.completion = completion

        windows = screens.map { screen in
            let window = ScreenshotOverlayWindow(capturedScreen: screen)
            window.selectionView.onFinish = { [weak self] selection in
                self?.finish(with: selection)
            }
            return window
        }

        // カーソルがある画面の選択画面を、キー入力（Esc）を受け取れるようにする
        let mouseLocation = NSEvent.mouseLocation
        // 画面の上端・右端ちょうどでも外れないよう、AppKit と同じ判定を使う
        let keyWindow = windows.first { NSMouseInRect(mouseLocation, $0.frame, false) } ?? windows.first
        for window in windows where window !== keyWindow {
            window.orderFrontRegardless()
        }
        keyWindow?.makeKeyAndOrderFront(nil)
        keyWindow?.makeFirstResponder(keyWindow?.selectionView)
        windows.forEach { $0.selectionView.updateMouseLocation() }

        // 撮影中に画面の構成が変わったら、位置がずれるのでやめる
        screenChangeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.finish(with: nil)
            }
        }

        // 選択画面がキー入力を受け取れなくなっても Esc で閉じられるよう、選択中だけ Esc を登録する
        HotKeyManager.shared.registerShortcut(
            KeyboardShortcut(keyCode: UInt32(kVK_Escape), carbonModifiers: 0),
            for: .cancelScreenshot
        ) { [weak self] in
            self?.finish(with: nil)
        }

        // 別のアプリや Space へ移ったら、古い静止画が残らないようやめる
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.screensDidSleepNotification
        ].map { name in
            workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.finish(with: nil)
                }
            }
        }
        // ⌘Tab の直後に撮影を始めると、切り替えの通知が遅れて届くことがある。
        // 始めたときに前面だったアプリと FloatPeek 自身の通知ではやめない
        var ignoredProcessIDs: Set<pid_t> = [ProcessInfo.processInfo.processIdentifier]
        if let frontmostProcessID = NSWorkspace.shared.frontmostApplication?.processIdentifier {
            ignoredProcessIDs.insert(frontmostProcessID)
        }
        workspaceObservers.append(workspaceCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self, ignoredProcessIDs] notification in
            let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let processID = application?.processIdentifier
            MainActor.assumeIsolated {
                if Self.cancelsSelection(onActivationOf: processID, ignoring: ignoredProcessIDs) {
                    self?.finish(with: nil)
                }
            }
        })
    }

    /// アプリが前面に来たとき、範囲選択をやめるか。どのアプリか分からなければ、安全のためやめる
    nonisolated static func cancelsSelection(onActivationOf processID: pid_t?, ignoring ignoredProcessIDs: Set<pid_t>) -> Bool {
        guard let processID else {
            return true
        }
        return !ignoredProcessIDs.contains(processID)
    }

    private func finish(with selection: ScreenshotSelection?) {
        if let screenChangeObserver {
            NotificationCenter.default.removeObserver(screenChangeObserver)
            self.screenChangeObserver = nil
        }
        workspaceObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        workspaceObservers = []
        HotKeyManager.shared.registerShortcut(nil, for: .cancelScreenshot) {}
        windows.forEach { window in
            window.selectionView.onFinish = nil
            window.orderOut(nil)
        }
        windows = []

        let completion = completion
        self.completion = nil
        completion?(selection)
    }
}

/// 画面全体を覆う、選択用の枠なしパネル。アプリを前面に出さずにキー入力を受け取る
final class ScreenshotOverlayWindow: NSPanel {
    let selectionView: ScreenshotSelectionView

    init(capturedScreen: CapturedScreen) {
        selectionView = ScreenshotSelectionView(capturedScreen: capturedScreen)
        super.init(
            contentRect: capturedScreen.screenFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = true
        hasShadow = false
        backgroundColor = .black
        animationBehavior = .none
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        // 設定画面のフォルダ選択などのモーダル表示中でも、選択画面を操作できるようにする
        worksWhenModal = true
        contentView = selectionView
        setFrame(capturedScreen.screenFrame, display: false)
    }

    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        false
    }

    override func cancelOperation(_ sender: Any?) {
        selectionView.cancel()
    }
}

/// 撮影した画面、暗くした背景、選択範囲、カーソル位置の補助線を描く
final class ScreenshotSelectionView: NSView {
    var onFinish: ((ScreenshotSelection?) -> Void)?

    private let capturedScreen: CapturedScreen
    private let screenImage: NSImage
    private var mouseLocation: CGPoint?
    private var dragStart: CGPoint?
    private var selection: CGRect?

    init(capturedScreen: CapturedScreen) {
        self.capturedScreen = capturedScreen
        screenImage = NSImage(cgImage: capturedScreen.image, size: capturedScreen.screenFrame.size)
        super.init(frame: CGRect(origin: .zero, size: capturedScreen.screenFrame.size))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 左上原点にして、画面の座標と撮影画像の向きをそろえる
    override var isFlipped: Bool {
        true
    }

    override var acceptsFirstResponder: Bool {
        true
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.crosshair.set()
    }

    /// 表示直後、マウスを動かす前から補助線を出す
    func updateMouseLocation() {
        guard let window else {
            return
        }
        let screenPoint = NSEvent.mouseLocation
        if NSMouseInRect(screenPoint, window.frame, false) {
            let windowPoint = window.convertPoint(fromScreen: screenPoint)
            update(mouseLocation: convert(windowPoint, from: nil), selection: selection)
        } else {
            update(mouseLocation: nil, selection: selection)
        }
    }

    // MARK: - マウスとキー

    override func mouseMoved(with event: NSEvent) {
        NSCursor.crosshair.set()
        update(mouseLocation: convert(event.locationInWindow, from: nil), selection: selection)
    }

    override func mouseExited(with event: NSEvent) {
        guard dragStart == nil else {
            return
        }
        update(mouseLocation: nil, selection: selection)
    }

    override func mouseEntered(with event: NSEvent) {
        mouseMoved(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        dragStart = point
        update(mouseLocation: point, selection: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart else {
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        update(
            mouseLocation: CGPoint(
                x: min(max(point.x, bounds.minX), bounds.maxX),
                y: min(max(point.y, bounds.minY), bounds.maxY)
            ),
            selection: ScreenshotGeometry.selectionRect(from: dragStart, to: point, in: bounds)
        )
    }

    /// 変わった部分（補助線の帯、選択範囲とサイズ表示）だけを描き直す。大きな画面でも遅れないように
    private func update(mouseLocation newMouseLocation: CGPoint?, selection newSelection: CGRect?) {
        let dirtyRects = guideLineRects(at: mouseLocation) + guideLineRects(at: newMouseLocation)
            + selectionRects(for: selection) + selectionRects(for: newSelection)
        mouseLocation = newMouseLocation
        selection = newSelection
        dirtyRects.forEach { setNeedsDisplay($0) }
    }

    private func guideLineRects(at point: CGPoint?) -> [CGRect] {
        guard let point else {
            return []
        }
        let x = floor(point.x)
        let y = floor(point.y)
        return [
            CGRect(x: bounds.minX, y: y - 2, width: bounds.width, height: 5),
            CGRect(x: x - 2, y: bounds.minY, width: 5, height: bounds.height)
        ]
    }

    private func selectionRects(for selection: CGRect?) -> [CGRect] {
        guard let selection else {
            return []
        }
        var rects = [selection.insetBy(dx: -2, dy: -2)]
        if let label = sizeLabel(for: selection) {
            rects.append(label.rect.insetBy(dx: -2, dy: -2))
        }
        return rects
    }

    override func mouseUp(with event: NSEvent) {
        guard let dragStart else {
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        let selection = ScreenshotGeometry.selectionRect(from: dragStart, to: point, in: bounds)
        self.dragStart = nil

        // クリックだけ（小さすぎる選択）は撮影しない
        guard let pixelRect = pixelRect(for: selection),
              let image = capturedScreen.image.cropping(to: pixelRect) else {
            cancel()
            return
        }
        onFinish?(ScreenshotSelection(image: image, scale: capturedScreen.scale))
    }

    override func rightMouseDown(with event: NSEvent) {
        cancel()
    }

    override func keyDown(with event: NSEvent) {
        if Int(event.keyCode) == kVK_Escape {
            cancel()
            return
        }
        super.keyDown(with: event)
    }

    func cancel() {
        onFinish?(nil)
    }

    // MARK: - 描画

    override func draw(_ dirtyRect: NSRect) {
        // 撮影した画面は1回だけ描き、選択範囲の外側だけを暗くする
        screenImage.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)

        let dimPath = NSBezierPath(rect: bounds)
        if let selection, selection.width > 0, selection.height > 0 {
            dimPath.appendRect(selection)
            dimPath.windingRule = .evenOdd
        }
        NSColor.black.withAlphaComponent(0.3).setFill()
        dimPath.fill()

        if let selection, selection.width > 0, selection.height > 0 {
            drawSelection(selection)
        }
        if let mouseLocation {
            drawGuideLines(at: mouseLocation)
        }
    }

    private func drawSelection(_ selection: CGRect) {
        let border = NSBezierPath(rect: selection.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        NSColor.white.setStroke()
        border.stroke()

        if let label = sizeLabel(for: selection) {
            NSColor.black.withAlphaComponent(0.7).setFill()
            NSBezierPath(roundedRect: label.rect, xRadius: 4, yRadius: 4).fill()
            label.text.draw(at: CGPoint(
                x: label.rect.minX + Self.labelPadding.width,
                y: label.rect.minY + Self.labelPadding.height
            ))
        }
    }

    /// カーソル位置を通る、画面いっぱいの縦横の線。明るい背景でも見えるよう黒い影を付ける
    private func drawGuideLines(at point: CGPoint) {
        let x = floor(point.x) + 0.5
        let y = floor(point.y) + 0.5

        for (color, offset) in [(NSColor.black.withAlphaComponent(0.6), CGFloat(1)), (NSColor.white.withAlphaComponent(0.9), CGFloat(0))] {
            let path = NSBezierPath()
            path.move(to: CGPoint(x: bounds.minX, y: y + offset))
            path.line(to: CGPoint(x: bounds.maxX, y: y + offset))
            path.move(to: CGPoint(x: x + offset, y: bounds.minY))
            path.line(to: CGPoint(x: x + offset, y: bounds.maxY))
            path.lineWidth = 1
            color.setStroke()
            path.stroke()
        }
    }

    private static let labelPadding = CGSize(width: 6, height: 3)

    /// 選択範囲の右下に出す「W × H」（画素数）の位置と文字
    private func sizeLabel(for selection: CGRect) -> (rect: CGRect, text: NSAttributedString)? {
        guard selection.width > 0, selection.height > 0, let pixelRect = pixelRect(for: selection) else {
            return nil
        }
        let text = NSAttributedString(
            string: "\(Int(pixelRect.width)) × \(Int(pixelRect.height))",
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                .foregroundColor: NSColor.white
            ]
        )
        let size = text.size()
        let padding = Self.labelPadding
        var rect = CGRect(
            x: selection.maxX - size.width - padding.width * 2,
            y: selection.maxY + 4,
            width: ceil(size.width + padding.width * 2),
            height: ceil(size.height + padding.height * 2)
        )
        // 画面の下端からはみ出す場合は選択範囲の内側、左端からはみ出す場合は画面の端に置く
        if rect.maxY > bounds.maxY {
            rect.origin.y = selection.maxY - rect.height - 4
        }
        rect.origin.x = max(rect.minX, bounds.minX)
        return (rect, text)
    }

    private func pixelRect(for selection: CGRect) -> CGRect? {
        ScreenshotGeometry.pixelRect(
            forSelection: selection,
            screenSize: bounds.size,
            imageSize: CGSize(width: capturedScreen.image.width, height: capturedScreen.image.height)
        )
    }
}

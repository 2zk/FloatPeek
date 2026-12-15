@preconcurrency import AppKit
import Carbon
import Combine
import SwiftUI

struct AnnotationCanvasView: NSViewRepresentable {
    @ObservedObject var document: AnnotationDocument
    let onCopy: () -> Void
    let onCopyAndClose: () -> Void
    let onSave: () -> Void
    let onClose: () -> Void

    func makeNSView(context: Context) -> AnnotationCanvasNSView {
        let view = AnnotationCanvasNSView(document: document)
        update(view)
        return view
    }

    func updateNSView(_ nsView: AnnotationCanvasNSView, context: Context) {
        update(nsView)
    }

    private func update(_ view: AnnotationCanvasNSView) {
        if view.document !== document {
            view.document = document
        }
        view.onCopy = onCopy
        view.onCopyAndClose = onCopyAndClose
        view.onSave = onSave
        view.onClose = onClose
        view.needsDisplay = true
    }
}

final class AnnotationCanvasNSView: NSView, NSTextFieldDelegate, NSUserInterfaceValidations {
    var document: AnnotationDocument {
        didSet {
            cancelTextEditing()
            interaction = .none
            observeDocument()
            needsDisplay = true
        }
    }

    var onCopy: () -> Void = {}
    var onCopyAndClose: () -> Void = {}
    var onSave: () -> Void = {}
    var onClose: () -> Void = {}

    /// 画像の周囲に残す余白
    static let imagePadding: CGFloat = 16
    /// クリックとドラッグを区別する移動量（画面上のポイント）
    static let dragThreshold: CGFloat = 3
    /// 注釈をつかむときの当たり判定の余裕（画面上のポイント）
    static let hitTolerance: CGFloat = 6
    /// 先端や角のハンドルをつかむときの当たり判定の半径（画面上のポイント）
    static let handleHitRadius: CGFloat = 8
    /// テキストや番号を置ける範囲として、画像の外側に許す余裕（画面上のポイント）
    static let placementTolerance: CGFloat = 4

    private enum Interaction {
        case none
        case moving(Annotation.ID, lastPoint: CGPoint)
        case adjusting(Annotation.ID, AnnotationHandle)
        case pendingCreation(start: CGPoint, viewStart: CGPoint)
        case creating(Annotation.ID)
    }

    private static let toolKeys: [Character: AnnotationTool] = [
        "v": .select,
        "r": .rectangle,
        "f": .fill,
        "a": .arrow,
        "t": .text,
        "b": .callout,
        "n": .badge
    ]

    private static let colorKeys: [Character: AnnotationColor] = [
        "1": .red,
        "2": .yellow,
        "3": .blue,
        "4": .green,
        "5": .black
    ]

    /// 英字・数字が得られないとき（かな入力など）に使う、US 配列での位置と文字
    private static let usLayoutCharacters: [Int: Character] = [
        kVK_ANSI_A: "a", kVK_ANSI_B: "b", kVK_ANSI_C: "c", kVK_ANSI_F: "f", kVK_ANSI_L: "l",
        kVK_ANSI_N: "n", kVK_ANSI_R: "r", kVK_ANSI_S: "s", kVK_ANSI_T: "t", kVK_ANSI_V: "v",
        kVK_ANSI_Z: "z",
        kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4", kVK_ANSI_5: "5"
    ]

    /// 押したキーの刻印の文字（英小文字か数字）。ドイツ語配列や Dvorak でも刻印どおりに動くよう、
    /// キーの位置ではなく入力される文字で判定する。かな入力などで英数字が得られないときは US 配列の位置で判定する
    static func keyCharacter(of event: NSEvent) -> Character? {
        if let characters = event.charactersIgnoringModifiers?.lowercased(),
           characters.count == 1,
           let character = characters.first,
           character.isASCII,
           character.isLetter || character.isNumber {
            return character
        }
        return usLayoutCharacters[Int(event.keyCode)]
    }

    private var interaction: Interaction = .none

    /// ドラッグなどの操作中でないか
    private var isIdle: Bool {
        if case .none = interaction {
            return true
        }
        return false
    }
    private var textField: NSTextField?
    private var documentObservation: AnyCancellable?

    init(document: AnnotationDocument) {
        self.document = document
        super.init(frame: .zero)
        observeDocument()
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(localized("Image with annotations"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool {
        true
    }

    override var acceptsFirstResponder: Bool {
        true
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else {
                return
            }
            window.makeFirstResponder(self)
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutTextField()
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        addCursorRect(imageRect, cursor: document.tool == .select ? .arrow : .crosshair)

        // 選択中の注釈のハンドルでは、つかめることが分かるカーソルにする
        guard let selected = document.selectedAnnotation else {
            return
        }
        let radius = Self.handleHitRadius
        for (_, point) in AnnotationGeometry.handles(for: selected, metrics: document.metrics) {
            let center = viewRect(fromImage: CGRect(origin: point, size: .zero)).origin
            addCursorRect(
                CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2),
                cursor: .pointingHand
            )
        }
    }

    // MARK: - 座標変換

    private var imageSize: CGSize {
        document.metrics.imageSize
    }

    private var imageRect: CGRect {
        AnnotationGeometry.fittedRect(imageSize: imageSize, in: bounds, padding: Self.imagePadding)
    }

    private var viewScale: CGFloat {
        let rect = imageRect
        guard imageSize.width > 0, rect.width > 0 else {
            return 1
        }
        return rect.width / imageSize.width
    }

    private func imagePoint(fromView point: CGPoint, clamped: Bool = false) -> CGPoint {
        let rect = imageRect
        let scale = viewScale
        var result = CGPoint(x: (point.x - rect.minX) / scale, y: (point.y - rect.minY) / scale)
        if clamped {
            result.x = min(max(result.x, 0), imageSize.width)
            result.y = min(max(result.y, 0), imageSize.height)
        }
        return result
    }

    private func viewRect(fromImage rect: CGRect) -> CGRect {
        let origin = imageRect.origin
        let scale = viewScale
        return CGRect(
            x: origin.x + rect.minX * scale,
            y: origin.y + rect.minY * scale,
            width: rect.width * scale,
            height: rect.height * scale
        )
    }

    // MARK: - 描画

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else {
            return
        }

        let rect = imageRect
        guard rect.width > 0, rect.height > 0 else {
            return
        }

        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: 2),
            blur: 10,
            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.3)
        )
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(rect)
        context.restoreGState()

        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: viewScale, y: viewScale)
        // 書き出し結果と同じく、画像の外にはみ出した部分は表示しない
        context.clip(to: CGRect(origin: .zero, size: imageSize))
        AnnotationRenderer.draw(
            image: document.image,
            annotations: document.annotations,
            metrics: document.metrics,
            hidingTextOf: document.editingTextID,
            in: context
        )
        context.restoreGState()

        // 画像の端にある角や先端のハンドルも見えるよう、選択表示は切り取らずに描く
        if let selected = document.selectedAnnotation {
            context.saveGState()
            context.translateBy(x: rect.minX, y: rect.minY)
            context.scaleBy(x: viewScale, y: viewScale)
            AnnotationRenderer.drawSelection(
                of: selected,
                metrics: document.metrics,
                viewScale: viewScale,
                in: context
            )
            context.restoreGState()
        }
    }

    // MARK: - マウス操作

    override func mouseDown(with event: NSEvent) {
        document.disarmDiscard()
        commitTextEditing()
        window?.makeFirstResponder(self)

        let viewPoint = convert(event.locationInWindow, from: nil)
        let point = imagePoint(fromView: viewPoint)
        let hit = AnnotationGeometry.hitTest(
            point,
            annotations: document.annotations,
            metrics: document.metrics,
            tolerance: Self.hitTolerance / viewScale
        )

        if event.clickCount == 2, let hit, hit.kind.hasText {
            document.selectedID = hit.id
            beginTextEditing(hit.id, isNew: false)
            return
        }

        // 選択中の注釈の先端や角をつかんだ場合は、その点だけを動かす
        if let selected = document.selectedAnnotation,
           let handle = AnnotationGeometry.handle(
            at: point,
            of: selected,
            metrics: document.metrics,
            radius: Self.handleHitRadius / viewScale
           ) {
            document.beginChange()
            interaction = .adjusting(selected.id, handle)
            return
        }

        // どのツールでも、既存の注釈をつかんだ場合は移動する
        if let hit {
            document.selectedID = hit.id
            document.beginChange()
            interaction = .moving(hit.id, lastPoint: imagePoint(fromView: viewPoint, clamped: true))
            return
        }

        document.selectedID = nil
        let clampedPoint = imagePoint(fromView: viewPoint, clamped: true)

        switch document.tool {
        case .select:
            interaction = .none
        case .text:
            // 画像の外の余白をクリックしたときは、画像の端に注釈を作らない
            guard isInsidePlacementArea(viewPoint) else {
                interaction = .none
                return
            }
            let annotation = makeAnnotation(kind: .text, start: clampedPoint, end: clampedPoint)
            document.appendDraft(annotation)
            beginTextEditing(annotation.id, isNew: true)
            interaction = .none
        case .badge:
            guard isInsidePlacementArea(viewPoint) else {
                interaction = .none
                return
            }
            // 押したままドラッグすれば位置を直せる。離すまでを 1 回の取り消し単位にする
            var annotation = makeAnnotation(kind: .badge, start: clampedPoint, end: clampedPoint)
            annotation.number = document.nextBadgeNumber
            document.appendDraft(annotation)
            interaction = .moving(annotation.id, lastPoint: clampedPoint)
        case .rectangle, .fill, .arrow, .callout:
            interaction = .pendingCreation(start: clampedPoint, viewStart: viewPoint)
        }
    }

    private func isInsidePlacementArea(_ viewPoint: CGPoint) -> Bool {
        imageRect
            .insetBy(dx: -Self.placementTolerance, dy: -Self.placementTolerance)
            .contains(viewPoint)
    }

    override func mouseDragged(with event: NSEvent) {
        let viewPoint = convert(event.locationInWindow, from: nil)

        switch interaction {
        case .none:
            return
        case let .moving(id, lastPoint):
            // つかんだ点を画像内に留め、注釈が画像の外へ出て見えなく・つかめなくならないようにする
            let point = imagePoint(fromView: viewPoint, clamped: true)
            let delta = CGVector(dx: point.x - lastPoint.x, dy: point.y - lastPoint.y)
            document.update(id) { $0 = $0.translated(by: delta) }
            interaction = .moving(id, lastPoint: point)
        case let .adjusting(id, handle):
            let point = imagePoint(fromView: viewPoint, clamped: true)
            document.update(id) { $0 = $0.movingHandle(handle, to: point) }
        case let .pendingCreation(start, viewStart):
            guard hypot(viewPoint.x - viewStart.x, viewPoint.y - viewStart.y) >= Self.dragThreshold,
                  let kind = document.tool.annotationKind else {
                return
            }
            let point = imagePoint(fromView: viewPoint, clamped: true)
            let annotation = makeAnnotation(kind: kind, start: start, end: point)
            document.appendDraft(annotation)
            interaction = .creating(annotation.id)
        case let .creating(id):
            let point = imagePoint(fromView: viewPoint, clamped: true)
            document.update(id) { $0.end = point }
        }
    }

    override func mouseUp(with event: NSEvent) {
        let currentInteraction = interaction
        interaction = .none

        switch currentInteraction {
        case .none:
            return
        case let .moving(id, _):
            document.normalizePosition(of: id)
            document.endChange()
        case .adjusting:
            document.endChange()
        case let .pendingCreation(start, viewStart):
            // 吹き出しはクリックだけでも、しっぽなしで置けるようにする（画像の外の余白では作らない）
            guard document.tool == .callout, isInsidePlacementArea(viewStart) else {
                return
            }
            let annotation = makeAnnotation(kind: .callout, start: start, end: start)
            document.appendDraft(annotation)
            beginTextEditing(annotation.id, isNew: true)
        case let .creating(id):
            if document.annotation(withID: id)?.kind == .callout {
                beginTextEditing(id, isNew: true)
            } else {
                document.endChange()
            }
        }
    }

    private func makeAnnotation(kind: AnnotationKind, start: CGPoint, end: CGPoint) -> Annotation {
        Annotation(
            kind: kind,
            start: start,
            end: end,
            color: document.color,
            strokeWidth: document.strokeWidth
        )
    }

    // MARK: - キー操作

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard modifiers.isEmpty else {
            super.keyDown(with: event)
            return
        }

        let keyCode = Int(event.keyCode)
        if keyCode != kVK_Escape {
            document.disarmDiscard()
        }
        switch keyCode {
        case kVK_Delete, kVK_ForwardDelete:
            document.removeSelected()
        case kVK_Escape:
            if document.selectedID != nil {
                document.selectedID = nil
            } else {
                onClose()
            }
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if let selected = document.selectedAnnotation, selected.kind.hasText {
                beginTextEditing(selected.id, isNew: false)
            }
        default:
            let character = Self.keyCharacter(of: event)
            if let tool = character.flatMap({ Self.toolKeys[$0] }) {
                document.tool = tool
            } else if let color = character.flatMap({ Self.colorKeys[$0] }) {
                document.setColor(color)
            } else {
                super.keyDown(with: event)
            }
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.window === window, window?.isKeyWindow == true else {
            return super.performKeyEquivalent(with: event)
        }

        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let keyCode = Int(event.keyCode)
        let character = Self.keyCharacter(of: event)

        if character == "s", modifiers == .command {
            commitTextEditing()
            onSave()
            return true
        }

        if keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter, modifiers == .command {
            // 日本語の変換中は、変換の確定を優先する
            if let editor = textField?.currentEditor() as? NSTextView, editor.hasMarkedText() {
                return super.performKeyEquivalent(with: event)
            }
            commitTextEditing()
            window?.makeFirstResponder(self)
            onCopyAndClose()
            return true
        }

        if let editor = textField?.currentEditor() as? NSTextView {
            // 文字を選択していない入力中の ⌘C は、入力を確定して画像をコピーする（Return を挟まずに貼り付けられる）
            if character == "c", modifiers == .command,
               editor.selectedRange().length == 0, !editor.hasMarkedText() {
                commitTextEditing()
                window?.makeFirstResponder(self)
                onCopy()
                return true
            }
            // それ以外のコピーや取り消しは入力欄に任せる
            return super.performKeyEquivalent(with: event)
        }
        guard textField == nil else {
            return super.performKeyEquivalent(with: event)
        }

        // 編集メニューのキー相当より先にここで受け、1 回の押下で 1 回だけ動かす。
        // メニューからのクリックは下の undo(_:) などで受ける
        switch (character, modifiers) {
        case ("z", .command):
            undo(nil)
            return true
        case ("z", [.command, .shift]):
            redo(nil)
            return true
        case ("c", .command):
            copy(nil)
            return true
        case ("l", .command):
            rotate(.counterclockwise)
            return true
        case ("r", .command):
            rotate(.clockwise)
            return true
        default:
            return super.performKeyEquivalent(with: event)
        }
    }

    // MARK: - 編集メニュー

    @objc func undo(_ sender: Any?) {
        // ドラッグ中に履歴を動かすと、その後の変更が履歴に乗らなくなるため無視する
        guard isIdle else {
            return
        }
        document.undo()
    }

    @objc func redo(_ sender: Any?) {
        guard isIdle else {
            return
        }
        document.redo()
    }

    private func rotate(_ direction: ImageRotationDirection) {
        // ドラッグ中に回すと、つかんでいる注釈の座標がずれるため無視する
        guard isIdle else {
            return
        }
        document.disarmDiscard()
        document.rotate(direction)
    }

    @objc func copy(_ sender: Any?) {
        onCopy()
    }

    @objc func delete(_ sender: Any?) {
        document.removeSelected()
    }

    func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)):
            return isIdle && document.canUndo
        case #selector(redo(_:)):
            return isIdle && document.canRedo
        case #selector(delete(_:)):
            return document.selectedID != nil
        case #selector(copy(_:)):
            return true
        default:
            return false
        }
    }

    // MARK: - 文字入力

    private func beginTextEditing(_ id: Annotation.ID, isNew: Bool) {
        guard let annotation = document.annotation(withID: id) else {
            return
        }

        if !isNew {
            document.beginChange()
        }
        document.editingTextID = id

        let field = NSTextField(string: annotation.text)
        field.isBordered = false
        field.isBezeled = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = self
        addSubview(field)
        textField = field
        layoutTextField()

        window?.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
        needsDisplay = true
    }

    private func layoutTextField() {
        guard let field = textField,
              let id = document.editingTextID,
              let annotation = document.annotation(withID: id) else {
            return
        }

        let baseFont = AnnotationLayout.font(for: annotation, metrics: document.metrics)
        let font = NSFont.systemFont(ofSize: max(baseFont.pointSize * viewScale, 9), weight: .bold)
        field.font = font

        let textFrame: CGRect
        switch annotation.kind {
        case .callout:
            textFrame = AnnotationLayout.callout(for: annotation, metrics: document.metrics).textFrame
            field.textColor = NSColor(cgColor: annotation.color.calloutTextColor)
            field.drawsBackground = false
        default:
            textFrame = AnnotationLayout.textFrame(for: annotation, metrics: document.metrics)
            field.textColor = NSColor(cgColor: annotation.color.cgColor)
            // 縁取りなしでも読めるよう、入力中だけ薄い背景を敷く
            field.drawsBackground = true
            field.backgroundColor = NSColor.white.withAlphaComponent(0.75)
        }

        var frame = viewRect(fromImage: textFrame)
        // NSTextField 内部の余白ぶん左へずらし、入力中も確定後とほぼ同じ位置に見せる
        frame.origin.x -= 2
        frame.size.width = max(frame.width + font.pointSize * 2, font.pointSize * 4)
        frame.size.height = max(frame.height, ceil(font.ascender - font.descender + font.leading) + 2)
        field.frame = frame
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = textField, let id = document.editingTextID else {
            return
        }

        document.update(id) { $0.text = field.stringValue }
        layoutTextField()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitTextEditing()
            window?.makeFirstResponder(self)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            // Esc は入力の取り消し。新しい注釈は消し、再編集は元の文字へ戻す
            cancelTextInput()
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        commitTextEditing()
    }

    /// 入力を確定する。空のまま確定した注釈は取り除く
    func commitTextEditing() {
        guard let field = textField else {
            return
        }

        let id = document.editingTextID
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        removeTextField(field)

        if let id {
            if text.isEmpty {
                document.discardWithinChange(id)
            } else {
                document.update(id) { $0.text = text }
                // 画像の端で内側へずらして表示した位置を座標へ書き戻し、ドラッグですぐ動くようにする
                document.normalizePosition(of: id)
            }
        }
        document.editingTextID = nil
        document.endChange()
        needsDisplay = true
    }

    /// 入力を取り消して、入力を始める前の状態へ戻す
    private func cancelTextInput() {
        guard let field = textField else {
            return
        }
        removeTextField(field)
        document.cancelPendingChange()
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    /// 取り消し操作や画像の切り替えで、入力内容を反映せずに入力欄を閉じる
    private func cancelTextEditing() {
        guard let field = textField else {
            return
        }
        removeTextField(field)
    }

    private func removeTextField(_ field: NSTextField) {
        // 先に参照と delegate を外し、フォーカス移動による再入を防ぐ
        textField = nil
        field.delegate = nil
        if let window, window.firstResponder === field.currentEditor() {
            window.makeFirstResponder(self)
        }
        field.removeFromSuperview()
    }

    // MARK: - 状態の監視

    private func observeDocument() {
        documentObservation = document.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.documentDidChange()
                }
            }
    }

    private func documentDidChange() {
        if textField != nil, document.editingTextID == nil {
            cancelTextEditing()
        } else {
            layoutTextField()
        }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }
}

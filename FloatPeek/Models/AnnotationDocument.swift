import Combine
import CoreGraphics
import Foundation
import ImageIO

/// エディタで開いている1枚の画像と注釈の状態
@MainActor
final class AnnotationDocument: ObservableObject {
    let sourceURL: URL
    /// 開いたときの向きの画像。回転はこの画像から作り直し、何度回しても画質を落とさない
    let originalImage: CGImage
    /// いまの向きの画像。表示・書き出し・QR コードの読み取りに使う
    @Published private(set) var image: CGImage
    private(set) var metrics: AnnotationMetrics
    /// 開いたときから時計回りに 90 度ずつ回した回数（0〜3）
    @Published private(set) var quarterTurns = 0
    /// 元画像の DPI。書き出しでも同じ値を書き込み、貼り付け先での大きさを保つ
    let sourceDPI: CGFloat?
    /// ⌘S の保存方法。撮影直後の画像は元ファイルを上書きする
    @Published private(set) var saveMode: ImageEditorSaveMode

    @Published private(set) var annotations: [Annotation] = []
    @Published var selectedID: Annotation.ID?
    /// ツールバーのクリックで替えたときも「もう一度 Esc で破棄」の待ちを解く（キーで替えたときと同じ）
    @Published var tool: AnnotationTool = .rectangle {
        didSet {
            disarmDiscard()
        }
    }
    /// 四角・矢印・文字などの色。前回の値を覚える
    @Published private var strokeColor: AnnotationColor
    /// 塗りつぶしの色。隠す用途なので既定は黒にし、線の色とは別に持つ
    @Published private var fillColor: AnnotationColor = .black
    @Published private(set) var strokeWidth: AnnotationStrokeWidth
    @Published var editingTextID: Annotation.ID?
    @Published private(set) var statusMessage: String?
    /// 未コピーの注釈があるときに一度閉じようとした状態。もう一度閉じると破棄する
    @Published private(set) var isDiscardArmed = false

    /// 別名保存の形式。前回選んだ形式を覚える。撮影直後の上書き保存では使わない
    @Published var saveFormat: ScreenshotFileFormat = .png {
        didSet {
            disarmDiscard()
            if saveFormat != oldValue {
                onSaveFormatChange?(saveFormat)
            }
        }
    }
    /// 別名保存の形式を変えたときに呼ぶ。次に開いたときの初期値として保存する
    var onSaveFormatChange: ((ScreenshotFileFormat) -> Void)?
    /// この編集中に ⌘S で作ったファイル。2回目以降の保存はここへ上書きする
    var savedCopyURL: URL?
    /// 線の色か太さを変えたときに呼ぶ。次に開いたときの初期値として保存する
    var onStyleChange: ((AnnotationColor, AnnotationStrokeWidth) -> Void)?

    /// 取り消し・やり直しで戻す状態。回転も注釈と同じ履歴で扱う
    private struct EditorState: Equatable {
        var annotations: [Annotation]
        var quarterTurns: Int
    }

    private var undoStack: [EditorState] = []
    /// 回した画像を作る。テストで失敗を再現できるよう差し替えられる
    var makeRotatedImage: (CGImage, Int) -> CGImage? = { image, quarterTurns in
        AnnotationDocument.rotatedImage(image, quarterTurns: quarterTurns)
    }
    private var redoStack: [EditorState] = []
    private var pendingSnapshot: EditorState?
    private var statusClearTask: Task<Void, Never>?
    /// 最後にコピーまたは保存したときの状態
    private var exportedState = EditorState(annotations: [], quarterTurns: 0)

    private var currentState: EditorState {
        EditorState(annotations: annotations, quarterTurns: quarterTurns)
    }

    init(
        sourceURL: URL,
        image: CGImage,
        pixelsPerPoint: CGFloat = 1,
        dpi: CGFloat? = nil,
        color: AnnotationColor = .red,
        strokeWidth: AnnotationStrokeWidth = .medium,
        saveMode: ImageEditorSaveMode = .editedCopy
    ) {
        self.sourceURL = sourceURL
        self.originalImage = image
        self.image = image
        self.metrics = AnnotationMetrics(
            imageSize: CGSize(width: image.width, height: image.height),
            pixelsPerPoint: pixelsPerPoint
        )
        self.sourceDPI = dpi
        self.saveMode = saveMode
        self.strokeColor = color
        self.strokeWidth = strokeWidth
    }

    /// 画像ファイルを向き情報を反映して読み込む
    convenience init?(
        contentsOf url: URL,
        color: AnnotationColor = .red,
        strokeWidth: AnnotationStrokeWidth = .medium,
        saveMode: ImageEditorSaveMode = .editedCopy
    ) {
        guard let image = Self.loadImage(at: url) else {
            return nil
        }
        let dpi = Self.loadDPI(at: url)
        self.init(
            sourceURL: url,
            image: image,
            pixelsPerPoint: AnnotationMetrics.pixelsPerPoint(dpi: dpi),
            dpi: dpi,
            color: color,
            strokeWidth: strokeWidth,
            saveMode: saveMode
        )
    }

    var canUndo: Bool {
        !undoStack.isEmpty
    }

    var canRedo: Bool {
        !redoStack.isEmpty
    }

    var selectedAnnotation: Annotation? {
        guard let selectedID else {
            return nil
        }
        return annotation(withID: selectedID)
    }

    func annotation(withID id: Annotation.ID) -> Annotation? {
        annotations.first { $0.id == id }
    }

    /// いま使う色。塗りつぶしを選んでいるときは塗りの色、それ以外は線の色
    var color: AnnotationColor {
        usesFillColor ? fillColor : strokeColor
    }

    private var usesFillColor: Bool {
        if let selectedAnnotation {
            return selectedAnnotation.kind == .filledRectangle
        }
        return tool == .fill
    }

    /// 次に置く番号
    var nextBadgeNumber: Int {
        (annotations.compactMap(\.number).max() ?? 0) + 1
    }

    // MARK: - コピー・保存していない変更

    /// 最後のコピー・保存より後に注釈か向きが変わっているか
    var hasUnexportedChanges: Bool {
        currentState != exportedState
    }

    func markExported() {
        exportedState = currentState
        disarmDiscard()
    }

    /// 閉じてよければ true を返す。未コピーの注釈があれば、1回目は閉じずにもう一度押すよう案内する
    func confirmDiscardIfNeeded() -> Bool {
        guard hasUnexportedChanges, !isDiscardArmed else {
            return true
        }

        showStatus(localized("Annotations not copied. Press Esc again to discard."), duration: 3)
        isDiscardArmed = true
        return false
    }

    func disarmDiscard() {
        if isDiscardArmed {
            isDiscardArmed = false
        }
    }

    /// 元ファイルが同じ名前の新しい撮影で置き換わったか。置き換わった画像は、同じ画像として前に出さない
    private(set) var isSourceReplaced = false

    /// 元ファイルが置き換わったと分かったとき。ウィンドウのタイトルを付け直すのに使う
    var onSourceReplaced: (() -> Void)?

    /// 元ファイルが同じ名前の新しい撮影で置き換わったときに呼ぶ。以後の ⌘S は別名で保存し、新しい撮影を上書きしない
    func markSourceReplaced() {
        let wasReplaced = isSourceReplaced
        isSourceReplaced = true
        saveMode = .editedCopy
        if !wasReplaced {
            onSourceReplaced?()
        }
    }

    // MARK: - 下部の案内

    /// 状態に合わせて下部に出す操作の案内
    var hintKey: String {
        if editingTextID != nil {
            return "Return to finish · Esc to cancel"
        }
        if let selectedAnnotation {
            return selectedAnnotation.kind.hasText
                ? "Return to edit text · Delete to remove · Esc to deselect"
                : "Drag to move · Delete to remove · Esc to deselect"
        }
        if tool == .text || tool == .badge {
            return "Click to place · ⌘↩ to copy and close · Esc to close"
        }
        return "Drag to draw · ⌘↩ to copy and close · Esc to close"
    }

    // MARK: - 変更のまとまり

    /// ドラッグや文字入力など、複数回の更新を1回の取り消し単位にまとめる
    func beginChange() {
        if pendingSnapshot == nil {
            pendingSnapshot = currentState
        }
    }

    func endChange() {
        guard let snapshot = pendingSnapshot else {
            return
        }

        pendingSnapshot = nil
        guard snapshot != currentState else {
            return
        }

        // 取り消し履歴は @Published ではないため、Undo / Redo ボタンの状態を更新させる
        objectWillChange.send()
        undoStack.append(snapshot)
        redoStack.removeAll()
        disarmDiscard()
    }

    /// 進行中のまとまりを始める前の状態へ戻す。文字入力中の Esc で使う
    func cancelPendingChange() {
        guard let snapshot = pendingSnapshot else {
            editingTextID = nil
            return
        }

        pendingSnapshot = nil
        editingTextID = nil
        restore(snapshot)
    }

    /// 1回の操作を取り消し単位にする。文字入力など別のまとまりの途中なら、そのまとまりに含める
    private func performChange(_ body: () -> Void) {
        let ownsChange = pendingSnapshot == nil
        beginChange()
        body()
        if ownsChange {
            endChange()
        }
    }

    // MARK: - 編集

    func add(_ annotation: Annotation) {
        performChange {
            annotations.append(annotation)
            selectedID = annotation.id
        }
    }

    /// `beginChange()` と `endChange()` の間で使う、取り消し履歴を積まない更新
    func update(_ id: Annotation.ID, _ transform: (inout Annotation) -> Void) {
        guard let index = annotations.firstIndex(where: { $0.id == id }) else {
            return
        }

        var annotation = annotations[index]
        transform(&annotation)
        annotations[index] = annotation
    }

    /// 画像の端で内側へずらして表示している位置を、注釈の座標へ書き戻す
    func normalizePosition(of id: Annotation.ID) {
        let metrics = metrics
        update(id) { $0 = AnnotationLayout.normalized($0, metrics: metrics) }
    }

    func appendDraft(_ annotation: Annotation) {
        beginChange()
        annotations.append(annotation)
        selectedID = annotation.id
    }

    /// 変更のまとまりの途中で注釈を取り除く。空のまま確定したテキストの破棄に使う
    func discardWithinChange(_ id: Annotation.ID) {
        annotations.removeAll { $0.id == id }
        if selectedID == id {
            selectedID = nil
        }
    }

    func remove(_ id: Annotation.ID) {
        performChange {
            let removedBadge = annotation(withID: id)?.kind == .badge
            annotations.removeAll { $0.id == id }
            if removedBadge {
                renumberBadges()
            }
            if selectedID == id {
                selectedID = nil
            }
            if editingTextID == id {
                editingTextID = nil
            }
        }
    }

    @discardableResult
    func removeSelected() -> Bool {
        guard let selectedID else {
            return false
        }

        remove(selectedID)
        return true
    }

    func setColor(_ color: AnnotationColor) {
        disarmDiscard()
        if usesFillColor {
            fillColor = color
        } else {
            strokeColor = color
            onStyleChange?(strokeColor, strokeWidth)
        }
        applyStyleToSelection { $0.color = color }
    }

    func setStrokeWidth(_ strokeWidth: AnnotationStrokeWidth) {
        disarmDiscard()
        self.strokeWidth = strokeWidth
        onStyleChange?(strokeColor, strokeWidth)
        applyStyleToSelection { $0.strokeWidth = strokeWidth }
    }

    func undo() {
        finishPendingChange()
        guard let snapshot = undoStack.last else {
            return
        }

        // 画像を回し直せなかったときは状態が変わらないので、履歴も動かさない
        let current = currentState
        guard restore(snapshot) else {
            return
        }
        undoStack.removeLast()
        redoStack.append(current)
        disarmDiscard()
    }

    func redo() {
        finishPendingChange()
        guard let snapshot = redoStack.last else {
            return
        }

        let current = currentState
        guard restore(snapshot) else {
            return
        }
        redoStack.removeLast()
        undoStack.append(current)
        disarmDiscard()
    }

    // MARK: - 回転

    /// 画像を 90 度回す。注釈も画像と一緒に回し、1回の取り消し単位にする
    func rotate(_ direction: ImageRotationDirection) {
        finishPendingChange()
        let turns = (quarterTurns + direction.quarterTurns) % 4
        guard let rotatedImage = makeRotatedImage(originalImage, turns) else {
            NSLog("FloatPeek: failed to rotate the image.")
            return
        }

        let oldMetrics = metrics
        let newMetrics = AnnotationMetrics(
            imageSize: CGSize(width: rotatedImage.width, height: rotatedImage.height),
            pixelsPerPoint: oldMetrics.pixelsPerPoint
        )
        let rotatedAnnotations = annotations.map {
            Self.rotated($0, direction: direction, from: oldMetrics, to: newMetrics)
        }
        performChange {
            setImage(rotatedImage, quarterTurns: turns)
            annotations = rotatedAnnotations
        }
    }

    func showStatus(_ message: String, duration: Double = 2) {
        statusClearTask?.cancel()
        disarmDiscard()
        statusMessage = message
        statusClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else {
                return
            }
            self?.statusMessage = nil
            self?.disarmDiscard()
        }
    }

    // MARK: - 内部処理

    private func applyStyleToSelection(_ transform: (inout Annotation) -> Void) {
        guard let selectedID, annotation(withID: selectedID) != nil else {
            return
        }

        performChange {
            update(selectedID, transform)
            // 太さを変えると文字の幅が変わり、画像の端でずらす量も変わる
            normalizePosition(of: selectedID)
        }
    }

    /// 番号を消したとき、残りを番号順に 1 から振り直す
    private func renumberBadges() {
        let badgeIDs = annotations
            .filter { $0.kind == .badge }
            .sorted { ($0.number ?? 0) < ($1.number ?? 0) }
            .map(\.id)
        for (index, id) in badgeIDs.enumerated() {
            update(id) { $0.number = index + 1 }
        }
    }

    /// 取り消し・やり直しの前に、進行中の変更を確定する。空のまま入力中だった注釈は残さない
    private func finishPendingChange() {
        if let editingTextID,
           annotation(withID: editingTextID)?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
            discardWithinChange(editingTextID)
        }
        editingTextID = nil
        endChange()
    }

    /// 状態を戻す。画像を回し直せなかったときは何も変えずに false を返す
    private func restore(_ snapshot: EditorState) -> Bool {
        if snapshot.quarterTurns != quarterTurns {
            guard let restoredImage = makeRotatedImage(originalImage, snapshot.quarterTurns) else {
                NSLog("FloatPeek: failed to rotate the image.")
                return false
            }
            setImage(restoredImage, quarterTurns: snapshot.quarterTurns)
        }
        annotations = snapshot.annotations
        if let selectedID, annotation(withID: selectedID) == nil {
            self.selectedID = nil
        }
        return true
    }

    private func setImage(_ newImage: CGImage, quarterTurns turns: Int) {
        metrics = AnnotationMetrics(
            imageSize: CGSize(width: newImage.width, height: newImage.height),
            pixelsPerPoint: metrics.pixelsPerPoint
        )
        quarterTurns = turns
        image = newImage
    }

    /// 画像を 90 度回したときの注釈。テキストは横書きのまま、枠の中心を回した位置へ置く
    private static func rotated(
        _ annotation: Annotation,
        direction: ImageRotationDirection,
        from oldMetrics: AnnotationMetrics,
        to newMetrics: AnnotationMetrics
    ) -> Annotation {
        let imageSize = oldMetrics.imageSize
        var copy = annotation
        switch annotation.kind {
        case .text:
            let frame = AnnotationLayout.textFrame(for: annotation, metrics: oldMetrics)
            let center = direction.rotated(frame.center, in: imageSize)
            let start = CGPoint(x: center.x - frame.width / 2, y: center.y - frame.height / 2)
            copy = annotation.translated(by: CGVector(dx: start.x - annotation.start.x, dy: start.y - annotation.start.y))
        case .rectangle, .filledRectangle, .arrow, .callout, .badge:
            copy.start = direction.rotated(annotation.start, in: imageSize)
            copy.end = direction.rotated(annotation.end, in: imageSize)
        }
        // 縦横が入れ替わって画像の端からはみ出す分を内側へ寄せ、その位置を座標へ書き戻す
        return AnnotationLayout.normalized(copy, metrics: newMetrics)
    }

    /// 元の画像を時計回りに 90 度 × `quarterTurns` 回した画像を作る
    nonisolated static func rotatedImage(_ image: CGImage, quarterTurns: Int) -> CGImage? {
        let turns = ((quarterTurns % 4) + 4) % 4
        guard turns != 0 else {
            return image
        }

        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let swapsSides = turns % 2 == 1
        guard let context = AnnotatedImageExporter.makeContext(
            width: swapsSides ? image.height : image.width,
            height: swapsSides ? image.width : image.height,
            matching: image
        ) else {
            return nil
        }

        // CGContext は左下原点・y 上向き。見た目で時計回りに回すよう、各向きの変換を当てる
        let transform: CGAffineTransform
        switch turns {
        case 1:
            transform = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: width)
        case 2:
            transform = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: width, ty: height)
        default:
            transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0)
        }
        context.interpolationQuality = .none
        context.concatenate(transform)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// 画像の DPI を読む。Retina のスクショは 144 になる。情報がなければ nil
    nonisolated static func loadDPI(at url: URL) -> CGFloat? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let dpi = properties[kCGImagePropertyDPIWidth] as? NSNumber else {
            return nil
        }
        return CGFloat(dpi.doubleValue)
    }

    nonisolated static func loadImage(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            return nil
        }

        // サムネイル API で EXIF の向きを反映しつつ、元の解像度のまま読み込む
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

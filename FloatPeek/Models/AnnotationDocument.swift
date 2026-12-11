import Combine
import CoreGraphics
import Foundation
import ImageIO

/// エディタで開いている1枚の画像と注釈の状態
@MainActor
final class AnnotationDocument: ObservableObject {
    let sourceURL: URL
    let image: CGImage
    let metrics: AnnotationMetrics
    /// 元画像の DPI。書き出しでも同じ値を書き込み、貼り付け先での大きさを保つ
    let sourceDPI: CGFloat?
    /// ⌘S の保存方法。撮影直後の画像は元ファイルを上書きする
    let saveMode: ImageEditorSaveMode

    @Published private(set) var annotations: [Annotation] = []
    @Published var selectedID: Annotation.ID?
    @Published var tool: AnnotationTool = .rectangle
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

    private var undoStack: [[Annotation]] = []
    private var redoStack: [[Annotation]] = []
    private var pendingSnapshot: [Annotation]?
    private var statusClearTask: Task<Void, Never>?
    /// 最後にコピーまたは保存したときの注釈
    private var exportedAnnotations: [Annotation] = []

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

    /// 最後のコピー・保存より後に注釈が変わっているか
    var hasUnexportedChanges: Bool {
        annotations != exportedAnnotations
    }

    func markExported() {
        exportedAnnotations = annotations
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
            pendingSnapshot = annotations
        }
    }

    func endChange() {
        guard let snapshot = pendingSnapshot else {
            return
        }

        pendingSnapshot = nil
        guard snapshot != annotations else {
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
        if usesFillColor {
            fillColor = color
        } else {
            strokeColor = color
            onStyleChange?(strokeColor, strokeWidth)
        }
        applyStyleToSelection { $0.color = color }
    }

    func setStrokeWidth(_ strokeWidth: AnnotationStrokeWidth) {
        self.strokeWidth = strokeWidth
        onStyleChange?(strokeColor, strokeWidth)
        applyStyleToSelection { $0.strokeWidth = strokeWidth }
    }

    func undo() {
        finishPendingChange()
        guard let snapshot = undoStack.popLast() else {
            return
        }

        redoStack.append(annotations)
        restore(snapshot)
        disarmDiscard()
    }

    func redo() {
        finishPendingChange()
        guard let snapshot = redoStack.popLast() else {
            return
        }

        undoStack.append(annotations)
        restore(snapshot)
        disarmDiscard()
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

    private func restore(_ snapshot: [Annotation]) {
        annotations = snapshot
        if let selectedID, annotation(withID: selectedID) == nil {
            self.selectedID = nil
        }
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

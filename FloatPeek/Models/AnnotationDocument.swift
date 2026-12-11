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

    @Published private(set) var annotations: [Annotation] = []
    @Published var selectedID: Annotation.ID?
    @Published var tool: AnnotationTool = .rectangle
    @Published private(set) var color: AnnotationColor = .red
    @Published private(set) var strokeWidth: AnnotationStrokeWidth = .medium
    @Published var editingTextID: Annotation.ID?
    @Published private(set) var statusMessage: String?

    /// この編集中に ⌘S で作ったファイル。2回目以降の保存はここへ上書きする
    var savedCopyURL: URL?

    private var undoStack: [[Annotation]] = []
    private var redoStack: [[Annotation]] = []
    private var pendingSnapshot: [Annotation]?
    private var statusClearTask: Task<Void, Never>?

    init(sourceURL: URL, image: CGImage, pixelsPerPoint: CGFloat = 1) {
        self.sourceURL = sourceURL
        self.image = image
        self.metrics = AnnotationMetrics(
            imageSize: CGSize(width: image.width, height: image.height),
            pixelsPerPoint: pixelsPerPoint
        )
    }

    /// 画像ファイルを向き情報を反映して読み込む
    convenience init?(contentsOf url: URL) {
        guard let image = Self.loadImage(at: url) else {
            return nil
        }
        self.init(
            sourceURL: url,
            image: image,
            pixelsPerPoint: AnnotationMetrics.pixelsPerPoint(dpi: Self.loadDPI(at: url))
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
            annotations.removeAll { $0.id == id }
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
        self.color = color
        applyStyleToSelection { $0.color = color }
    }

    func setStrokeWidth(_ strokeWidth: AnnotationStrokeWidth) {
        self.strokeWidth = strokeWidth
        applyStyleToSelection { $0.strokeWidth = strokeWidth }
    }

    func undo() {
        finishPendingChange()
        guard let snapshot = undoStack.popLast() else {
            return
        }

        redoStack.append(annotations)
        restore(snapshot)
    }

    func redo() {
        finishPendingChange()
        guard let snapshot = redoStack.popLast() else {
            return
        }

        undoStack.append(annotations)
        restore(snapshot)
    }

    func showStatus(_ message: String) {
        statusClearTask?.cancel()
        statusMessage = message
        statusClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else {
                return
            }
            self?.statusMessage = nil
        }
    }

    // MARK: - 内部処理

    private func applyStyleToSelection(_ transform: (inout Annotation) -> Void) {
        guard let selectedID, annotation(withID: selectedID) != nil else {
            return
        }

        performChange {
            update(selectedID, transform)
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

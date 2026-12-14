import CoreGraphics
import Foundation

enum AnnotationTool: String, CaseIterable, Identifiable {
    case select
    case rectangle
    case fill
    case arrow
    case text
    case callout
    case badge

    var id: Self {
        self
    }

    /// エディタ上で切り替えに使う1文字キー
    var shortcutKey: String {
        switch self {
        case .select: "V"
        case .rectangle: "R"
        case .fill: "F"
        case .arrow: "A"
        case .text: "T"
        case .callout: "B"
        case .badge: "N"
        }
    }

    var symbolName: String {
        switch self {
        case .select: "cursorarrow"
        case .rectangle: "rectangle"
        case .fill: "rectangle.fill"
        case .arrow: "arrow.up.right"
        case .text: "textformat"
        case .callout: "bubble.left"
        case .badge: "1.circle.fill"
        }
    }

    var titleKey: String {
        switch self {
        case .select: "Select"
        case .rectangle: "Rectangle"
        case .fill: "Filled Rectangle"
        case .arrow: "Arrow"
        case .text: "Text"
        case .callout: "Callout"
        case .badge: "Number"
        }
    }

    var annotationKind: AnnotationKind? {
        switch self {
        case .select: nil
        case .rectangle: .rectangle
        case .fill: .filledRectangle
        case .arrow: .arrow
        case .text: .text
        case .callout: .callout
        case .badge: .badge
        }
    }

    static func tool(forShortcutKey key: String) -> AnnotationTool? {
        allCases.first { $0.shortcutKey.caseInsensitiveCompare(key) == .orderedSame }
    }
}

enum AnnotationKind: Equatable {
    case rectangle
    /// 秘密の情報を隠すための不透明な塗りつぶし
    case filledRectangle
    case arrow
    case text
    case callout
    /// クリックした順に振る番号
    case badge

    var hasText: Bool {
        self == .text || self == .callout
    }
}

enum AnnotationColor: Int, CaseIterable, Identifiable {
    case red
    case yellow
    case blue
    case green
    case black

    var id: Self {
        self
    }

    var components: (red: CGFloat, green: CGFloat, blue: CGFloat) {
        switch self {
        case .red: (0.93, 0.16, 0.16)
        case .yellow: (1.0, 0.8, 0.0)
        case .blue: (0.1, 0.45, 0.95)
        case .green: (0.15, 0.7, 0.3)
        case .black: (0.1, 0.1, 0.1)
        }
    }

    var cgColor: CGColor {
        let components = components
        return CGColor(srgbRed: components.red, green: components.green, blue: components.blue, alpha: 1)
    }

    /// 白い吹き出しの中で読みやすい文字色
    var calloutTextColor: CGColor {
        self == .yellow ? AnnotationColor.black.cgColor : cgColor
    }

    /// 文字の縁取り色。明るい黄色だけは暗い縁取りにする
    var textOutlineColor: CGColor {
        self == .yellow
            ? CGColor(srgbRed: 0.1, green: 0.1, blue: 0.1, alpha: 1)
            : CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    }

    var titleKey: String {
        switch self {
        case .red: "Red"
        case .yellow: "Yellow"
        case .blue: "Blue"
        case .green: "Green"
        case .black: "Black"
        }
    }

    /// 番号の数字の色。明るい黄色だけは黒にする
    var badgeTextColor: CGColor {
        self == .yellow
            ? AnnotationColor.black.cgColor
            : CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    }

    /// 色切り替えの数字キー（1〜5）
    var shortcutKey: String {
        String(rawValue + 1)
    }

    static func color(forShortcutKey key: String) -> AnnotationColor? {
        guard let number = Int(key) else {
            return nil
        }
        return AnnotationColor(rawValue: number - 1)
    }
}

enum AnnotationStrokeWidth: Int, CaseIterable, Identifiable {
    case thin
    case medium
    case thick

    var id: Self {
        self
    }

    var scale: CGFloat {
        switch self {
        case .thin: 0.6
        case .medium: 1
        case .thick: 1.7
        }
    }

    var titleKey: String {
        switch self {
        case .thin: "Thin"
        case .medium: "Medium"
        case .thick: "Thick"
        }
    }
}

/// 画像を 90 度回す向き
enum ImageRotationDirection: CaseIterable {
    case counterclockwise
    case clockwise

    /// 時計回りに数えた 90 度の回数
    var quarterTurns: Int {
        switch self {
        case .clockwise: 1
        case .counterclockwise: 3
        }
    }

    var symbolName: String {
        switch self {
        case .counterclockwise: "rotate.left"
        case .clockwise: "rotate.right"
        }
    }

    var titleKey: String {
        switch self {
        case .counterclockwise: "Rotate Left"
        case .clockwise: "Rotate Right"
        }
    }

    /// プレビューと同じ ⌘L / ⌘R
    var shortcutLabel: String {
        switch self {
        case .counterclockwise: "⌘L"
        case .clockwise: "⌘R"
        }
    }

    /// 回す前の画像（大きさ `imageSize`、左上原点）の点が、回した後の画像でどこへ移るか
    func rotated(_ point: CGPoint, in imageSize: CGSize) -> CGPoint {
        switch self {
        case .clockwise:
            CGPoint(x: imageSize.height - point.y, y: point.x)
        case .counterclockwise:
            CGPoint(x: point.y, y: imageSize.width - point.x)
        }
    }
}

/// 画像のピクセル座標（左上原点）で表す注釈
struct Annotation: Identifiable, Equatable {
    let id: UUID
    var kind: AnnotationKind
    /// 四角・矢印の始点、テキストの左上、吹き出しが指す先、番号の中心
    var start: CGPoint
    /// 四角の対角、矢印の先端、吹き出し本体の中心。番号では `start` と同じ
    var end: CGPoint
    var color: AnnotationColor
    var strokeWidth: AnnotationStrokeWidth
    var text: String
    /// 番号（`.badge` のときだけ使う）
    var number: Int?

    init(
        id: UUID = UUID(),
        kind: AnnotationKind,
        start: CGPoint,
        end: CGPoint,
        color: AnnotationColor,
        strokeWidth: AnnotationStrokeWidth,
        text: String = "",
        number: Int? = nil
    ) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.color = color
        self.strokeWidth = strokeWidth
        self.text = text
        self.number = number
    }

    func translated(by delta: CGVector) -> Annotation {
        var copy = self
        copy.start = CGPoint(x: start.x + delta.dx, y: start.y + delta.dy)
        copy.end = CGPoint(x: end.x + delta.dx, y: end.y + delta.dy)
        return copy
    }
}

/// 画像サイズに応じた線幅や文字サイズ。Retina のスクショでも線が細くなりすぎないようにする
struct AnnotationMetrics: Equatable {
    let imageSize: CGSize
    /// 画像の 1 ポイントあたりのピクセル数。Retina のスクショ（144dpi）なら 2
    let pixelsPerPoint: CGFloat

    init(imageSize: CGSize, pixelsPerPoint: CGFloat = 1) {
        self.imageSize = imageSize
        self.pixelsPerPoint = pixelsPerPoint.isFinite ? min(max(pixelsPerPoint, 1), 2) : 1
    }

    /// DPI 情報から 1 ポイントあたりのピクセル数を求める。
    /// Retina のスクショ（144dpi）だけを 2 とし、写真やスキャンの 300dpi などは 1 として扱う。
    /// DPI をそのまま使うと、高 DPI の画像で文字や線が大きくなりすぎるため
    static func pixelsPerPoint(dpi: CGFloat?) -> CGFloat {
        guard let dpi, dpi.isFinite, abs(dpi - 144) < 1.5 else {
            return 1
        }
        return 2
    }

    private var shortSide: CGFloat {
        min(imageSize.width, imageSize.height)
    }

    private var longSide: CGFloat {
        max(imageSize.width, imageSize.height)
    }

    private var baseUnit: CGFloat {
        max(2 * pixelsPerPoint, shortSide / 220)
    }

    func lineWidth(for strokeWidth: AnnotationStrokeWidth) -> CGFloat {
        baseUnit * strokeWidth.scale
    }

    func fontSize(for strokeWidth: AnnotationStrokeWidth) -> CGFloat {
        // 画面上で 16pt 以上、縦長の画像では長辺にも合わせ、画面の UI 文字より目立たせる。
        // 極端に横長の画像や小さな切り抜きでは、文字が画像を覆わないよう短辺で上限を決める
        let preferred = max(
            16 * pixelsPerPoint,
            baseUnit * 6.5,
            min(longSide / 50, shortSide / 10)
        )
        let upperLimit = max(14, shortSide / 3)
        return min(preferred, upperLimit) * (0.75 + strokeWidth.scale * 0.25)
    }

    /// 番号の円の半径
    func badgeRadius(for strokeWidth: AnnotationStrokeWidth) -> CGFloat {
        fontSize(for: strokeWidth) * 0.8
    }
}

enum AnnotationGeometry {
    static func distance(from point: CGPoint, toSegmentFrom a: CGPoint, to b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else {
            return hypot(point.x - a.x, point.y - a.y)
        }

        let t = max(0, min(1, ((point.x - a.x) * dx + (point.y - a.y) * dy) / lengthSquared))
        let projection = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
        return hypot(point.x - projection.x, point.y - projection.y)
    }

    static func rect(from start: CGPoint, to end: CGPoint) -> CGRect {
        CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
    }

    /// 表示領域に画像をアスペクト比を保って収めたときの矩形
    static func fittedRect(imageSize: CGSize, in bounds: CGRect, padding: CGFloat) -> CGRect {
        let available = bounds.insetBy(dx: padding, dy: padding)
        guard imageSize.width > 0, imageSize.height > 0,
              available.width > 0, available.height > 0 else {
            return .zero
        }

        let scale = min(available.width / imageSize.width, available.height / imageSize.height, 1)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(
            x: available.midX - size.width / 2,
            y: available.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    /// 最前面から順に当たり判定し、最初に当たった注釈を返す
    static func hitTest(
        _ point: CGPoint,
        annotations: [Annotation],
        metrics: AnnotationMetrics,
        tolerance: CGFloat
    ) -> Annotation? {
        annotations.reversed().first { annotation in
            contains(point, annotation: annotation, metrics: metrics, tolerance: tolerance)
        }
    }

    static func contains(
        _ point: CGPoint,
        annotation: Annotation,
        metrics: AnnotationMetrics,
        tolerance: CGFloat
    ) -> Bool {
        let lineWidth = metrics.lineWidth(for: annotation.strokeWidth)
        let reach = tolerance + lineWidth / 2

        switch annotation.kind {
        case .filledRectangle:
            return rect(from: annotation.start, to: annotation.end)
                .insetBy(dx: -reach, dy: -reach)
                .contains(point)
        case .badge:
            let frame = AnnotationLayout.badgeFrame(for: annotation, metrics: metrics)
            return hypot(point.x - frame.midX, point.y - frame.midY) <= frame.width / 2 + tolerance
        case .rectangle:
            // 枠線付近だけを対象にし、内側では新しい図形を描けるようにする
            let rect = rect(from: annotation.start, to: annotation.end)
            let outer = rect.insetBy(dx: -reach, dy: -reach)
            let inner = rect.insetBy(dx: reach, dy: reach)
            return outer.contains(point) && !(inner.width > 0 && inner.height > 0 && inner.contains(point))
        case .arrow:
            return distance(from: point, toSegmentFrom: annotation.start, to: annotation.end) <= reach
        case .text:
            return AnnotationLayout.textFrame(for: annotation, metrics: metrics)
                .insetBy(dx: -tolerance, dy: -tolerance)
                .contains(point)
        case .callout:
            let layout = AnnotationLayout.callout(for: annotation, metrics: metrics)
            if layout.body.insetBy(dx: -tolerance, dy: -tolerance).contains(point) {
                return true
            }
            guard let tailTip = layout.tailTip else {
                return false
            }
            return distance(from: point, toSegmentFrom: tailTip, to: layout.body.center) <= reach
        }
    }
}

/// 選択中の注釈で、ドラッグして位置を変えられる点
enum AnnotationHandle: Equatable {
    /// 矢印の根元、吹き出しのしっぽの先、四角の `start` 側の角
    case start
    /// 矢印の先端、四角の `end` 側の角
    case end
    /// 四角の残りの角（x は `start`、y は `end`）
    case startXEndY
    /// 四角の残りの角（x は `end`、y は `start`）
    case endXStartY
}

extension AnnotationGeometry {
    /// 注釈に表示するハンドルと、その位置（画像座標）
    static func handles(
        for annotation: Annotation,
        metrics: AnnotationMetrics
    ) -> [(handle: AnnotationHandle, point: CGPoint)] {
        switch annotation.kind {
        case .arrow:
            return [(.start, annotation.start), (.end, annotation.end)]
        case .callout:
            // しっぽがない吹き出しでは、本体の下辺中央からしっぽを引き出せるようにする
            let layout = AnnotationLayout.callout(for: annotation, metrics: metrics)
            let point = layout.tailTip ?? CGPoint(x: layout.body.midX, y: layout.body.maxY)
            return [(.start, point)]
        case .rectangle, .filledRectangle:
            let start = annotation.start
            let end = annotation.end
            return [
                (.start, start),
                (.endXStartY, CGPoint(x: end.x, y: start.y)),
                (.end, end),
                (.startXEndY, CGPoint(x: start.x, y: end.y))
            ]
        case .text, .badge:
            return []
        }
    }

    /// 指定した点に最も近いハンドルを返す。radius より遠ければ nil
    static func handle(
        at point: CGPoint,
        of annotation: Annotation,
        metrics: AnnotationMetrics,
        radius: CGFloat
    ) -> AnnotationHandle? {
        handles(for: annotation, metrics: metrics)
            .map { (handle: $0.handle, distance: hypot(point.x - $0.point.x, point.y - $0.point.y)) }
            .filter { $0.distance <= radius }
            .min { $0.distance < $1.distance }?
            .handle
    }
}

extension Annotation {
    /// ハンドルを指定した位置へ動かした注釈を返す
    func movingHandle(_ handle: AnnotationHandle, to point: CGPoint) -> Annotation {
        var copy = self
        switch handle {
        case .start:
            copy.start = point
        case .end:
            copy.end = point
        case .startXEndY:
            copy.start.x = point.x
            copy.end.y = point.y
        case .endXStartY:
            copy.end.x = point.x
            copy.start.y = point.y
        }
        return copy
    }
}

extension CGRect {
    var center: CGPoint {
        CGPoint(x: midX, y: midY)
    }
}

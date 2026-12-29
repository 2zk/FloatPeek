import AppKit
import CoreGraphics

/// テキストと吹き出しの配置計算。描画と当たり判定で同じ結果を使う
enum AnnotationLayout {
    struct Callout: Equatable {
        let body: CGRect
        let textFrame: CGRect
        /// 吹き出しが指す先。本体と重なる場合はしっぽを描かない
        let tailTip: CGPoint?
    }

    static func font(for annotation: Annotation, metrics: AnnotationMetrics) -> NSFont {
        NSFont.systemFont(ofSize: metrics.fontSize(for: annotation.strokeWidth), weight: .bold)
    }

    static func textSize(for annotation: Annotation, metrics: AnnotationMetrics) -> CGSize {
        let font = font(for: annotation, metrics: metrics)
        // 入力前でも入力欄を置けるよう、空文字は最小幅で扱う
        let measuredText = annotation.text.isEmpty ? "M" : annotation.text
        let bounds = (measuredText as NSString).boundingRect(
            with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        let minimumWidth = annotation.text.isEmpty ? font.pointSize * 2 : 0
        return CGSize(width: ceil(max(bounds.width, minimumWidth)), height: ceil(bounds.height))
    }

    static func textFrame(for annotation: Annotation, metrics: AnnotationMetrics) -> CGRect {
        let frame = CGRect(origin: annotation.start, size: textSize(for: annotation, metrics: metrics))
        // 縁取りが切れないよう、線幅ぶん内側に収める
        return keepingInsideImage(frame, metrics: metrics, margin: metrics.lineWidth(for: annotation.strokeWidth))
    }

    static func callout(for annotation: Annotation, metrics: AnnotationMetrics) -> Callout {
        let textSize = textSize(for: annotation, metrics: metrics)
        let fontSize = metrics.fontSize(for: annotation.strokeWidth)
        let horizontalPadding = fontSize * 0.6
        let verticalPadding = fontSize * 0.4
        let bodySize = CGSize(
            width: textSize.width + horizontalPadding * 2,
            height: textSize.height + verticalPadding * 2
        )
        let lineWidth = metrics.lineWidth(for: annotation.strokeWidth)
        // 画像の端の近くでも本体が切れないよう、はみ出す分だけ内側へずらす
        let body = keepingInsideImage(
            CGRect(
                x: annotation.end.x - bodySize.width / 2,
                y: annotation.end.y - bodySize.height / 2,
                width: bodySize.width,
                height: bodySize.height
            ),
            metrics: metrics,
            margin: lineWidth
        )
        let textFrame = CGRect(
            x: body.minX + horizontalPadding,
            y: body.minY + verticalPadding,
            width: textSize.width,
            height: textSize.height
        )
        let tailTip = body.insetBy(dx: -lineWidth * 3, dy: -lineWidth * 3).contains(annotation.start)
            ? nil
            : annotation.start
        return Callout(body: body, textFrame: textFrame, tailTip: tailTip)
    }

    /// 番号の円を囲む矩形。画像の端でも円が切れないよう内側へずらす
    static func badgeFrame(for annotation: Annotation, metrics: AnnotationMetrics) -> CGRect {
        let radius = metrics.badgeRadius(for: annotation.strokeWidth)
        let frame = CGRect(
            x: annotation.start.x - radius,
            y: annotation.start.y - radius,
            width: radius * 2,
            height: radius * 2
        )
        return keepingInsideImage(frame, metrics: metrics, margin: metrics.lineWidth(for: annotation.strokeWidth))
    }

    /// 画像内へずらして描いた位置を注釈の座標へ書き戻す。
    /// 表示位置と保存している座標がずれたままだと、ドラッグしてもしばらく動かないため
    static func normalized(_ annotation: Annotation, metrics: AnnotationMetrics) -> Annotation {
        let delta: CGVector
        switch annotation.kind {
        case .text:
            let origin = textFrame(for: annotation, metrics: metrics).origin
            delta = CGVector(dx: origin.x - annotation.start.x, dy: origin.y - annotation.start.y)
            return annotation.translated(by: delta)
        case .callout:
            // しっぽの先は動かさず、本体の中心だけを表示位置へそろえる
            let center = callout(for: annotation, metrics: metrics).body.center
            var copy = annotation
            copy.end = center
            return copy
        case .badge:
            let center = badgeFrame(for: annotation, metrics: metrics).center
            var copy = annotation
            copy.start = center
            copy.end = center
            return copy
        case .rectangle, .filledRectangle, .arrow:
            return annotation
        }
    }

    /// 矩形が画像（周囲 margin を除く）からはみ出す場合に、はみ出す分だけ内側へずらす。
    /// 画像より大きい場合は左上をそろえる
    static func keepingInsideImage(_ rect: CGRect, metrics: AnnotationMetrics, margin: CGFloat) -> CGRect {
        let imageSize = metrics.imageSize
        guard imageSize.width > 0, imageSize.height > 0 else {
            return rect
        }

        let area = CGRect(origin: .zero, size: imageSize).insetBy(
            dx: min(margin, imageSize.width / 2),
            dy: min(margin, imageSize.height / 2)
        )
        var result = rect
        result.origin.x = max(area.minX, min(rect.minX, area.maxX - rect.width))
        result.origin.y = max(area.minY, min(rect.minY, area.maxY - rect.height))
        return result
    }

    /// 選択枠を描くための外接矩形
    static func bounds(for annotation: Annotation, metrics: AnnotationMetrics) -> CGRect {
        let lineWidth = metrics.lineWidth(for: annotation.strokeWidth)
        switch annotation.kind {
        case .rectangle, .filledRectangle, .arrow:
            return AnnotationGeometry.rect(from: annotation.start, to: annotation.end)
                .insetBy(dx: -lineWidth * 2, dy: -lineWidth * 2)
        case .badge:
            return badgeFrame(for: annotation, metrics: metrics)
                .insetBy(dx: -lineWidth, dy: -lineWidth)
        case .text:
            return textFrame(for: annotation, metrics: metrics)
                .insetBy(dx: -lineWidth, dy: -lineWidth)
        case .callout:
            let layout = callout(for: annotation, metrics: metrics)
            var rect = layout.body
            if let tailTip = layout.tailTip {
                rect = rect.union(CGRect(origin: tailTip, size: .zero))
            }
            return rect.insetBy(dx: -lineWidth, dy: -lineWidth)
        }
    }
}

/// 画像と注釈を描画する。
/// コンテキストは画像のピクセル座標・左上原点（y が下向き）になっている前提で、
/// `NSGraphicsContext.current` も同じコンテキストを flipped で指していること
enum AnnotationRenderer {
    static func draw(
        image: CGImage?,
        annotations: [Annotation],
        metrics: AnnotationMetrics,
        hidingTextOf hiddenTextID: UUID? = nil,
        in context: CGContext
    ) {
        if let image {
            drawImage(image, size: metrics.imageSize, in: context)
        }

        for annotation in annotations {
            draw(
                annotation,
                metrics: metrics,
                drawsText: annotation.id != hiddenTextID,
                in: context
            )
        }
    }

    static func drawSelection(
        of annotation: Annotation,
        metrics: AnnotationMetrics,
        viewScale: CGFloat,
        in context: CGContext
    ) {
        let rect = AnnotationLayout.bounds(for: annotation, metrics: metrics)
        context.saveGState()
        context.setStrokeColor(CGColor(srgbRed: 0.1, green: 0.5, blue: 1, alpha: 0.9))
        context.setLineWidth(1.5 / viewScale)
        context.setLineDash(phase: 0, lengths: [5 / viewScale, 3 / viewScale])
        context.stroke(rect)
        context.restoreGState()

        drawHandles(of: annotation, metrics: metrics, viewScale: viewScale, in: context)
    }

    /// 選択中の注釈の先端や角に、ドラッグできることを示す丸を描く（画面表示のみ）
    static let handleRadius: CGFloat = 5

    private static func drawHandles(
        of annotation: Annotation,
        metrics: AnnotationMetrics,
        viewScale: CGFloat,
        in context: CGContext
    ) {
        let radius = handleRadius / viewScale
        context.saveGState()
        context.setLineWidth(1.5 / viewScale)
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.setStrokeColor(CGColor(srgbRed: 0.1, green: 0.5, blue: 1, alpha: 1))
        for (_, point) in AnnotationGeometry.handles(for: annotation, metrics: metrics) {
            let rect = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
            context.fillEllipse(in: rect)
            context.strokeEllipse(in: rect)
        }
        context.restoreGState()
    }

    private static func drawImage(_ image: CGImage, size: CGSize, in context: CGContext) {
        // y が下向きのコンテキストに CGImage を上下反転せずに描く
        context.saveGState()
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: size))
        context.restoreGState()
    }

    private static func draw(
        _ annotation: Annotation,
        metrics: AnnotationMetrics,
        drawsText: Bool,
        in context: CGContext
    ) {
        let lineWidth = metrics.lineWidth(for: annotation.strokeWidth)
        context.saveGState()
        defer { context.restoreGState() }

        // 背景が明るくても暗くても見えるよう、薄い影を付ける
        context.setShadow(
            offset: .zero,
            blur: lineWidth * 1.2,
            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.35)
        )
        context.setLineWidth(lineWidth)
        context.setStrokeColor(annotation.color.cgColor)
        context.setFillColor(annotation.color.cgColor)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        switch annotation.kind {
        case .rectangle:
            let rect = AnnotationGeometry.rect(from: annotation.start, to: annotation.end)
            let path = CGPath(
                roundedRect: rect,
                cornerWidth: min(lineWidth, rect.width / 2),
                cornerHeight: min(lineWidth, rect.height / 2),
                transform: nil
            )
            context.addPath(path)
            context.strokePath()
        case .filledRectangle:
            // 下の内容が透けたり影でにじんだりしないよう、不透明な単色で塗る
            context.setShadow(offset: .zero, blur: 0, color: nil)
            context.fill(AnnotationGeometry.rect(from: annotation.start, to: annotation.end))
        case .badge:
            drawBadge(annotation, metrics: metrics, lineWidth: lineWidth, in: context)
        case .arrow:
            drawArrow(from: annotation.start, to: annotation.end, lineWidth: lineWidth, in: context)
        case .text:
            guard drawsText else {
                return
            }
            context.setShadow(offset: .zero, blur: 0, color: nil)
            drawOutlinedText(
                annotation.text,
                at: AnnotationLayout.textFrame(for: annotation, metrics: metrics).origin,
                font: AnnotationLayout.font(for: annotation, metrics: metrics),
                fillColor: annotation.color.cgColor,
                outlineColor: annotation.color.textOutlineColor,
                outlineWidth: lineWidth * 1.2
            )
        case .callout:
            let layout = AnnotationLayout.callout(for: annotation, metrics: metrics)
            let path = calloutPath(layout: layout, lineWidth: lineWidth)
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.addPath(path)
            context.fillPath()
            context.setShadow(offset: .zero, blur: 0, color: nil)
            context.addPath(path)
            context.strokePath()

            guard drawsText else {
                return
            }
            drawText(
                annotation.text,
                at: layout.textFrame.origin,
                font: AnnotationLayout.font(for: annotation, metrics: metrics),
                color: annotation.color.calloutTextColor
            )
        }
    }

    private static func drawBadge(
        _ annotation: Annotation,
        metrics: AnnotationMetrics,
        lineWidth: CGFloat,
        in context: CGContext
    ) {
        let frame = AnnotationLayout.badgeFrame(for: annotation, metrics: metrics)
        context.fillEllipse(in: frame)

        // 背景と同じ色でも円の形が分かるよう、白い細い輪郭を付ける
        context.setShadow(offset: .zero, blur: 0, color: nil)
        context.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.setLineWidth(max(lineWidth * 0.5, 1))
        context.strokeEllipse(in: frame)

        guard let number = annotation.number else {
            return
        }
        let text = String(number)
        let radius = frame.width / 2
        let font = NSFont.monospacedDigitSystemFont(
            ofSize: radius * (text.count > 1 ? 0.8 : 1.1),
            weight: .bold
        )
        let attributed = NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: NSColor(cgColor: annotation.color.badgeTextColor) ?? .white
            ]
        )
        let size = attributed.size()
        // 行の高さではなく字形の高さで中央に置き、数字が上下にずれないようにする
        let glyphHeight = font.capHeight
        let origin = CGPoint(
            x: frame.midX - size.width / 2,
            y: frame.midY - glyphHeight / 2 - (font.ascender - font.capHeight)
        )
        attributed.draw(at: origin)
    }

    private static func drawArrow(
        from start: CGPoint,
        to end: CGPoint,
        lineWidth: CGFloat,
        in context: CGContext
    ) {
        let length = hypot(end.x - start.x, end.y - start.y)
        guard length > 0 else {
            return
        }

        let angle = atan2(end.y - start.y, end.x - start.x)
        let headLength = min(lineWidth * 5, length * 0.6)
        let headAngle = CGFloat.pi / 7
        let left = CGPoint(
            x: end.x - headLength * cos(angle - headAngle),
            y: end.y - headLength * sin(angle - headAngle)
        )
        let right = CGPoint(
            x: end.x - headLength * cos(angle + headAngle),
            y: end.y - headLength * sin(angle + headAngle)
        )
        // 線は矢頭の付け根で止め、先端が丸く太らないようにする
        let shaftEnd = CGPoint(
            x: end.x - headLength * 0.8 * cos(angle),
            y: end.y - headLength * 0.8 * sin(angle)
        )

        let path = CGMutablePath()
        path.move(to: start)
        path.addLine(to: shaftEnd)
        context.addPath(path)
        context.strokePath()

        let head = CGMutablePath()
        head.move(to: end)
        head.addLine(to: left)
        head.addLine(to: right)
        head.closeSubpath()
        context.addPath(head)
        context.fillPath()
    }

    private static func calloutPath(layout: AnnotationLayout.Callout, lineWidth: CGFloat) -> CGPath {
        let body = layout.body
        let radius = min(body.height / 2, max(lineWidth * 3, body.height * 0.3))
        let bodyPath = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

        guard let tailTip = layout.tailTip else {
            return bodyPath
        }

        // しっぽは本体中心から指す先へ向かう細い三角形
        let center = body.center
        let angle = atan2(tailTip.y - center.y, tailTip.x - center.x)
        let halfWidth = min(body.width, body.height) * 0.22
        let perpendicular = angle + .pi / 2
        let baseA = CGPoint(
            x: center.x + halfWidth * cos(perpendicular),
            y: center.y + halfWidth * sin(perpendicular)
        )
        let baseB = CGPoint(
            x: center.x - halfWidth * cos(perpendicular),
            y: center.y - halfWidth * sin(perpendicular)
        )
        let tailPath = CGMutablePath()
        tailPath.move(to: baseA)
        tailPath.addLine(to: tailTip)
        tailPath.addLine(to: baseB)
        tailPath.closeSubpath()

        return bodyPath.union(tailPath)
    }

    private static func drawOutlinedText(
        _ text: String,
        at origin: CGPoint,
        font: NSFont,
        fillColor: CGColor,
        outlineColor: CGColor,
        outlineWidth: CGFloat
    ) {
        guard !text.isEmpty else {
            return
        }

        // 先に太い縁取りだけを描き、その上に塗りを重ねる
        let strokeWidthPercent = outlineWidth / font.pointSize * 100 * 2
        let outline = NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .strokeColor: NSColor(cgColor: outlineColor) ?? .white,
                .strokeWidth: strokeWidthPercent
            ]
        )
        outline.draw(at: origin)
        drawText(text, at: origin, font: font, color: fillColor)
    }

    private static func drawText(_ text: String, at origin: CGPoint, font: NSFont, color: CGColor) {
        guard !text.isEmpty else {
            return
        }

        NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: NSColor(cgColor: color) ?? .black
            ]
        )
        .draw(at: origin)
    }
}

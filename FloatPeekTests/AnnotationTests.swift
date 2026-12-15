import AppKit
import Carbon
import Combine
import XCTest
@testable import FloatPeek

@MainActor
final class AnnotationDocumentTests: XCTestCase {
    func testAddUndoAndRedo() {
        let document = makeDocument()
        let annotation = makeRectangle()

        document.add(annotation)
        XCTAssertEqual(document.annotations, [annotation])
        XCTAssertEqual(document.selectedID, annotation.id)
        XCTAssertTrue(document.canUndo)

        document.undo()
        XCTAssertTrue(document.annotations.isEmpty)
        XCTAssertNil(document.selectedID)
        XCTAssertTrue(document.canRedo)

        document.redo()
        XCTAssertEqual(document.annotations, [annotation])
    }

    func testDragUpdatesAreUndoneAsOneChange() {
        let document = makeDocument()
        let annotation = makeRectangle()
        document.add(annotation)

        document.beginChange()
        document.update(annotation.id) { $0 = $0.translated(by: CGVector(dx: 5, dy: 0)) }
        document.update(annotation.id) { $0 = $0.translated(by: CGVector(dx: 5, dy: 10)) }
        document.endChange()

        XCTAssertEqual(document.annotations.first?.start, CGPoint(x: 20, y: 30))
        document.undo()
        XCTAssertEqual(document.annotations.first?.start, CGPoint(x: 10, y: 20))
        document.undo()
        XCTAssertTrue(document.annotations.isEmpty)
    }

    func testUnchangedInteractionDoesNotAddUndoStep() {
        let document = makeDocument()
        document.beginChange()
        document.endChange()

        XCTAssertFalse(document.canUndo)
    }

    func testDiscardedEmptyTextLeavesNoUndoStep() {
        let document = makeDocument()
        let text = Annotation(
            kind: .text,
            start: CGPoint(x: 5, y: 5),
            end: CGPoint(x: 5, y: 5),
            color: .red,
            strokeWidth: .medium
        )

        document.appendDraft(text)
        document.discardWithinChange(text.id)
        document.endChange()

        XCTAssertTrue(document.annotations.isEmpty)
        XCTAssertFalse(document.canUndo)
    }

    func testColorChangeAppliesToSelectionAndCanBeUndone() {
        let document = makeDocument()
        let annotation = makeRectangle()
        document.add(annotation)

        document.setColor(.blue)

        XCTAssertEqual(document.color, .blue)
        XCTAssertEqual(document.annotations.first?.color, .blue)
        document.undo()
        XCTAssertEqual(document.annotations.first?.color, .red)
    }

    func testRemoveSelected() {
        let document = makeDocument()
        document.add(makeRectangle())

        XCTAssertTrue(document.removeSelected())
        XCTAssertTrue(document.annotations.isEmpty)
        XCTAssertFalse(document.removeSelected())
    }

    func testHandleDragIsUndoneAsOneChange() {
        let document = makeDocument()
        let rectangle = makeRectangle()
        document.add(rectangle)

        document.beginChange()
        document.update(rectangle.id) { $0 = $0.movingHandle(.end, to: CGPoint(x: 80, y: 80)) }
        document.update(rectangle.id) { $0 = $0.movingHandle(.end, to: CGPoint(x: 90, y: 95)) }
        document.endChange()

        XCTAssertEqual(document.annotations.first?.end, CGPoint(x: 90, y: 95))
        XCTAssertEqual(document.annotations.first?.start, CGPoint(x: 10, y: 20))
        document.undo()
        XCTAssertEqual(document.annotations.first?.end, CGPoint(x: 60, y: 70))
    }

    func testStyleChangeWhileTypingStaysInTextChange() {
        let document = makeDocument()
        let text = Annotation(kind: .text, start: CGPoint(x: 10, y: 10), end: CGPoint(x: 10, y: 10), color: .red, strokeWidth: .medium)

        document.appendDraft(text)
        document.editingTextID = text.id
        document.setColor(.blue)
        document.update(text.id) { $0.text = "Hello" }
        document.editingTextID = nil
        document.endChange()

        XCTAssertEqual(document.annotations.first?.text, "Hello")
        XCTAssertEqual(document.annotations.first?.color, .blue)
        document.undo()
        XCTAssertTrue(document.annotations.isEmpty)
        document.redo()
        XCTAssertEqual(document.annotations.first?.text, "Hello")
        XCTAssertEqual(document.annotations.first?.color, .blue)
    }

    func testUndoWhileTypingEmptyTextDoesNotLeaveInvisibleAnnotation() {
        let document = makeDocument()
        let rectangle = makeRectangle()
        document.add(rectangle)
        let text = Annotation(kind: .text, start: CGPoint(x: 100, y: 50), end: CGPoint(x: 100, y: 50), color: .red, strokeWidth: .medium)

        document.appendDraft(text)
        document.editingTextID = text.id
        document.undo()
        XCTAssertTrue(document.annotations.isEmpty)
        document.redo()

        XCTAssertEqual(document.annotations, [rectangle])
    }

    func testFinishingChangePublishesSoUndoButtonUpdates() {
        let document = makeDocument()
        let rectangle = makeRectangle()
        var changes = 0
        let subscription = document.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }

        document.add(rectangle)
        changes = 0
        document.beginChange()
        document.update(rectangle.id) { $0 = $0.translated(by: CGVector(dx: 5, dy: 0)) }
        let changesBeforeEnd = changes
        document.endChange()

        XCTAssertGreaterThan(changes, changesBeforeEnd)
        XCTAssertTrue(document.canUndo)
    }

    // MARK: - 回転

    func testRotateClockwiseSwapsSizeAndMovesAnnotations() {
        let document = makeDocument()
        document.add(makeRectangle())
        document.markExported()

        document.rotate(.clockwise)

        XCTAssertEqual(document.quarterTurns, 1)
        XCTAssertEqual(document.metrics.imageSize, CGSize(width: 100, height: 200))
        XCTAssertEqual(document.image.width, 100)
        XCTAssertEqual(document.image.height, 200)
        // 200×100 の画像を時計回りに回すと、(x, y) は (100 - y, x) へ移る
        XCTAssertEqual(document.annotations.first?.start, CGPoint(x: 80, y: 10))
        XCTAssertEqual(document.annotations.first?.end, CGPoint(x: 30, y: 60))
        XCTAssertTrue(document.hasUnexportedChanges)
    }

    func testRotateCounterclockwiseMovesAnnotations() {
        let document = makeDocument()
        document.add(makeRectangle())

        document.rotate(.counterclockwise)

        XCTAssertEqual(document.quarterTurns, 3)
        XCTAssertEqual(document.metrics.imageSize, CGSize(width: 100, height: 200))
        // 反時計回りでは、(x, y) は (y, 200 - x) へ移る
        XCTAssertEqual(document.annotations.first?.start, CGPoint(x: 20, y: 190))
        XCTAssertEqual(document.annotations.first?.end, CGPoint(x: 70, y: 140))
    }

    func testRotationIsUndoableTogetherWithAnnotations() {
        let document = makeDocument()
        let rectangle = makeRectangle()
        document.add(rectangle)
        document.markExported()

        document.rotate(.clockwise)
        document.undo()

        XCTAssertEqual(document.quarterTurns, 0)
        XCTAssertEqual(document.metrics.imageSize, CGSize(width: 200, height: 100))
        XCTAssertEqual(document.image.width, 200)
        XCTAssertEqual(document.annotations, [rectangle])
        XCTAssertFalse(document.hasUnexportedChanges)

        document.redo()
        XCTAssertEqual(document.quarterTurns, 1)
        XCTAssertEqual(document.image.width, 100)
        XCTAssertEqual(document.annotations.first?.start, CGPoint(x: 80, y: 10))
    }

    func testRotatingFourTimesReturnsToOriginal() {
        let document = makeDocument()
        let rectangle = makeRectangle()
        document.add(rectangle)

        for _ in 0..<4 {
            document.rotate(.clockwise)
        }

        XCTAssertEqual(document.quarterTurns, 0)
        XCTAssertEqual(document.metrics.imageSize, CGSize(width: 200, height: 100))
        XCTAssertEqual(document.annotations, [rectangle])
    }

    func testRotationKeepsTextHorizontalAroundRotatedCenter() throws {
        let document = makeDocument()
        let text = Annotation(
            kind: .text,
            start: CGPoint(x: 20, y: 30),
            end: CGPoint(x: 20, y: 30),
            color: .red,
            strokeWidth: .medium,
            text: "A"
        )
        document.add(text)
        let oldFrame = AnnotationLayout.textFrame(for: text, metrics: document.metrics)

        document.rotate(.clockwise)

        let rotated = try XCTUnwrap(document.annotations.first)
        let newFrame = AnnotationLayout.textFrame(for: rotated, metrics: document.metrics)
        let expectedCenter = ImageRotationDirection.clockwise.rotated(oldFrame.center, in: CGSize(width: 200, height: 100))
        XCTAssertEqual(newFrame.size, oldFrame.size)
        XCTAssertEqual(newFrame.midX, expectedCenter.x, accuracy: 0.001)
        XCTAssertEqual(newFrame.midY, expectedCenter.y, accuracy: 0.001)
        XCTAssertEqual(rotated.text, "A")
    }

    func testRotationFinishesEmptyTextInput() {
        let document = makeDocument()
        let text = Annotation(
            kind: .text,
            start: CGPoint(x: 20, y: 30),
            end: CGPoint(x: 20, y: 30),
            color: .red,
            strokeWidth: .medium
        )
        document.appendDraft(text)
        document.editingTextID = text.id

        document.rotate(.clockwise)

        XCTAssertNil(document.editingTextID)
        XCTAssertTrue(document.annotations.isEmpty)
        XCTAssertEqual(document.quarterTurns, 1)
    }

    func testRotatedImageMovesPixels() throws {
        // 左が赤、右が青の 2×1 画像
        let image = TestImages.horizontalPair()

        let clockwise = try XCTUnwrap(AnnotationDocument.rotatedImage(image, quarterTurns: 1))
        XCTAssertEqual(clockwise.width, 1)
        XCTAssertEqual(clockwise.height, 2)
        XCTAssertEqual(try TestImages.pixel(in: clockwise, x: 0, y: 0).red, 255)
        XCTAssertEqual(try TestImages.pixel(in: clockwise, x: 0, y: 1).blue, 255)

        let halfTurn = try XCTUnwrap(AnnotationDocument.rotatedImage(image, quarterTurns: 2))
        XCTAssertEqual(halfTurn.width, 2)
        XCTAssertEqual(try TestImages.pixel(in: halfTurn, x: 0, y: 0).blue, 255)
        XCTAssertEqual(try TestImages.pixel(in: halfTurn, x: 1, y: 0).red, 255)

        let counterclockwise = try XCTUnwrap(AnnotationDocument.rotatedImage(image, quarterTurns: 3))
        XCTAssertEqual(counterclockwise.height, 2)
        XCTAssertEqual(try TestImages.pixel(in: counterclockwise, x: 0, y: 0).blue, 255)
        XCTAssertEqual(try TestImages.pixel(in: counterclockwise, x: 0, y: 1).red, 255)
    }

    func testUndoAndRedoKeepHistoryWhenRotationFails() {
        let document = makeDocument()
        document.rotate(.clockwise)
        XCTAssertEqual(document.quarterTurns, 1)

        // 大きな画像で回し直せないとき、状態も履歴も変えない
        document.makeRotatedImage = { _, _ in nil }
        document.undo()
        XCTAssertEqual(document.quarterTurns, 1)
        XCTAssertTrue(document.canUndo)
        XCTAssertFalse(document.canRedo)

        document.makeRotatedImage = { AnnotationDocument.rotatedImage($0, quarterTurns: $1) }
        document.undo()
        XCTAssertEqual(document.quarterTurns, 0)
        XCTAssertTrue(document.canRedo)

        document.makeRotatedImage = { _, _ in nil }
        document.redo()
        XCTAssertEqual(document.quarterTurns, 0)
        XCTAssertTrue(document.canRedo)
        XCTAssertFalse(document.canUndo)
    }

    func testMarkingSourceReplacedNotifiesOnceAndChangesWindowTitle() {
        let document = makeDocument()
        var notificationCount = 0
        document.onSourceReplaced = { notificationCount += 1 }
        let originalTitle = ImageEditorSession.windowTitle(for: document)

        document.markSourceReplaced()
        document.markSourceReplaced()

        XCTAssertEqual(notificationCount, 1)
        let replacedTitle = ImageEditorSession.windowTitle(for: document)
        XCTAssertNotEqual(replacedTitle, originalTitle)
        XCTAssertTrue(replacedTitle.contains("sample.png"))
    }

    private func makeDocument() -> AnnotationDocument {
        AnnotationDocument(
            sourceURL: URL(fileURLWithPath: "/tmp/sample.png"),
            image: TestImages.solid(width: 200, height: 100)
        )
    }

    private func makeRectangle() -> Annotation {
        Annotation(
            kind: .rectangle,
            start: CGPoint(x: 10, y: 20),
            end: CGPoint(x: 60, y: 70),
            color: .red,
            strokeWidth: .medium
        )
    }
}

@MainActor
final class AnnotationGeometryTests: XCTestCase {
    private let metrics = AnnotationMetrics(imageSize: CGSize(width: 400, height: 400))

    func testDistanceToSegment() {
        let distance = AnnotationGeometry.distance(
            from: CGPoint(x: 5, y: 3),
            toSegmentFrom: CGPoint(x: 0, y: 0),
            to: CGPoint(x: 10, y: 0)
        )
        XCTAssertEqual(distance, 3, accuracy: 0.001)

        let beyondEnd = AnnotationGeometry.distance(
            from: CGPoint(x: 13, y: 4),
            toSegmentFrom: CGPoint(x: 0, y: 0),
            to: CGPoint(x: 10, y: 0)
        )
        XCTAssertEqual(beyondEnd, 5, accuracy: 0.001)
    }

    func testRectangleIsHitOnlyNearItsBorder() {
        let rectangle = Annotation(
            kind: .rectangle,
            start: CGPoint(x: 100, y: 100),
            end: CGPoint(x: 300, y: 300),
            color: .red,
            strokeWidth: .medium
        )

        XCTAssertTrue(AnnotationGeometry.contains(CGPoint(x: 101, y: 200), annotation: rectangle, metrics: metrics, tolerance: 4))
        XCTAssertFalse(AnnotationGeometry.contains(CGPoint(x: 200, y: 200), annotation: rectangle, metrics: metrics, tolerance: 4))
        XCTAssertFalse(AnnotationGeometry.contains(CGPoint(x: 50, y: 50), annotation: rectangle, metrics: metrics, tolerance: 4))
    }

    func testHitTestReturnsTopmostAnnotation() {
        let bottom = Annotation(
            kind: .arrow,
            start: CGPoint(x: 0, y: 50),
            end: CGPoint(x: 200, y: 50),
            color: .red,
            strokeWidth: .medium
        )
        let top = Annotation(
            kind: .arrow,
            start: CGPoint(x: 100, y: 0),
            end: CGPoint(x: 100, y: 200),
            color: .blue,
            strokeWidth: .medium
        )

        let hit = AnnotationGeometry.hitTest(
            CGPoint(x: 100, y: 50),
            annotations: [bottom, top],
            metrics: metrics,
            tolerance: 4
        )
        XCTAssertEqual(hit?.id, top.id)
    }

    func testCalloutWithoutDragHasNoTail() {
        let point = CGPoint(x: 200, y: 200)
        let callout = Annotation(kind: .callout, start: point, end: point, color: .red, strokeWidth: .medium, text: "Hi")

        let layout = AnnotationLayout.callout(for: callout, metrics: metrics)

        XCTAssertNil(layout.tailTip)
        XCTAssertEqual(layout.body.midX, 200, accuracy: 0.001)
        XCTAssertTrue(layout.body.contains(layout.textFrame))
    }

    func testCalloutPointsToDragStart() {
        let callout = Annotation(
            kind: .callout,
            start: CGPoint(x: 20, y: 20),
            end: CGPoint(x: 300, y: 300),
            color: .red,
            strokeWidth: .medium,
            text: "Here"
        )

        XCTAssertEqual(AnnotationLayout.callout(for: callout, metrics: metrics).tailTip, CGPoint(x: 20, y: 20))
        XCTAssertTrue(AnnotationGeometry.contains(CGPoint(x: 30, y: 30), annotation: callout, metrics: metrics, tolerance: 4))
    }

    func testCalloutBodyNearImageEdgeStaysInsideImage() {
        let imageRect = CGRect(origin: .zero, size: metrics.imageSize)
        let corners = [CGPoint(x: 398, y: 398), CGPoint(x: 2, y: 2), CGPoint(x: 398, y: 2), CGPoint(x: 2, y: 398)]

        for corner in corners {
            let callout = Annotation(
                kind: .callout,
                start: CGPoint(x: 200, y: 200),
                end: corner,
                color: .red,
                strokeWidth: .thick,
                text: "Long callout text"
            )

            let layout = AnnotationLayout.callout(for: callout, metrics: metrics)

            XCTAssertTrue(imageRect.contains(layout.body), "\(corner)")
            XCTAssertTrue(layout.body.contains(layout.textFrame), "\(corner)")
            XCTAssertEqual(layout.tailTip, CGPoint(x: 200, y: 200))
        }
    }

    func testCalloutAwayFromEdgeIsCenteredOnDragEnd() {
        let callout = Annotation(
            kind: .callout,
            start: CGPoint(x: 50, y: 50),
            end: CGPoint(x: 200, y: 200),
            color: .red,
            strokeWidth: .medium,
            text: "Hi"
        )

        let body = AnnotationLayout.callout(for: callout, metrics: metrics).body

        XCTAssertEqual(body.midX, 200, accuracy: 0.001)
        XCTAssertEqual(body.midY, 200, accuracy: 0.001)
    }

    func testTextNearRightEdgeStaysInsideImage() {
        let imageRect = CGRect(origin: .zero, size: metrics.imageSize)
        let text = Annotation(
            kind: .text,
            start: CGPoint(x: 390, y: 395),
            end: CGPoint(x: 390, y: 395),
            color: .red,
            strokeWidth: .medium,
            text: "Text near the edge"
        )

        let frame = AnnotationLayout.textFrame(for: text, metrics: metrics)

        XCTAssertTrue(imageRect.contains(frame))
        XCTAssertTrue(AnnotationGeometry.contains(CGPoint(x: frame.midX, y: frame.midY), annotation: text, metrics: metrics, tolerance: 0))
    }

    func testTextAwayFromEdgeStartsAtClickPoint() {
        let text = Annotation(
            kind: .text,
            start: CGPoint(x: 40, y: 60),
            end: CGPoint(x: 40, y: 60),
            color: .red,
            strokeWidth: .medium,
            text: "Hi"
        )

        XCTAssertEqual(AnnotationLayout.textFrame(for: text, metrics: metrics).origin, CGPoint(x: 40, y: 60))
    }

    func testFittedRectKeepsAspectRatioAndNeverUpscales() {
        let fitted = AnnotationGeometry.fittedRect(
            imageSize: CGSize(width: 2000, height: 1000),
            in: CGRect(x: 0, y: 0, width: 1020, height: 1020),
            padding: 10
        )
        XCTAssertEqual(fitted.width, 1000, accuracy: 0.001)
        XCTAssertEqual(fitted.height, 500, accuracy: 0.001)

        let small = AnnotationGeometry.fittedRect(
            imageSize: CGSize(width: 100, height: 50),
            in: CGRect(x: 0, y: 0, width: 1000, height: 1000),
            padding: 10
        )
        XCTAssertEqual(small.size, CGSize(width: 100, height: 50))
    }

    func testLineWidthScalesWithImageSize() {
        let small = AnnotationMetrics(imageSize: CGSize(width: 300, height: 200))
        let retina = AnnotationMetrics(imageSize: CGSize(width: 2880, height: 1800))

        XCTAssertGreaterThan(retina.lineWidth(for: .medium), small.lineWidth(for: .medium))
        XCTAssertGreaterThan(retina.lineWidth(for: .thick), retina.lineWidth(for: .thin))
    }

    func testRetinaScreenshotTextIsAtLeastSixteenPoints() {
        // ⌘⇧4 で切り抜いた 400×250pt 相当の Retina スクショ
        let metrics = AnnotationMetrics(
            imageSize: CGSize(width: 800, height: 500),
            pixelsPerPoint: AnnotationMetrics.pixelsPerPoint(dpi: 144)
        )

        XCTAssertGreaterThanOrEqual(metrics.fontSize(for: .medium) / metrics.pixelsPerPoint, 16)
        XCTAssertGreaterThanOrEqual(metrics.lineWidth(for: .medium) / metrics.pixelsPerPoint, 2)
    }

    func testTallImageTextFollowsLongSide() {
        let tall = AnnotationMetrics(imageSize: CGSize(width: 616, height: 1416))

        XCTAssertEqual(tall.fontSize(for: .medium), 1416 / 50, accuracy: 0.001)
    }

    func testLargeScreenshotKeepsPreviousSizes() {
        let screen = AnnotationMetrics(
            imageSize: CGSize(width: 3024, height: 1964),
            pixelsPerPoint: 2
        )

        XCTAssertEqual(screen.lineWidth(for: .medium), 1964 / 220, accuracy: 0.001)
        XCTAssertEqual(screen.fontSize(for: .medium), 3024 / 50, accuracy: 0.001)
    }

    func testWideOrTinyImagesDoNotGetOversizedText() {
        let panorama = AnnotationMetrics(imageSize: CGSize(width: 4000, height: 300))
        let tinyRetinaCrop = AnnotationMetrics(imageSize: CGSize(width: 200, height: 60), pixelsPerPoint: 2)

        XCTAssertLessThanOrEqual(panorama.fontSize(for: .medium), 300 / 3)
        XCTAssertLessThanOrEqual(panorama.fontSize(for: .medium), 32)
        XCTAssertLessThanOrEqual(tinyRetinaCrop.fontSize(for: .medium), 20)
    }

    func testPixelsPerPointFromDPI() {
        XCTAssertEqual(AnnotationMetrics.pixelsPerPoint(dpi: 144), 2)
        XCTAssertEqual(AnnotationMetrics.pixelsPerPoint(dpi: 72), 1)
        XCTAssertEqual(AnnotationMetrics.pixelsPerPoint(dpi: nil), 1)
        XCTAssertEqual(AnnotationMetrics(imageSize: CGSize(width: 10, height: 10), pixelsPerPoint: 0.5).pixelsPerPoint, 1)
    }

    func testOnlyRetinaDPIDoublesPixelsPerPoint() {
        XCTAssertEqual(AnnotationMetrics.pixelsPerPoint(dpi: 143.99), 2)
        XCTAssertEqual(AnnotationMetrics.pixelsPerPoint(dpi: 300), 1)
        XCTAssertEqual(AnnotationMetrics.pixelsPerPoint(dpi: 96), 1)
        XCTAssertEqual(AnnotationMetrics.pixelsPerPoint(dpi: 216), 1)
        XCTAssertEqual(AnnotationMetrics(imageSize: CGSize(width: 10, height: 10), pixelsPerPoint: 4).pixelsPerPoint, 2)
    }

    // MARK: - ハンドル

    func testArrowHandlesMoveEachEndOnly() {
        let arrow = Annotation(kind: .arrow, start: CGPoint(x: 10, y: 10), end: CGPoint(x: 200, y: 100), color: .red, strokeWidth: .medium)

        XCTAssertEqual(AnnotationGeometry.handle(at: CGPoint(x: 198, y: 103), of: arrow, metrics: metrics, radius: 8), .end)
        XCTAssertEqual(AnnotationGeometry.handle(at: CGPoint(x: 12, y: 9), of: arrow, metrics: metrics, radius: 8), .start)
        XCTAssertNil(AnnotationGeometry.handle(at: CGPoint(x: 105, y: 55), of: arrow, metrics: metrics, radius: 8))

        let moved = arrow.movingHandle(.end, to: CGPoint(x: 300, y: 50))
        XCTAssertEqual(moved.start, CGPoint(x: 10, y: 10))
        XCTAssertEqual(moved.end, CGPoint(x: 300, y: 50))
    }

    func testCalloutTailTipCanBeMovedWithoutMovingBody() {
        let callout = Annotation(
            kind: .callout,
            start: CGPoint(x: 50, y: 50),
            end: CGPoint(x: 250, y: 250),
            color: .red,
            strokeWidth: .medium,
            text: "Here"
        )
        let body = AnnotationLayout.callout(for: callout, metrics: metrics).body

        XCTAssertEqual(AnnotationGeometry.handle(at: CGPoint(x: 52, y: 48), of: callout, metrics: metrics, radius: 8), .start)

        let moved = callout.movingHandle(.start, to: CGPoint(x: 350, y: 60))
        let layout = AnnotationLayout.callout(for: moved, metrics: metrics)
        XCTAssertEqual(layout.tailTip, CGPoint(x: 350, y: 60))
        XCTAssertEqual(layout.body, body)
    }

    func testTaillessCalloutOffersHandleOnBodyBottomToPullOutTail() {
        let point = CGPoint(x: 200, y: 200)
        let callout = Annotation(kind: .callout, start: point, end: point, color: .red, strokeWidth: .medium, text: "Hi")
        let body = AnnotationLayout.callout(for: callout, metrics: metrics).body

        let handles = AnnotationGeometry.handles(for: callout, metrics: metrics)
        XCTAssertEqual(handles.count, 1)
        XCTAssertEqual(handles.first?.point, CGPoint(x: body.midX, y: body.maxY))

        let pulled = callout.movingHandle(.start, to: CGPoint(x: 200, y: 360))
        XCTAssertEqual(AnnotationLayout.callout(for: pulled, metrics: metrics).tailTip, CGPoint(x: 200, y: 360))
    }

    func testRectangleCornersMoveOnlyTheirOwnEdges() {
        let rectangle = Annotation(kind: .rectangle, start: CGPoint(x: 10, y: 20), end: CGPoint(x: 110, y: 120), color: .red, strokeWidth: .medium)

        XCTAssertEqual(AnnotationGeometry.handles(for: rectangle, metrics: metrics).count, 4)
        XCTAssertEqual(AnnotationGeometry.handle(at: CGPoint(x: 110, y: 20), of: rectangle, metrics: metrics, radius: 8), .endXStartY)
        XCTAssertEqual(AnnotationGeometry.handle(at: CGPoint(x: 10, y: 120), of: rectangle, metrics: metrics, radius: 8), .startXEndY)

        // 右上の角を動かすと、左辺と下辺はそのまま
        let topRight = rectangle.movingHandle(.endXStartY, to: CGPoint(x: 150, y: 5))
        XCTAssertEqual(AnnotationGeometry.rect(from: topRight.start, to: topRight.end), CGRect(x: 10, y: 5, width: 140, height: 115))

        // 左下の角を動かすと、右辺と上辺はそのまま
        let bottomLeft = rectangle.movingHandle(.startXEndY, to: CGPoint(x: 0, y: 200))
        XCTAssertEqual(AnnotationGeometry.rect(from: bottomLeft.start, to: bottomLeft.end), CGRect(x: 0, y: 20, width: 110, height: 180))
    }

    func testReversedRectangleCornerFollowsPointer() {
        // 右下から左上へ描いた四角でも、つかんだ角が指の位置へ動く
        let rectangle = Annotation(kind: .rectangle, start: CGPoint(x: 110, y: 120), end: CGPoint(x: 10, y: 20), color: .red, strokeWidth: .medium)
        let handle = AnnotationGeometry.handle(at: CGPoint(x: 10, y: 120), of: rectangle, metrics: metrics, radius: 8)

        XCTAssertNotNil(handle)
        let moved = rectangle.movingHandle(handle!, to: CGPoint(x: 0, y: 150))
        XCTAssertEqual(AnnotationGeometry.rect(from: moved.start, to: moved.end), CGRect(x: 0, y: 20, width: 110, height: 130))
    }

    func testTextHasNoHandles() {
        let text = Annotation(kind: .text, start: CGPoint(x: 10, y: 10), end: CGPoint(x: 10, y: 10), color: .red, strokeWidth: .medium, text: "Hi")

        XCTAssertTrue(AnnotationGeometry.handles(for: text, metrics: metrics).isEmpty)
    }

    func testShortcutKeys() {
        XCTAssertEqual(AnnotationTool.tool(forShortcutKey: "r"), .rectangle)
        XCTAssertEqual(AnnotationTool.tool(forShortcutKey: "B"), .callout)
        XCTAssertEqual(AnnotationTool.tool(forShortcutKey: "f"), .fill)
        XCTAssertEqual(AnnotationTool.tool(forShortcutKey: "N"), .badge)
        XCTAssertEqual(AnnotationColor.color(forShortcutKey: "1"), .red)
        XCTAssertNil(AnnotationColor.color(forShortcutKey: "9"))
    }
}

@MainActor
final class ImageEditorIntegrationTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryDirectory)
        temporaryDirectory = nil
    }

    func testEditableImageExtensions() {
        XCTAssertTrue(FileItem(url: URL(fileURLWithPath: "/a/shot.PNG"), addedAt: nil, modifiedAt: nil).isEditableImage)
        XCTAssertTrue(FileItem(url: URL(fileURLWithPath: "/a/photo.heic"), addedAt: nil, modifiedAt: nil).isEditableImage)
        XCTAssertFalse(FileItem(url: URL(fileURLWithPath: "/a/doc.pdf"), addedAt: nil, modifiedAt: nil).isEditableImage)
        XCTAssertFalse(FileItem(url: URL(fileURLWithPath: "/a/logo.svg"), addedAt: nil, modifiedAt: nil).isEditableImage)
    }

    func testPlainEIsHandledAsEditShortcut() throws {
        let plainE = try XCTUnwrap(makeKeyEvent(keyCode: UInt16(kVK_ANSI_E), modifierFlags: []))
        let commandE = try XCTUnwrap(makeKeyEvent(keyCode: UInt16(kVK_ANSI_E), modifierFlags: .command))
        let repeatedE = try XCTUnwrap(makeKeyEvent(keyCode: UInt16(kVK_ANSI_E), modifierFlags: [], isARepeat: true))

        guard case .editImage = HandledKey(event: plainE) else {
            return XCTFail("E が画像編集として認識されない")
        }
        XCTAssertNil(HandledKey(event: commandE))
        XCTAssertNil(HandledKey(event: repeatedE))
    }

    func testEditActionOpensSelectedImage() async throws {
        try Data("png".utf8).write(to: temporaryDirectory.appendingPathComponent("shot.png"))
        try Data("pdf".utf8).write(to: temporaryDirectory.appendingPathComponent("doc.pdf"))
        let editor = TestImageEditor()
        let viewModel = FileBrowserViewModel(
            initialFolderURL: temporaryDirectory,
            fileLoader: FileItemLoader(displayedFileExtensions: ["png", "pdf"]),
            imageEditor: editor
        )
        for _ in 0..<100 where viewModel.isReloading {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let image = try XCTUnwrap(viewModel.files.first { $0.fileName == "shot.png" })
        let pdf = try XCTUnwrap(viewModel.files.first { $0.fileName == "doc.pdf" })

        viewModel.performFileAction(.edit, for: image)
        XCTAssertEqual(editor.openedURLs, [image.url])
        XCTAssertEqual(viewModel.selectedFileIDs, [image.id])

        viewModel.selectFile(pdf)
        XCTAssertFalse(viewModel.editSelectedImage())
        XCTAssertEqual(editor.openedURLs, [image.url])
    }

    func testDoubleClickOpensImageInPreviewOrEditorBySetting() async throws {
        try Data("png".utf8).write(to: temporaryDirectory.appendingPathComponent("shot.png"))
        try Data("pdf".utf8).write(to: temporaryDirectory.appendingPathComponent("doc.pdf"))
        let editor = TestImageEditor()
        let opener = TestFileOpener()
        var action = ImageDoubleClickAction.openInPreview
        let viewModel = FileBrowserViewModel(
            initialFolderURL: temporaryDirectory,
            fileLoader: FileItemLoader(displayedFileExtensions: ["png", "pdf"]),
            fileOpener: opener,
            imageEditor: editor,
            imageDoubleClickAction: { action }
        )
        for _ in 0..<100 where viewModel.isReloading {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let image = try XCTUnwrap(viewModel.files.first { $0.fileName == "shot.png" })
        let pdf = try XCTUnwrap(viewModel.files.first { $0.fileName == "doc.pdf" })

        viewModel.performFileAction(.doubleClick, for: image)
        XCTAssertEqual(opener.openedWithApplication.map(\.url), [image.url])
        XCTAssertEqual(opener.openedWithApplication.map(\.bundleIdentifier), ["com.apple.Preview"])
        XCTAssertTrue(editor.openedURLs.isEmpty)
        XCTAssertEqual(viewModel.selectedFileIDs, [image.id])

        action = .editInFloatPeek
        viewModel.performFileAction(.doubleClick, for: image)
        XCTAssertEqual(editor.openedURLs, [image.url])
        XCTAssertEqual(opener.openedWithApplication.count, 1)

        // 編集できないファイルは設定に関係なく既定のアプリで開く
        viewModel.performFileAction(.doubleClick, for: pdf)
        XCTAssertEqual(opener.openedURLs, [pdf.url])
        XCTAssertEqual(editor.openedURLs, [image.url])
    }

    func testEditFailureShowsError() async throws {
        try Data("png".utf8).write(to: temporaryDirectory.appendingPathComponent("broken.png"))
        let editor = TestImageEditor()
        editor.result = false
        let viewModel = FileBrowserViewModel(
            initialFolderURL: temporaryDirectory,
            fileLoader: FileItemLoader(displayedFileExtensions: ["png"]),
            imageEditor: editor
        )
        for _ in 0..<100 where viewModel.isReloading {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let image = try XCTUnwrap(viewModel.files.first)

        XCTAssertFalse(viewModel.editImage(image))
        XCTAssertNotNil(viewModel.fileActionError)
    }

    private func makeKeyEvent(
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags,
        isARepeat: Bool = false
    ) -> NSEvent? {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifierFlags,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "e",
            charactersIgnoringModifiers: "e",
            isARepeat: isARepeat,
            keyCode: keyCode
        )
    }
}

@MainActor
final class AnnotationEditorBehaviorTests: XCTestCase {
    func testShortcutKeysFollowThePrintedCharacterOfTheKeyboardLayout() throws {
        // ドイツ語配列では US の Z の位置に Y がある。刻印どおり Y として扱う
        XCTAssertEqual(AnnotationCanvasNSView.keyCharacter(of: try keyEvent(kVK_ANSI_Z, characters: "y")), "y")
        XCTAssertEqual(AnnotationCanvasNSView.keyCharacter(of: try keyEvent(kVK_ANSI_Y, characters: "z")), "z")
        // ⌘⇧Z のように大文字が来ても同じ文字にする
        XCTAssertEqual(AnnotationCanvasNSView.keyCharacter(of: try keyEvent(kVK_ANSI_Z, characters: "Z")), "z")
        // かな入力などで英数字が得られなければ、US 配列の位置で判定する
        XCTAssertEqual(AnnotationCanvasNSView.keyCharacter(of: try keyEvent(kVK_ANSI_T, characters: "か")), "t")
        XCTAssertEqual(AnnotationCanvasNSView.keyCharacter(of: try keyEvent(kVK_ANSI_1, characters: "&")), "1")
    }

    func testScreenshotSelectionIgnoresActivationOfStartingAppAndFloatPeek() {
        let ignored: Set<pid_t> = [100, 200]
        XCTAssertFalse(ScreenshotOverlayController.cancelsSelection(onActivationOf: 100, ignoring: ignored))
        XCTAssertFalse(ScreenshotOverlayController.cancelsSelection(onActivationOf: 200, ignoring: ignored))
        XCTAssertTrue(ScreenshotOverlayController.cancelsSelection(onActivationOf: 300, ignoring: ignored))
        XCTAssertTrue(ScreenshotOverlayController.cancelsSelection(onActivationOf: nil, ignoring: ignored))
    }

    private func keyEvent(_ keyCode: Int, characters: String) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: UInt16(keyCode)
        ))
    }

    private let metrics = AnnotationMetrics(imageSize: CGSize(width: 400, height: 400))

    // MARK: - コピー・保存していない変更

    func testExportTrackingFollowsUndoAndRedo() {
        let document = makeDocument()
        XCTAssertFalse(document.hasUnexportedChanges)

        document.add(makeRectangle())
        XCTAssertTrue(document.hasUnexportedChanges)

        document.markExported()
        XCTAssertFalse(document.hasUnexportedChanges)

        document.undo()
        XCTAssertTrue(document.hasUnexportedChanges)

        document.redo()
        XCTAssertFalse(document.hasUnexportedChanges)
    }

    func testCloseNeedsSecondRequestOnlyWithUnexportedChanges() {
        let document = makeDocument()
        XCTAssertTrue(document.confirmDiscardIfNeeded())

        document.add(makeRectangle())
        XCTAssertFalse(document.confirmDiscardIfNeeded())
        XCTAssertTrue(document.isDiscardArmed)
        XCTAssertNotNil(document.statusMessage)
        XCTAssertTrue(document.confirmDiscardIfNeeded())
    }

    func testOtherActionDisarmsDiscard() {
        let document = makeDocument()
        document.add(makeRectangle())
        XCTAssertFalse(document.confirmDiscardIfNeeded())

        document.disarmDiscard()

        XCTAssertFalse(document.isDiscardArmed)
        XCTAssertFalse(document.confirmDiscardIfNeeded())
    }

    func testNewChangeDisarmsDiscard() {
        let document = makeDocument()
        document.add(makeRectangle())
        XCTAssertFalse(document.confirmDiscardIfNeeded())

        document.add(makeRectangle())

        XCTAssertFalse(document.isDiscardArmed)
    }

    func testToolbarChangesDisarmDiscard() {
        let document = makeDocument()
        document.add(makeRectangle())
        document.selectedID = nil

        XCTAssertFalse(document.confirmDiscardIfNeeded())
        document.tool = .arrow
        XCTAssertFalse(document.isDiscardArmed, "ツールバーでツールを替えたら待ちを解く")

        XCTAssertFalse(document.confirmDiscardIfNeeded())
        document.setStrokeWidth(.thick)
        XCTAssertFalse(document.isDiscardArmed, "選択なしで太さを替えたときも解く")

        XCTAssertFalse(document.confirmDiscardIfNeeded())
        document.setColor(.blue)
        XCTAssertFalse(document.isDiscardArmed)

        XCTAssertFalse(document.confirmDiscardIfNeeded())
        document.saveFormat = .jpeg
        XCTAssertFalse(document.isDiscardArmed)
    }

    // MARK: - 文字入力の取り消し

    func testCancelNewTextRemovesItWithoutUndoStep() {
        let document = makeDocument()
        let text = makeText("")
        document.appendDraft(text)
        document.editingTextID = text.id
        document.update(text.id) { $0.text = "Hello" }

        document.cancelPendingChange()

        XCTAssertTrue(document.annotations.isEmpty)
        XCTAssertNil(document.editingTextID)
        XCTAssertFalse(document.canUndo)
    }

    func testCancelReeditRestoresPreviousText() {
        let document = makeDocument()
        let text = makeText("Hi")
        document.add(text)
        document.beginChange()
        document.editingTextID = text.id
        document.update(text.id) { $0.text = "Changed" }

        document.cancelPendingChange()

        XCTAssertEqual(document.annotation(withID: text.id)?.text, "Hi")
        XCTAssertNil(document.editingTextID)
        document.undo()
        XCTAssertTrue(document.annotations.isEmpty)
        XCTAssertFalse(document.canUndo)
    }

    // MARK: - 画像の端の位置

    func testNormalizedTextStartMatchesDrawnFrame() {
        let text = Annotation(
            kind: .text,
            start: CGPoint(x: 390, y: 395),
            end: CGPoint(x: 390, y: 395),
            color: .red,
            strokeWidth: .medium,
            text: "Text near the edge"
        )

        let normalized = AnnotationLayout.normalized(text, metrics: metrics)

        XCTAssertEqual(normalized.start, AnnotationLayout.textFrame(for: text, metrics: metrics).origin)
        XCTAssertEqual(AnnotationLayout.textFrame(for: normalized, metrics: metrics).origin, normalized.start)
    }

    func testNormalizedCalloutKeepsTailAndCentersBody() {
        let callout = Annotation(
            kind: .callout,
            start: CGPoint(x: 100, y: 100),
            end: CGPoint(x: 398, y: 398),
            color: .red,
            strokeWidth: .medium,
            text: "Callout"
        )

        let normalized = AnnotationLayout.normalized(callout, metrics: metrics)
        let body = AnnotationLayout.callout(for: callout, metrics: metrics).body

        XCTAssertEqual(normalized.start, callout.start)
        XCTAssertEqual(normalized.end.x, body.midX, accuracy: 0.001)
        XCTAssertEqual(normalized.end.y, body.midY, accuracy: 0.001)
    }

    // MARK: - 塗りつぶし

    func testFilledRectangleIsHitInsideAndHasFourHandles() {
        let fill = Annotation(
            kind: .filledRectangle,
            start: CGPoint(x: 100, y: 100),
            end: CGPoint(x: 200, y: 160),
            color: .black,
            strokeWidth: .medium
        )

        XCTAssertTrue(AnnotationGeometry.contains(CGPoint(x: 150, y: 130), annotation: fill, metrics: metrics, tolerance: 0))
        XCTAssertFalse(AnnotationGeometry.contains(CGPoint(x: 300, y: 300), annotation: fill, metrics: metrics, tolerance: 0))
        XCTAssertEqual(AnnotationGeometry.handles(for: fill, metrics: metrics).count, 4)
    }

    func testFillColorIsSeparateFromStrokeColor() {
        let document = makeDocument()
        XCTAssertEqual(document.color, .red)

        document.tool = .fill
        XCTAssertEqual(document.color, .black)

        document.setColor(.blue)
        XCTAssertEqual(document.color, .blue)

        document.tool = .rectangle
        XCTAssertEqual(document.color, .red)
    }

    func testSelectedFilledRectangleUsesFillColor() {
        let document = makeDocument()
        let fill = Annotation(
            kind: .filledRectangle,
            start: CGPoint(x: 10, y: 10),
            end: CGPoint(x: 50, y: 50),
            color: .black,
            strokeWidth: .medium
        )
        document.add(fill)

        document.setColor(.green)

        XCTAssertEqual(document.annotation(withID: fill.id)?.color, .green)
        document.selectedID = nil
        XCTAssertEqual(document.color, .red)
    }

    // MARK: - 番号

    func testBadgesAreNumberedAndRenumberedAfterRemoval() {
        let document = makeDocument()
        let badges = (0..<3).map { index -> Annotation in
            var badge = makeBadge(at: CGPoint(x: 40 + CGFloat(index) * 40, y: 40))
            badge.number = document.nextBadgeNumber
            document.add(badge)
            return badge
        }
        XCTAssertEqual(document.annotations.compactMap(\.number), [1, 2, 3])

        document.remove(badges[1].id)
        XCTAssertEqual(document.annotations.compactMap(\.number), [1, 2])
        XCTAssertEqual(document.annotation(withID: badges[2].id)?.number, 2)
        XCTAssertEqual(document.nextBadgeNumber, 3)

        document.undo()
        XCTAssertEqual(document.annotations.compactMap(\.number), [1, 2, 3])
    }

    func testBadgeIsHitWithinItsRadius() {
        let badge = makeBadge(at: CGPoint(x: 200, y: 200))
        let radius = metrics.badgeRadius(for: .medium)

        XCTAssertTrue(AnnotationGeometry.contains(CGPoint(x: 200 + radius - 1, y: 200), annotation: badge, metrics: metrics, tolerance: 0))
        XCTAssertFalse(AnnotationGeometry.contains(CGPoint(x: 200 + radius * 2, y: 200), annotation: badge, metrics: metrics, tolerance: 0))
        XCTAssertTrue(AnnotationGeometry.handles(for: badge, metrics: metrics).isEmpty)
    }

    func testBadgeNearEdgeStaysInsideImage() {
        let badge = makeBadge(at: CGPoint(x: 399, y: 1))
        let imageRect = CGRect(origin: .zero, size: metrics.imageSize)

        let frame = AnnotationLayout.badgeFrame(for: badge, metrics: metrics)
        let normalized = AnnotationLayout.normalized(badge, metrics: metrics)

        XCTAssertTrue(imageRect.contains(frame))
        XCTAssertEqual(normalized.start, frame.center)
        XCTAssertEqual(normalized.end, frame.center)
    }

    // MARK: - 下部の案内

    func testHintFollowsEditorState() {
        let document = makeDocument()
        XCTAssertEqual(document.hintKey, "Drag to draw · ⌘↩ to copy and close · Esc to close")

        document.tool = .badge
        XCTAssertEqual(document.hintKey, "Click to place · ⌘↩ to copy and close · Esc to close")

        document.add(makeRectangle())
        XCTAssertEqual(document.hintKey, "Drag to move · Delete to remove · Esc to deselect")

        let text = makeText("Hi")
        document.add(text)
        XCTAssertEqual(document.hintKey, "Return to edit text · Delete to remove · Esc to deselect")

        document.editingTextID = text.id
        XCTAssertEqual(document.hintKey, "Return to finish · Esc to cancel")
    }

    // MARK: - 色と太さの記憶

    func testAnnotationStyleIsSavedAndLoaded() {
        let store = InMemoryPreferences()
        let preferences = AppPreferences(userDefaults: store)
        XCTAssertEqual(preferences.annotationColor, .red)
        XCTAssertEqual(preferences.annotationStrokeWidth, .medium)

        preferences.setAnnotationColor(.blue)
        preferences.setAnnotationStrokeWidth(.thick)

        let reloaded = AppPreferences(userDefaults: store)
        XCTAssertEqual(reloaded.annotationColor, .blue)
        XCTAssertEqual(reloaded.annotationStrokeWidth, .thick)
    }

    func testInvalidStoredAnnotationStyleFallsBackToDefaults() {
        let store = InMemoryPreferences()
        store.set(99, forKey: AppSettings.annotationColorKey)
        store.set("thick", forKey: AppSettings.annotationStrokeWidthKey)

        XCTAssertEqual(AppSettings.loadAnnotationColor(from: store), .red)
        XCTAssertEqual(AppSettings.loadAnnotationStrokeWidth(from: store), .medium)
    }

    func testStyleChangeIsReportedOnlyForStrokeSide() {
        let document = makeDocument()
        var reported: [(AnnotationColor, AnnotationStrokeWidth)] = []
        document.onStyleChange = { reported.append(($0, $1)) }

        document.setColor(.blue)
        document.setStrokeWidth(.thin)
        document.tool = .fill
        document.setColor(.yellow)

        XCTAssertEqual(reported.map(\.0), [.blue, .blue])
        XCTAssertEqual(reported.map(\.1), [.medium, .thin])
    }

    func testDocumentStartsWithRememberedStyle() {
        let document = AnnotationDocument(
            sourceURL: URL(fileURLWithPath: "/tmp/sample.png"),
            image: TestImages.solid(width: 200, height: 100),
            color: .green,
            strokeWidth: .thick
        )

        XCTAssertEqual(document.color, .green)
        XCTAssertEqual(document.strokeWidth, .thick)
        XCTAssertEqual(document.tool, .rectangle)
    }

    // MARK: - ウィンドウ

    func testEditorWindowLevelDropsWhenAppIsInactive() {
        XCTAssertEqual(ImageEditorWindowController.windowLevel(appIsActive: true), .floating)
        XCTAssertEqual(ImageEditorWindowController.windowLevel(appIsActive: false), .normal)
    }

    func testOpenDecisionOpensNewWindowForAnotherImage() {
        let openURLs = [URL(fileURLWithPath: "/tmp/a.png")]

        XCTAssertEqual(
            ImageEditorWindowController.openDecision(
                for: URL(fileURLWithPath: "/tmp/b.png"),
                saveMode: .editedCopy,
                openURLs: openURLs
            ),
            .openNew
        )
        XCTAssertEqual(
            ImageEditorWindowController.openDecision(
                for: URL(fileURLWithPath: "/tmp/b.png"),
                saveMode: .overwriteSource,
                openURLs: openURLs
            ),
            .openNew
        )
    }

    func testOpenDecisionBringsSameImageToFront() {
        let openURLs = [URL(fileURLWithPath: "/tmp/a.png"), URL(fileURLWithPath: "/tmp/b.png")]

        XCTAssertEqual(
            ImageEditorWindowController.openDecision(
                for: URL(fileURLWithPath: "/tmp/./b.png"),
                saveMode: .editedCopy,
                openURLs: openURLs
            ),
            .bringToFront(1)
        )
    }

    func testOpenDecisionTreatsSymlinkedPathAsSameImage() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenDecision-\(UUID().uuidString)", isDirectory: true)
        let realFolder = directory.appendingPathComponent("real", isDirectory: true)
        let linkFolder = directory.appendingPathComponent("link", isDirectory: true)
        try FileManager.default.createDirectory(at: realFolder, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linkFolder, withDestinationURL: realFolder)
        defer { try? FileManager.default.removeItem(at: directory) }
        let realFile = realFolder.appendingPathComponent("shot.png")
        try Data([0]).write(to: realFile)

        XCTAssertEqual(
            ImageEditorWindowController.openDecision(
                for: linkFolder.appendingPathComponent("shot.png"),
                saveMode: .overwriteSource,
                openURLs: [realFile]
            ),
            .replace(0)
        )
    }

    func testOpenDecisionReplacesSameCaptureFile() {
        let openURLs = [URL(fileURLWithPath: "/tmp/a.png"), URL(fileURLWithPath: "/tmp/b.png")]

        XCTAssertEqual(
            ImageEditorWindowController.openDecision(
                for: URL(fileURLWithPath: "/tmp/a.png"),
                saveMode: .overwriteSource,
                openURLs: openURLs
            ),
            .replace(0)
        )
    }

    func testEditorWindowFrameCascadesFromPreviousWindow() {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 700, height: 500)

        let first = ImageEditorSession.frame(size: size, previousFrame: nil, isReplacing: false, visibleFrame: visibleFrame)
        XCTAssertEqual(first, CGRect(x: 370, y: 200, width: 700, height: 500))

        let second = ImageEditorSession.frame(size: size, previousFrame: first, isReplacing: false, visibleFrame: visibleFrame)
        XCTAssertEqual(second, CGRect(x: 394, y: 176, width: 700, height: 500))

        // 置き換えは同じ左上にそろえる
        let replaced = ImageEditorSession.frame(
            size: CGSize(width: 800, height: 400),
            previousFrame: first,
            isReplacing: true,
            visibleFrame: visibleFrame
        )
        XCTAssertEqual(replaced, CGRect(x: 370, y: 300, width: 800, height: 400))
    }

    func testEditorWindowFrameReturnsToCenterWhenCascadeLeavesScreen() {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 700, height: 500)
        let previous = CGRect(x: 730, y: 10, width: 700, height: 500)

        let frame = ImageEditorSession.frame(size: size, previousFrame: previous, isReplacing: false, visibleFrame: visibleFrame)

        XCTAssertEqual(frame, CGRect(x: 370, y: 200, width: 700, height: 500))
    }

    func testMarkSourceReplacedSwitchesToEditedCopy() {
        let document = AnnotationDocument(
            sourceURL: URL(fileURLWithPath: "/tmp/capture.png"),
            image: TestImages.solid(width: 10, height: 10),
            saveMode: .overwriteSource
        )
        XCTAssertFalse(document.isSourceReplaced)

        document.markSourceReplaced()

        XCTAssertTrue(document.isSourceReplaced)
        XCTAssertEqual(document.saveMode, .editedCopy)
    }

    func testQuitFromDockNeedsConfirmation() {
        XCTAssertTrue(AppDelegate.confirmsQuit(fromSenderBundleIdentifier: "com.apple.dock"))
        XCTAssertFalse(AppDelegate.confirmsQuit(fromSenderBundleIdentifier: "com.apple.systempreferences"))
        XCTAssertFalse(AppDelegate.confirmsQuit(fromSenderBundleIdentifier: "com.apple.loginwindow"))
        XCTAssertFalse(AppDelegate.confirmsQuit(fromSenderBundleIdentifier: nil))
    }

    func testDefaultOpenEditorUsesEditedCopy() {
        let editor = TestImageEditor()
        _ = editor.openEditor(for: URL(fileURLWithPath: "/tmp/a.png"))
        _ = editor.openEditor(for: URL(fileURLWithPath: "/tmp/b.png"), saveMode: .overwriteSource)

        XCTAssertEqual(editor.saveModes, [.editedCopy, .overwriteSource])
    }

    private func makeDocument() -> AnnotationDocument {
        AnnotationDocument(
            sourceURL: URL(fileURLWithPath: "/tmp/sample.png"),
            image: TestImages.solid(width: 400, height: 400)
        )
    }

    private func makeRectangle() -> Annotation {
        Annotation(
            kind: .rectangle,
            start: CGPoint(x: 10, y: 20),
            end: CGPoint(x: 60, y: 70),
            color: .red,
            strokeWidth: .medium
        )
    }

    private func makeText(_ text: String) -> Annotation {
        Annotation(
            kind: .text,
            start: CGPoint(x: 40, y: 40),
            end: CGPoint(x: 40, y: 40),
            color: .red,
            strokeWidth: .medium,
            text: text
        )
    }

    private func makeBadge(at point: CGPoint) -> Annotation {
        Annotation(kind: .badge, start: point, end: point, color: .red, strokeWidth: .medium)
    }
}

@MainActor
private final class TestFileOpener: FileOpening {
    private(set) var openedURLs: [URL] = []
    private(set) var openedWithApplication: [(url: URL, bundleIdentifier: String)] = []

    func open(_ fileURL: URL) -> Bool {
        openedURLs.append(fileURL)
        return true
    }

    func open(_ fileURL: URL, withApplicationBundleIdentifier bundleIdentifier: String) -> Bool {
        openedWithApplication.append((fileURL, bundleIdentifier))
        return true
    }
}

@MainActor
private final class TestImageEditor: ImageEditing {
    private(set) var openedURLs: [URL] = []
    var result = true

    private(set) var saveModes: [ImageEditorSaveMode] = []

    func openEditor(for fileURL: URL, saveMode: ImageEditorSaveMode) -> Bool {
        openedURLs.append(fileURL)
        saveModes.append(saveMode)
        return result
    }
}

enum TestImages {
    /// 単色の sRGB 画像を作る
    static func solid(
        width: Int,
        height: Int,
        red: CGFloat = 1,
        green: CGFloat = 1,
        blue: CGFloat = 1
    ) -> CGImage {
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    /// 左が赤、右が青の 2×1 画像
    static func horizontalPair() -> CGImage {
        let context = CGContext(
            data: nil,
            width: 2,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 1, y: 0, width: 1, height: 1))
        return context.makeImage()!
    }

    /// 左上原点の (x, y) にある画素の色
    static func pixel(in image: CGImage, x: Int, y: Int) throws -> (red: UInt8, green: UInt8, blue: UInt8) {
        var buffer = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(
            CGContext(
                data: &buffer,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.draw(
            image,
            in: CGRect(
                x: -CGFloat(x),
                y: -CGFloat(image.height - 1 - y),
                width: CGFloat(image.width),
                height: CGFloat(image.height)
            )
        )
        return (buffer[0], buffer[1], buffer[2])
    }
}

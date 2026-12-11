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
private final class TestImageEditor: ImageEditing {
    private(set) var openedURLs: [URL] = []
    var result = true

    func openEditor(for fileURL: URL) -> Bool {
        openedURLs.append(fileURL)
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
}

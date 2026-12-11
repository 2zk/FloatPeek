import AppKit
import Carbon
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

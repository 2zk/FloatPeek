import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import FloatPeek

@MainActor
final class AnnotatedImageExporterTests: XCTestCase {
    func testRenderingAndRotationKeepWideColorAnd16BitImages() throws {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: 8,
            height: 4,
            bitsPerComponent: 16,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(colorSpace: colorSpace, components: [1, 0, 0, 1])!)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 4))
        let image = try XCTUnwrap(context.makeImage())
        let metrics = AnnotationMetrics(imageSize: CGSize(width: 8, height: 4))

        let rendered = try XCTUnwrap(AnnotatedImageExporter.render(image: image, annotations: [], metrics: metrics))
        let rotated = try XCTUnwrap(AnnotationDocument.rotatedImage(image, quarterTurns: 1))
        let flattened = try XCTUnwrap(AnnotatedImageExporter.flattenedOnWhite(image))

        for output in [rendered, rotated, flattened] {
            XCTAssertEqual(output.colorSpace?.name, CGColorSpace.displayP3, "sRGB に丸めない")
            XCTAssertEqual(output.bitsPerComponent, 16, "8bit に落とさない")
        }
    }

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

    func testOutputURLAddsSuffixAndNumbersDuplicates() {
        let source = URL(fileURLWithPath: "/shots/Screenshot 1.jpg")

        XCTAssertEqual(
            AnnotatedImageExporter.outputURL(for: source, fileExists: { _ in false }).lastPathComponent,
            "Screenshot 1-edited.png"
        )

        let existing: Set<String> = ["Screenshot 1-edited.png", "Screenshot 1-edited-2.png"]
        XCTAssertEqual(
            AnnotatedImageExporter.outputURL(
                for: source,
                fileExists: { existing.contains($0.lastPathComponent) }
            ).lastPathComponent,
            "Screenshot 1-edited-3.png"
        )
    }

    func testRenderKeepsPixelSizeAndDrawsRectangleInTopLeftCoordinates() throws {
        let image = TestImages.solid(width: 400, height: 200)
        let metrics = AnnotationMetrics(imageSize: CGSize(width: 400, height: 200))
        let rectangle = Annotation(
            kind: .rectangle,
            start: CGPoint(x: 50, y: 20),
            end: CGPoint(x: 150, y: 80),
            color: .red,
            strokeWidth: .thick
        )

        let rendered = try XCTUnwrap(
            AnnotatedImageExporter.render(image: image, annotations: [rectangle], metrics: metrics)
        )

        XCTAssertEqual(rendered.width, 400)
        XCTAssertEqual(rendered.height, 200)

        // 上辺（y = 20）の中央は赤、四角の内側と画像の下部は元の白のまま
        let topEdge = try pixel(in: rendered, x: 100, y: 20)
        XCTAssertGreaterThan(topEdge.red, 200)
        XCTAssertLessThan(topEdge.green, 100)

        let inside = try pixel(in: rendered, x: 100, y: 50)
        XCTAssertGreaterThan(inside.green, 200)

        let bottom = try pixel(in: rendered, x: 100, y: 180)
        XCTAssertGreaterThan(bottom.green, 200)
    }

    func testSaveWritesPNGNextToSourceWithoutOverwriting() throws {
        let source = temporaryDirectory.appendingPathComponent("shot.png")
        try Data("original".utf8).write(to: source)
        let image = TestImages.solid(width: 10, height: 10, red: 0, green: 0, blue: 1)

        let first = try AnnotatedImageExporter.save(image, nextTo: source)
        let second = try AnnotatedImageExporter.save(image, nextTo: source)

        XCTAssertEqual(first.lastPathComponent, "shot-edited.png")
        XCTAssertEqual(second.lastPathComponent, "shot-edited-2.png")
        XCTAssertEqual(try Data(contentsOf: source), Data("original".utf8))
        XCTAssertNotNil(NSImage(contentsOf: first))
    }

    func testResaveInSameEditOverwritesOwnCopyOnly() throws {
        let source = temporaryDirectory.appendingPathComponent("shot.png")
        try Data("original".utf8).write(to: source)
        let first = try AnnotatedImageExporter.save(TestImages.solid(width: 10, height: 10), nextTo: source)

        let resaved = try AnnotatedImageExporter.save(
            TestImages.solid(width: 12, height: 12),
            nextTo: source,
            replacing: first
        )

        XCTAssertEqual(resaved, first)
        XCTAssertEqual(NSBitmapImageRep(data: try Data(contentsOf: first))?.pixelsWide, 12)
        XCTAssertFalse(FileManager.default.fileExists(atPath: temporaryDirectory.appendingPathComponent("shot-edited-2.png").path))
    }

    func testSaveAsJPEGUsesJPGExtensionAndJPEGData() throws {
        let source = temporaryDirectory.appendingPathComponent("shot.png")
        try Data("original".utf8).write(to: source)

        let saved = try AnnotatedImageExporter.save(
            TestImages.solid(width: 10, height: 10),
            nextTo: source,
            format: .jpeg
        )

        XCTAssertEqual(saved.lastPathComponent, "shot-edited.jpg")
        let imageSource = try XCTUnwrap(CGImageSourceCreateWithURL(saved as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(imageSource) as String?, UTType.jpeg.identifier)
        XCTAssertEqual(try Data(contentsOf: source), Data("original".utf8))
    }

    func testChangingFormatInSameEditCreatesNewFileInsteadOfOverwriting() throws {
        let source = temporaryDirectory.appendingPathComponent("shot.png")
        try Data("original".utf8).write(to: source)
        let png = try AnnotatedImageExporter.save(TestImages.solid(width: 10, height: 10), nextTo: source)

        let jpeg = try AnnotatedImageExporter.save(
            TestImages.solid(width: 10, height: 10),
            nextTo: source,
            replacing: png,
            format: .jpeg
        )

        XCTAssertEqual(jpeg.lastPathComponent, "shot-edited.jpg")
        // 先に作った PNG はそのまま残る
        let pngSource = try XCTUnwrap(CGImageSourceCreateWithURL(png as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(pngSource) as String?, UTType.png.identifier)

        // 同じ形式で保存し直すと、その形式のファイルを上書きする
        let resaved = try AnnotatedImageExporter.save(
            TestImages.solid(width: 12, height: 12),
            nextTo: source,
            replacing: jpeg,
            format: .jpeg
        )
        XCTAssertEqual(resaved, jpeg)
        XCTAssertEqual(NSBitmapImageRep(data: try Data(contentsOf: jpeg))?.pixelsWide, 12)
    }

    func testOutputURLUsesFormatExtension() {
        let source = URL(fileURLWithPath: "/shots/a.png")
        let existing: Set<String> = ["a-edited.jpg"]

        XCTAssertEqual(
            AnnotatedImageExporter.outputURL(for: source, format: .jpeg, fileExists: { existing.contains($0.lastPathComponent) })
                .lastPathComponent,
            "a-edited-2.jpg"
        )
        XCTAssertEqual(
            AnnotatedImageExporter.outputURL(for: source, format: .png, fileExists: { existing.contains($0.lastPathComponent) })
                .lastPathComponent,
            "a-edited.png"
        )
    }

    func testJPEGFillsTransparentAreasWithWhite() throws {
        let context = try XCTUnwrap(
            CGContext(
                data: nil,
                width: 4,
                height: 4,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.clear(CGRect(x: 0, y: 0, width: 4, height: 4))
        let transparent = try XCTUnwrap(context.makeImage())

        let data = try XCTUnwrap(AnnotatedImageExporter.imageData(from: transparent, format: .jpeg))
        let imageSource = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(imageSource, 0, nil))
        let color = try pixel(in: decoded, x: 1, y: 1)

        XCTAssertGreaterThan(color.red, 245)
        XCTAssertGreaterThan(color.green, 245)
        XCTAssertGreaterThan(color.blue, 245)
    }

    func testAnnotationSaveFormatIsRememberedAndDefaultsToPNG() {
        let preferences = InMemoryPreferences()
        XCTAssertEqual(AppSettings.loadAnnotationSaveFormat(from: preferences), .png)

        let appPreferences = AppPreferences(userDefaults: preferences)
        appPreferences.setAnnotationSaveFormat(.jpeg)
        XCTAssertEqual(AppSettings.loadAnnotationSaveFormat(from: preferences), .jpeg)

        preferences.set("gif", forKey: AppSettings.annotationSaveFormatKey)
        XCTAssertEqual(AppSettings.loadAnnotationSaveFormat(from: preferences), .png)
    }

    func testResaveCreatesNewFileWhenPreviousCopyWasDeleted() throws {
        let source = temporaryDirectory.appendingPathComponent("shot.png")
        try Data("original".utf8).write(to: source)
        let first = try AnnotatedImageExporter.save(TestImages.solid(width: 10, height: 10), nextTo: source)
        try FileManager.default.removeItem(at: first)

        let resaved = try AnnotatedImageExporter.save(TestImages.solid(width: 10, height: 10), nextTo: source, replacing: first)

        XCTAssertEqual(resaved.lastPathComponent, "shot-edited.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: resaved.path))
    }

    func testSaveScreenshotWritesDPIAndDoesNotOverwrite() throws {
        let image = TestImages.solid(width: 20, height: 10)
        let date = Date()

        let first = try AnnotatedImageExporter.saveScreenshot(image, in: temporaryDirectory, date: date, dpi: 144)
        let second = try AnnotatedImageExporter.saveScreenshot(image, in: temporaryDirectory, date: date, dpi: 144)

        XCTAssertNotEqual(first, second)
        XCTAssertTrue(first.lastPathComponent.hasPrefix("Screenshot "))
        XCTAssertTrue(second.lastPathComponent.hasSuffix(" 2.png"))
        XCTAssertEqual(AnnotationDocument.loadDPI(at: first), 144)
    }

    func testPNGWithoutDPIKeepsPreviousBehavior() throws {
        let url = temporaryDirectory.appendingPathComponent("plain.png")
        let data = try XCTUnwrap(AnnotatedImageExporter.pngData(from: TestImages.solid(width: 4, height: 4)))
        try data.write(to: url)

        let dpi = AnnotationDocument.loadDPI(at: url)
        XCTAssertTrue(dpi == nil || dpi == 72)
    }

    func testCopyToPasteboardWritesPNG() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("FloatPeekTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let image = TestImages.solid(width: 8, height: 8)

        XCTAssertTrue(AnnotatedImageExporter.copyToPasteboard(image, pasteboard: pasteboard))

        let data = try XCTUnwrap(pasteboard.data(forType: .png))
        XCTAssertEqual(NSBitmapImageRep(data: data)?.pixelsWide, 8)
    }

    func testLoadImageReadsPixelSize() throws {
        let url = temporaryDirectory.appendingPathComponent("load.png")
        let data = try XCTUnwrap(AnnotatedImageExporter.pngData(from: TestImages.solid(width: 30, height: 20)))
        try data.write(to: url)

        let document = try XCTUnwrap(AnnotationDocument(contentsOf: url))

        XCTAssertEqual(document.metrics.imageSize, CGSize(width: 30, height: 20))
    }

    func testOutputURLDoesNotStackEditedSuffix() {
        let folder = URL(fileURLWithPath: "/shots")
        let existing: Set<String> = ["a-edited.png", "a-edited-2.png"]
        let exists: (URL) -> Bool = { existing.contains($0.lastPathComponent) }

        XCTAssertEqual(
            AnnotatedImageExporter.outputURL(for: folder.appendingPathComponent("a-edited.png"), fileExists: exists).lastPathComponent,
            "a-edited-3.png"
        )
        XCTAssertEqual(
            AnnotatedImageExporter.outputURL(for: folder.appendingPathComponent("a-edited-2.png"), fileExists: { _ in false }).lastPathComponent,
            "a-edited.png"
        )
        XCTAssertEqual(
            AnnotatedImageExporter.outputURL(for: folder.appendingPathComponent("-edited.png"), fileExists: { _ in false }).lastPathComponent,
            "-edited-edited.png"
        )
    }

    func testSaveAndCopyKeepDPI() throws {
        let source = temporaryDirectory.appendingPathComponent("shot.png")
        try Data("original".utf8).write(to: source)
        let image = TestImages.solid(width: 20, height: 10)

        let saved = try AnnotatedImageExporter.save(image, nextTo: source, dpi: 144)
        XCTAssertEqual(AnnotationDocument.loadDPI(at: saved), 144)

        let pasteboard = NSPasteboard(name: NSPasteboard.Name("FloatPeekTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(AnnotatedImageExporter.copyToPasteboard(image, dpi: 144, pasteboard: pasteboard))

        XCTAssertEqual(try dpi(of: XCTUnwrap(pasteboard.data(forType: .png))), 144)
        XCTAssertEqual(try dpi(of: XCTUnwrap(pasteboard.data(forType: .tiff))), 144, accuracy: 0.5)
    }

    func testCopyWithoutDPIKeepsPreviousBehavior() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("FloatPeekTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(AnnotatedImageExporter.copyToPasteboard(TestImages.solid(width: 8, height: 8), pasteboard: pasteboard))

        let pngDPI = try dpiIfPresent(of: XCTUnwrap(pasteboard.data(forType: .png)))
        XCTAssertTrue(pngDPI == nil || pngDPI == 72)
        let tiff = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(pasteboard.data(forType: .tiff))))
        XCTAssertEqual(tiff.size.width, 8)
    }

    func testOverwriteKeepsFormatAndDPI() throws {
        let png = temporaryDirectory.appendingPathComponent("shot.png")
        let jpg = temporaryDirectory.appendingPathComponent("shot.JPG")
        try Data("original".utf8).write(to: png)
        try Data("original".utf8).write(to: jpg)
        let image = TestImages.solid(width: 20, height: 10)

        try AnnotatedImageExporter.overwrite(image, at: png, dpi: 144)
        try AnnotatedImageExporter.overwrite(image, at: jpg, dpi: 144)

        XCTAssertEqual(try type(of: Data(contentsOf: png)), UTType.png.identifier)
        XCTAssertEqual(try type(of: Data(contentsOf: jpg)), UTType.jpeg.identifier)
        XCTAssertEqual(AnnotationDocument.loadDPI(at: png), 144)
        XCTAssertEqual(AnnotationDocument.loadDPI(at: jpg), 144)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: temporaryDirectory.path).count, 2)
    }

    func testFileFormatForExtension() {
        XCTAssertEqual(AnnotatedImageExporter.fileFormat(forExtension: "PNG"), .png)
        XCTAssertEqual(AnnotatedImageExporter.fileFormat(forExtension: "jpeg"), .jpeg)
        XCTAssertEqual(AnnotatedImageExporter.fileFormat(forExtension: "jpg"), .jpeg)
        XCTAssertNil(AnnotatedImageExporter.fileFormat(forExtension: "heic"))
    }

    func testFilledRectangleIsOpaque() throws {
        let image = TestImages.solid(width: 100, height: 100)
        let metrics = AnnotationMetrics(imageSize: CGSize(width: 100, height: 100))
        let fill = Annotation(
            kind: .filledRectangle,
            start: CGPoint(x: 20, y: 20),
            end: CGPoint(x: 80, y: 80),
            color: .black,
            strokeWidth: .medium
        )

        let rendered = try XCTUnwrap(AnnotatedImageExporter.render(image: image, annotations: [fill], metrics: metrics))

        // 影や透けがなく、選んだ色そのもので塗られている
        let center = try pixel(in: rendered, x: 50, y: 50)
        let expected = AnnotationColor.black.components
        XCTAssertEqual(Double(center.red), Double(expected.red * 255), accuracy: 2)
        XCTAssertEqual(Double(center.green), Double(expected.green * 255), accuracy: 2)
        XCTAssertEqual(Double(center.blue), Double(expected.blue * 255), accuracy: 2)
        let outside = try pixel(in: rendered, x: 5, y: 5)
        XCTAssertGreaterThan(outside.green, 200)
    }

    private func dpiIfPresent(of data: Data) throws -> CGFloat? {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return (properties?[kCGImagePropertyDPIWidth] as? NSNumber).map { CGFloat($0.doubleValue) }
    }

    private func dpi(of data: Data) throws -> CGFloat {
        try XCTUnwrap(dpiIfPresent(of: data))
    }

    private func type(of data: Data) throws -> String? {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        return CGImageSourceGetType(source) as String?
    }

    /// 左上原点の座標で画素の RGB を取り出す
    private func pixel(in image: CGImage, x: Int, y: Int) throws -> (red: UInt8, green: UInt8, blue: UInt8) {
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
        // CGContext は左下原点なので、対象の画素が (0, 0) に来るよう画像をずらして描く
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

    func testJPEGDataHasDPIAndSize() throws {
        let image = TestImages.solid(width: 20, height: 10)
        let data = try XCTUnwrap(AnnotatedImageExporter.imageData(from: image, format: .jpeg, dpi: 144))
        XCTAssertEqual(Array(data.prefix(2)), [0xFF, 0xD8])

        let url = temporaryDirectory.appendingPathComponent("shot.jpg")
        try data.write(to: url)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.jpeg.identifier)
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(decoded.width, 20)
        XCTAssertEqual(decoded.height, 10)
        XCTAssertEqual(AnnotationDocument.loadDPI(at: url), 144)
    }

    func testSaveScreenshotUsesFormatAndTemplate() throws {
        let image = TestImages.solid(width: 20, height: 10)

        let first = try AnnotatedImageExporter.saveScreenshot(
            image, in: temporaryDirectory, date: Date(), dpi: 72, format: .jpeg, template: "Cap {seq}"
        )
        let second = try AnnotatedImageExporter.saveScreenshot(
            image, in: temporaryDirectory, date: Date(), dpi: 72, format: .jpeg, template: "Cap {seq}"
        )

        XCTAssertEqual(first.lastPathComponent, "Cap 001.jpg")
        XCTAssertEqual(second.lastPathComponent, "Cap 002.jpg")
    }

    // MARK: - 上書き前の元ファイルの確認

    func testSourceIdentityDetectsReplacedRenamedAndDeletedFiles() throws {
        let source = temporaryDirectory.appendingPathComponent("shot.png")
        try Data([1, 2, 3]).write(to: source)
        let opened = SourceFileIdentity.current(of: source)
        XCTAssertNotNil(opened)

        XCTAssertTrue(ImageEditorSession.canOverwriteSource(
            openedIdentity: opened,
            currentIdentity: .current(of: source)
        ))

        // 同じ名前の新しい撮影で置き換わった（別ファイルの書き込み）
        try Data([4, 5, 6]).write(to: source, options: .atomic)
        XCTAssertFalse(ImageEditorSession.canOverwriteSource(
            openedIdentity: opened,
            currentIdentity: .current(of: source)
        ))

        // 名前を変えた・ゴミ箱へ移した
        let refreshed = SourceFileIdentity.current(of: source)
        try FileManager.default.moveItem(at: source, to: temporaryDirectory.appendingPathComponent("login.png"))
        XCTAssertNil(SourceFileIdentity.current(of: source))
        XCTAssertFalse(ImageEditorSession.canOverwriteSource(
            openedIdentity: refreshed,
            currentIdentity: .current(of: source)
        ))
        XCTAssertFalse(ImageEditorSession.canOverwriteSource(openedIdentity: nil, currentIdentity: refreshed))
    }
}

import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import XCTest
@testable import FloatPeek

@MainActor
final class QRCodeReaderTests: XCTestCase {
    private var pasteboard: NSPasteboard!

    override func setUp() {
        super.setUp()
        pasteboard = NSPasteboard(name: NSPasteboard.Name("FloatPeekTests-\(UUID().uuidString)"))
    }

    override func tearDown() {
        pasteboard.releaseGlobally()
        pasteboard = nil
        super.tearDown()
    }

    // MARK: - 読み取り

    func testDecodesSingleQRCode() throws {
        let text = "https://example.com/path?query=1&lang=ja"
        let image = try makeCanvas(size: 400, placements: [(text, CGPoint(x: 60, y: 60), 8)])

        XCTAssertEqual(try QRCodeReader.decode(image), [text])
    }

    func testDecodesJapaneseText() throws {
        let text = "こんにちは、FloatPeek"
        let image = try makeCanvas(size: 400, placements: [(text, CGPoint(x: 60, y: 60), 8)])

        XCTAssertEqual(try QRCodeReader.decode(image), [text])
    }

    func testReturnsMultipleQRCodesFromTopToBottomThenLeftToRight() throws {
        let image = try makeCanvas(
            size: 900,
            placements: [
                ("bottom-left", CGPoint(x: 60, y: 520), 8),
                ("top-right", CGPoint(x: 520, y: 60), 8),
                ("top-left", CGPoint(x: 60, y: 60), 8)
            ]
        )

        XCTAssertEqual(try QRCodeReader.decode(image), ["top-left", "top-right", "bottom-left"])
    }

    func testReturnsEmptyArrayWhenNoQRCodeExists() throws {
        let image = try makeCanvas(size: 300, placements: [])

        XCTAssertEqual(try QRCodeReader.decode(image), [])
    }

    func testDecodesInvertedQRCode() throws {
        let text = "inverted"
        let image = try XCTUnwrap(invert(try makeCanvas(size: 400, placements: [(text, CGPoint(x: 60, y: 60), 8)])))

        XCTAssertEqual(try QRCodeReader.decode(image), [text])
    }

    func testDecodesSmallQRCode() throws {
        let text = "small"
        let image = try makeCanvas(size: 200, placements: [(text, CGPoint(x: 70, y: 70), 2)])

        XCTAssertEqual(try QRCodeReader.decode(image), [text])
    }

    func testDecodesSmallInvertedQRCode() throws {
        let text = "small inverted"
        let image = try XCTUnwrap(invert(try makeCanvas(size: 200, placements: [(text, CGPoint(x: 60, y: 60), 2)])))

        XCTAssertEqual(try QRCodeReader.decode(image), [text])
    }

    func testReadingOrderIsStableForStaircaseLayout() {
        // 右上がりの階段状。許容差つきの比較だと A<B, B<C, C<A の循環になる配置
        let boxes = [
            CGRect(x: 0.1, y: 0.30, width: 0.2, height: 0.2), // A: maxY 0.50
            CGRect(x: 0.4, y: 0.38, width: 0.2, height: 0.2), // B: maxY 0.58
            CGRect(x: 0.7, y: 0.46, width: 0.2, height: 0.2)  // C: maxY 0.66
        ]

        // C を先頭にした行に B が入り、A は次の行になる
        XCTAssertEqual(QRCodeReader.readingOrder(of: boxes), [1, 2, 0])
        XCTAssertEqual(QRCodeReader.readingOrder(of: boxes.reversed()), [1, 0, 2])
    }

    func testReadingOrderGroupsRowsThenSortsLeftToRight() {
        let boxes = [
            CGRect(x: 0.6, y: 0.10, width: 0.2, height: 0.2), // 下段・右
            CGRect(x: 0.6, y: 0.62, width: 0.2, height: 0.2), // 上段・右（少し低い）
            CGRect(x: 0.1, y: 0.10, width: 0.2, height: 0.2), // 下段・左
            CGRect(x: 0.1, y: 0.65, width: 0.2, height: 0.2)  // 上段・左
        ]

        XCTAssertEqual(QRCodeReader.readingOrder(of: boxes), [3, 1, 2, 0])
    }

    // MARK: - コピー

    func testCopyWritesOnlyPlainText() {
        XCTAssertTrue(QRCodeReader.copy("https://example.com", to: pasteboard))

        XCTAssertEqual(pasteboard.string(forType: .string), "https://example.com")
        // macOS が互換用の型名を自動で足すので、画像や書式付きの型が入らないことだけを確かめる
        let types = Set(pasteboard.types ?? [])
        XCTAssertTrue(types.isDisjoint(with: [.png, .tiff, .rtf, .html, .fileURL]))
    }

    func testCopyIgnoresEmptyText() {
        pasteboard.clearContents()
        pasteboard.setString("before", forType: .string)

        XCTAssertFalse(QRCodeReader.copy("", to: pasteboard))
        XCTAssertEqual(pasteboard.string(forType: .string), "before")
    }

    func testTextViewCopiesAllTextWithoutSelection() {
        var copiedCount = 0
        let textView = makeTextView(text: "first\n\nsecond") { copiedCount += 1 }

        textView.copy(nil)

        XCTAssertEqual(pasteboard.string(forType: .string), "first\n\nsecond")
        XCTAssertEqual(copiedCount, 1)
    }

    func testTextViewCopiesOnlySelectedText() {
        var copiedCount = 0
        let textView = makeTextView(text: "first\n\nsecond") { copiedCount += 1 }
        textView.setSelectedRange(NSRange(location: 7, length: 6))

        textView.copy(nil)

        XCTAssertEqual(pasteboard.string(forType: .string), "second")
        XCTAssertEqual(copiedCount, 1)
    }

    func testTextViewClosesOnCancelOperation() {
        var closedCount = 0
        let textView = makeTextView(text: "text") {}
        textView.onClose = { closedCount += 1 }

        textView.cancelOperation(nil)

        XCTAssertEqual(closedCount, 1)
    }

    func testTextViewKeepsFocusOnTab() {
        let textView = makeTextView(text: "text") {}
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 100),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        window.contentView = textView
        XCTAssertTrue(window.makeFirstResponder(textView))

        textView.insertTab(nil)
        textView.insertBacktab(nil)

        XCTAssertTrue(window.firstResponder === textView)
    }

    // MARK: - 補助

    private func makeTextView(text: String, onCopied: @escaping () -> Void) -> QRCodeNSTextView {
        let textView = QRCodeNSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        textView.isEditable = false
        textView.string = text
        textView.pasteboard = pasteboard
        textView.onCopied = onCopied
        return textView
    }

    /// 白い正方形の画像に、指定した位置（左上原点）と1モジュールの画素数で QR コードを描く
    private func makeCanvas(size: Int, placements: [(String, CGPoint, CGFloat)]) throws -> CGImage {
        let context = try XCTUnwrap(
            CGContext(
                data: nil,
                width: size,
                height: size,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        context.interpolationQuality = .none

        for (text, origin, moduleScale) in placements {
            let code = try makeQRCode(text, moduleScale: moduleScale)
            let rect = CGRect(
                x: origin.x,
                y: CGFloat(size) - origin.y - CGFloat(code.height),
                width: CGFloat(code.width),
                height: CGFloat(code.height)
            )
            context.draw(code, in: rect)
        }
        return try XCTUnwrap(context.makeImage())
    }

    private func makeQRCode(_ text: String, moduleScale: CGFloat) throws -> CGImage {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        let output = try XCTUnwrap(filter.outputImage)
            .transformed(by: CGAffineTransform(scaleX: moduleScale, y: moduleScale))
        return try XCTUnwrap(CIContext().createCGImage(output, from: output.extent.integral))
    }

    private func invert(_ image: CGImage) -> CGImage? {
        let input = CIImage(cgImage: image)
        let filter = CIFilter.colorInvert()
        filter.inputImage = input
        guard let output = filter.outputImage else {
            return nil
        }
        return CIContext().createCGImage(output, from: input.extent)
    }
}

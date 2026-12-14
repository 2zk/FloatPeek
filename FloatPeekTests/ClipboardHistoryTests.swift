import AppKit
import Carbon
import XCTest
@testable import FloatPeek

@MainActor
final class ClipboardHistoryTests: XCTestCase {
    private var directory: URL!
    private var pasteboards: [NSPasteboard] = []

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipboardHistoryTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        pasteboards.forEach { $0.releaseGlobally() }
        pasteboards = []
        super.tearDown()
    }

    // MARK: - 保存

    func testAddingSameTextMovesItToTopWithoutDuplicating() {
        let store = ClipboardHistoryStore(directory: directory)
        store.addText("first", date: Date(timeIntervalSince1970: 1))
        store.addText("second", date: Date(timeIntervalSince1970: 2))
        store.addText("first", date: Date(timeIntervalSince1970: 3))

        XCTAssertEqual(store.textClips.map(\.text), ["first", "second"])
        XCTAssertEqual(store.textClips[0].copiedAt, Date(timeIntervalSince1970: 3))
    }

    func testBlankTextIsNotRecorded() {
        let store = ClipboardHistoryStore(directory: directory)
        store.addText("  \n\t")

        XCTAssertTrue(store.textClips.isEmpty)
    }

    func testTextLimitRemovesOldestItems() {
        let store = ClipboardHistoryStore(directory: directory)
        store.setLimits(text: 2, image: 1)
        store.addText("a")
        store.addText("b")
        store.addText("c")

        XCTAssertEqual(store.textClips.map(\.text), ["c", "b"])
    }

    func testLimitsAreClamped() {
        XCTAssertEqual(ClipboardHistoryStore.clampedTextLimit(0), 1)
        XCTAssertEqual(ClipboardHistoryStore.clampedTextLimit(10_000), 500)
        XCTAssertEqual(ClipboardHistoryStore.clampedImageLimit(-3), 1)
        XCTAssertEqual(ClipboardHistoryStore.clampedImageLimit(1_000), 200)
    }

    func testImagesAreDeduplicatedAndOldFilesRemovedOverLimit() throws {
        let store = ClipboardHistoryStore(directory: directory)
        store.setLimits(text: 10, image: 2)
        let red = try preparedImage(color: .red)
        let green = try preparedImage(color: .green)
        let blue = try preparedImage(color: .blue)

        XCTAssertTrue(store.addImage(red))
        let redURL = store.imageURL(for: store.imageClips[0])
        XCTAssertTrue(store.addImage(green))
        XCTAssertTrue(store.addImage(red))
        XCTAssertEqual(store.imageClips.count, 2, "同じ画像は重ねて記録しない")
        XCTAssertEqual(store.imageClips[0].sha256, red.sha256)

        XCTAssertTrue(store.addImage(blue))
        XCTAssertEqual(store.imageClips.map(\.sha256), [blue.sha256, red.sha256])
        XCTAssertTrue(FileManager.default.fileExists(atPath: redURL.path))
        XCTAssertEqual(imageFileCount(), 2, "上限を超えた画像はファイルも消す")
        XCTAssertEqual(store.imageClips[0].pixelWidth, 4)
        XCTAssertEqual(store.imageClips[0].pixelHeight, 3)
    }

    func testHistoryIsReloadedFromDisk() throws {
        let store = ClipboardHistoryStore(directory: directory)
        store.addText("saved")
        XCTAssertTrue(store.addImage(try preparedImage(color: .red)))

        let reloaded = ClipboardHistoryStore(directory: directory)

        XCTAssertEqual(reloaded.textClips, store.textClips)
        XCTAssertEqual(reloaded.imageClips, store.imageClips)
    }

    func testReloadDropsMissingAndUnknownImageFiles() throws {
        let store = ClipboardHistoryStore(directory: directory)
        XCTAssertTrue(store.addImage(try preparedImage(color: .red)))
        try FileManager.default.removeItem(at: store.imageURL(for: store.imageClips[0]))
        let strayURL = store.imagesDirectory.appendingPathComponent("stray.png")
        try Data([0]).write(to: strayURL)

        let reloaded = ClipboardHistoryStore(directory: directory)

        XCTAssertTrue(reloaded.imageClips.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: strayURL.path))
    }

    func testRemoveAllClearsTextImagesAndFiles() throws {
        let store = ClipboardHistoryStore(directory: directory)
        store.addText("text")
        XCTAssertTrue(store.addImage(try preparedImage(color: .red)))

        store.removeAll()

        XCTAssertTrue(store.textClips.isEmpty)
        XCTAssertTrue(store.imageClips.isEmpty)
        XCTAssertEqual(imageFileCount(), 0)
        XCTAssertTrue(ClipboardHistoryStore(directory: directory).textClips.isEmpty)
    }

    func testTextPreviewJoinsLines() {
        let clip = TextClip(id: UUID(), text: "  first line\n\n  second  \n", copiedAt: Date())

        XCTAssertEqual(clip.preview, "first line second")
    }

    // MARK: - 記録する内容の判定

    func testTextIsPreferredOverImage() throws {
        let pasteboard = makePasteboard()
        pasteboard.declareTypes([.string, .png], owner: nil)
        pasteboard.setString("cell", forType: .string)
        pasteboard.setData(try preparedImage(color: .red).pngData, forType: .png)

        XCTAssertEqual(ClipboardMonitor.content(of: pasteboard), .text("cell"))
    }

    func testImageIsRecordedWhenThereIsNoText() throws {
        let pasteboard = makePasteboard()
        let pngData = try preparedImage(color: .red).pngData
        pasteboard.declareTypes([.png], owner: nil)
        pasteboard.setData(pngData, forType: .png)

        XCTAssertEqual(ClipboardMonitor.content(of: pasteboard), .image(pngData))
    }

    func testConcealedItemsAndFilesAreNotRecorded() {
        let concealed = makePasteboard()
        let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        concealed.declareTypes([.string, concealedType], owner: nil)
        concealed.setString("password", forType: .string)
        concealed.setString("", forType: concealedType)
        XCTAssertNil(ClipboardMonitor.content(of: concealed))

        let file = makePasteboard()
        file.declareTypes([.fileURL, .string], owner: nil)
        file.setString(URL(fileURLWithPath: "/tmp/a.png").absoluteString, forType: .fileURL)
        file.setString("a.png", forType: .string)
        XCTAssertNil(ClipboardMonitor.content(of: file))
    }

    func testMonitorRecordsChangesButNotOwnWrites() {
        let pasteboard = makePasteboard()
        let store = ClipboardHistoryStore(directory: directory)
        let monitor = ClipboardMonitor(pasteboard: pasteboard, store: store)

        pasteboard.clearContents()
        pasteboard.setString("copied", forType: .string)
        monitor.checkForChanges()
        XCTAssertEqual(store.textClips.map(\.text), ["copied"])

        pasteboard.clearContents()
        pasteboard.setString("restored", forType: .string)
        monitor.ignoreCurrentChange()
        monitor.checkForChanges()
        XCTAssertEqual(store.textClips.map(\.text), ["copied"])
    }

    // MARK: - 貼り付け

    func testPasteWithoutAccessibilityOnlyCopiesAndAsksForPermission() {
        let pasteboard = makePasteboard()
        let store = ClipboardHistoryStore(directory: directory)
        store.addText("older")
        store.addText("newer")
        let monitor = ClipboardMonitor(pasteboard: pasteboard, store: store)
        let permission = TestAccessibilityPermission(isTrusted: false)
        var pasteKeyCount = 0
        let paster = ClipboardPaster(
            pasteboard: pasteboard,
            store: store,
            monitor: monitor,
            accessibility: permission,
            sendPasteKey: { pasteKeyCount += 1 }
        )

        let older = ClipboardHistoryItem.text(store.textClips[1])
        XCTAssertEqual(paster.paste(older), .copiedOnly)

        XCTAssertEqual(pasteboard.string(forType: .string), "older")
        XCTAssertEqual(store.textClips.map(\.text), ["older", "newer"], "貼り付けた項目は先頭へ移す")
        XCTAssertEqual(permission.requestCount, 1)
        monitor.checkForChanges()
        XCTAssertEqual(store.textClips.count, 2, "書き戻しは新しいコピーとして記録しない")
        XCTAssertEqual(pasteKeyCount, 0)
    }

    func testPasteWithAccessibilitySendsPasteKey() throws {
        let pasteboard = makePasteboard()
        let store = ClipboardHistoryStore(directory: directory)
        XCTAssertTrue(store.addImage(try preparedImage(color: .red)))
        let sentPasteKey = expectation(description: "⌘V を送る")
        let paster = ClipboardPaster(
            pasteboard: pasteboard,
            store: store,
            monitor: ClipboardMonitor(pasteboard: pasteboard, store: store),
            accessibility: TestAccessibilityPermission(isTrusted: true),
            sendPasteKey: { sentPasteKey.fulfill() }
        )

        XCTAssertEqual(paster.paste(.image(store.imageClips[0])), .pasted)

        XCTAssertNotNil(pasteboard.data(forType: .png))
        XCTAssertNotNil(pasteboard.data(forType: .tiff))
        wait(for: [sentPasteKey], timeout: 1)
    }

    // MARK: - 位置

    func testAXRectIsConvertedToCocoaCoordinates() {
        let rect = CaretLocator.cocoaRect(
            fromAXRect: CGRect(x: 100, y: 200, width: 2, height: 18),
            primaryScreenHeight: 1_000
        )

        XCTAssertEqual(rect, CGRect(x: 100, y: 782, width: 2, height: 18))
    }

    func testPanelIsPlacedBelowCaret() {
        let origin = CaretLocator.panelOrigin(
            anchor: CGRect(x: 100, y: 700, width: 2, height: 18),
            panelSize: CGSize(width: 360, height: 420),
            visibleFrame: CGRect(x: 0, y: 0, width: 1_440, height: 900)
        )

        XCTAssertEqual(origin, CGPoint(x: 100, y: 276))
    }

    func testPanelMovesAboveCaretNearBottomAndStaysOnScreen() {
        let origin = CaretLocator.panelOrigin(
            anchor: CGRect(x: 1_400, y: 100, width: 2, height: 18),
            panelSize: CGSize(width: 360, height: 420),
            visibleFrame: CGRect(x: 0, y: 0, width: 1_440, height: 900)
        )

        XCTAssertEqual(origin, CGPoint(x: 1_080, y: 122))
    }

    func testPanelFallsBackToBottomWhenNeitherSideFits() {
        let origin = CaretLocator.panelOrigin(
            anchor: CGRect(x: 0, y: 300, width: 2, height: 18),
            panelSize: CGSize(width: 360, height: 420),
            visibleFrame: CGRect(x: 0, y: 0, width: 800, height: 600)
        )

        XCTAssertEqual(origin, CGPoint(x: 0, y: 0))
    }

    // MARK: - ポップアップの操作

    func testKeysMapToActions() throws {
        XCTAssertEqual(ClipboardHistoryKey.key(for: try keyEvent(kVK_DownArrow)), .down)
        XCTAssertEqual(ClipboardHistoryKey.key(for: try keyEvent(kVK_Tab)), .switchKind(forward: true))
        XCTAssertEqual(
            ClipboardHistoryKey.key(for: try keyEvent(kVK_Tab, modifiers: .shift)),
            .switchKind(forward: false)
        )
        XCTAssertEqual(ClipboardHistoryKey.key(for: try keyEvent(kVK_Return)), .choose)
        XCTAssertEqual(ClipboardHistoryKey.key(for: try keyEvent(kVK_ANSI_3)), .number(3))
        XCTAssertEqual(ClipboardHistoryKey.key(for: try keyEvent(kVK_Delete, modifiers: .command)), .delete)
        XCTAssertNil(ClipboardHistoryKey.key(for: try keyEvent(kVK_Delete)), "⌘ なしの削除キーでは消さない")
        XCTAssertNil(ClipboardHistoryKey.key(for: try keyEvent(kVK_ANSI_A)))
    }

    func testViewModelMovesSelectionSwitchesTabsAndChooses() {
        let store = ClipboardHistoryStore(directory: directory)
        store.addText("a")
        store.addText("b")
        let preferences = InMemoryPreferences()
        let viewModel = ClipboardHistoryViewModel(store: store, userDefaults: preferences)
        var chosen: [ClipboardHistoryItem] = []
        viewModel.onChoose = { chosen.append($0) }

        viewModel.handle(.down)
        viewModel.handle(.down)
        XCTAssertEqual(viewModel.selectedIndex, 1, "最後の項目より先へは進まない")
        viewModel.handle(.choose)
        viewModel.handle(.number(1))
        XCTAssertEqual(chosen.map(\.id), [store.textClips[1].id, store.textClips[0].id])

        viewModel.handle(.switchKind(forward: true))
        XCTAssertEqual(viewModel.kind, .image)
        XCTAssertEqual(viewModel.selectedIndex, 0)
        XCTAssertEqual(AppSettings.loadClipboardHistoryLastKind(from: preferences), .image)
        viewModel.handle(.choose)
        XCTAssertEqual(chosen.count, 2, "空のタブでは何も選ばない")
    }

    func testDeletingLastItemKeepsSelectionInRange() {
        let store = ClipboardHistoryStore(directory: directory)
        store.addText("a")
        store.addText("b")
        let viewModel = ClipboardHistoryViewModel(store: store, userDefaults: InMemoryPreferences())
        viewModel.handle(.down)

        viewModel.handle(.delete)

        XCTAssertEqual(store.textClips.map(\.text), ["b"])
        XCTAssertEqual(viewModel.selectedIndex, 0)
    }

    // MARK: - Helpers

    private func makePasteboard() -> NSPasteboard {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("FloatPeekTests-\(UUID().uuidString)"))
        pasteboards.append(pasteboard)
        return pasteboard
    }

    private func preparedImage(color: NSColor) throws -> PreparedClipboardImage {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 4,
            pixelsHigh: 3,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        // 色ごとに画素の値を変え、ハッシュが別になるようにする
        let rgb = try XCTUnwrap(color.usingColorSpace(.deviceRGB))
        let pixels = try XCTUnwrap(bitmap.bitmapData)
        for index in 0..<(bitmap.bytesPerRow * bitmap.pixelsHigh / 4) {
            pixels[index * 4] = UInt8(rgb.redComponent * 255)
            pixels[index * 4 + 1] = UInt8(rgb.greenComponent * 255)
            pixels[index * 4 + 2] = UInt8(rgb.blueComponent * 255)
            pixels[index * 4 + 3] = 255
        }
        let tiffData = try XCTUnwrap(bitmap.tiffRepresentation)
        return try XCTUnwrap(PreparedClipboardImage.prepare(from: tiffData))
    }

    /// images フォルダがなければ 0
    private func imageFileCount() -> Int {
        (try? FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("images").path))?.count ?? 0
    }

    private func keyEvent(_ keyCode: Int, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: UInt16(keyCode)
        ))
    }
}

@MainActor
private final class TestAccessibilityPermission: AccessibilityPermissionProviding {
    private let trusted: Bool
    private(set) var requestCount = 0

    init(isTrusted: Bool) {
        trusted = isTrusted
    }

    func isTrusted() -> Bool {
        trusted
    }

    func requestPermission() {
        requestCount += 1
    }
}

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

    func testIgnoringDuplicatesKeepsHistoryAsIs() throws {
        let store = ClipboardHistoryStore(directory: directory)
        store.duplicateHandling = .ignore
        store.addText("first", date: Date(timeIntervalSince1970: 1))
        store.addText("second", date: Date(timeIntervalSince1970: 2))
        store.addText("first", date: Date(timeIntervalSince1970: 3))
        let red = try preparedImage(color: .red)
        XCTAssertTrue(store.addImage(red))
        XCTAssertTrue(store.addImage(try preparedImage(color: .green)))
        XCTAssertTrue(store.addImage(red))

        XCTAssertEqual(store.textClips.map(\.text), ["second", "first"])
        XCTAssertEqual(store.textClips[1].copiedAt, Date(timeIntervalSince1970: 1))
        XCTAssertEqual(store.imageClips.count, 2)
        XCTAssertNotEqual(store.imageClips[0].sha256, red.sha256)
    }

    func testKeepingDuplicatesAddsSeparateItemsWithSeparateFiles() throws {
        let store = ClipboardHistoryStore(directory: directory)
        store.duplicateHandling = .keepBoth
        store.addText("same")
        store.addText("same")
        let red = try preparedImage(color: .red)
        XCTAssertTrue(store.addImage(red))
        XCTAssertTrue(store.addImage(red))

        XCTAssertEqual(store.textClips.map(\.text), ["same", "same"])
        XCTAssertNotEqual(store.textClips[0].id, store.textClips[1].id)
        XCTAssertEqual(store.imageClips.count, 2)
        XCTAssertEqual(imageFileCount(), 2)

        store.remove(.image(store.imageClips[0]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.imageURL(for: store.imageClips[0]).path), "残した方のファイルは消さない")
    }

    func testRecordingUseMovesToTopOnlyWhenSortedByLastUsed() {
        let store = ClipboardHistoryStore(directory: directory)
        store.addText("older")
        store.addText("newer")

        store.sortOrder = .copied
        store.recordUse(of: .text(store.textClips[1]))
        XCTAssertEqual(store.textClips.map(\.text), ["newer", "older"])

        store.sortOrder = .lastUsed
        store.recordUse(of: .text(store.textClips[1]))
        XCTAssertEqual(store.textClips.map(\.text), ["older", "newer"])
    }

    func testForgettingImageRemovesEveryCopyOfIt() async throws {
        let store = ClipboardHistoryStore(directory: directory)
        store.duplicateHandling = .keepBoth
        let redData = try imageData(color: .red)
        XCTAssertTrue(store.addImage(try preparedImage(color: .red)))
        XCTAssertTrue(store.addImage(try preparedImage(color: .green)))
        XCTAssertTrue(store.addImage(try preparedImage(color: .red)))

        await store.forgetImage(matching: redData)

        XCTAssertEqual(store.imageClips.map(\.sha256), [try preparedImage(color: .green).sha256])
        XCTAssertEqual(imageFileCount(), 1)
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

        XCTAssertEqual(ClipboardMonitor.content(of: pasteboard, includesImageFiles: true), .text("cell"))
    }

    func testImageIsRecordedWhenThereIsNoText() throws {
        let pasteboard = makePasteboard()
        let pngData = try preparedImage(color: .red).pngData
        pasteboard.declareTypes([.png], owner: nil)
        pasteboard.setData(pngData, forType: .png)

        XCTAssertEqual(ClipboardMonitor.content(of: pasteboard, includesImageFiles: true), .image(pngData))
    }

    func testConcealedItemsAndFilesAreNotRecorded() {
        let concealed = makePasteboard()
        let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        concealed.declareTypes([.string, concealedType], owner: nil)
        concealed.setString("password", forType: .string)
        concealed.setString("", forType: concealedType)
        XCTAssertNil(ClipboardMonitor.content(of: concealed, includesImageFiles: true))

        let file = makePasteboard()
        file.declareTypes([.fileURL, .string], owner: nil)
        file.setString(URL(fileURLWithPath: "/tmp/a.png").absoluteString, forType: .fileURL)
        file.setString("a.png", forType: .string)
        XCTAssertNil(ClipboardMonitor.content(of: file, includesImageFiles: false))
    }

    func testFinderCopyOfImageFilesIsRecordedOnlyWhenTheOptionIsOn() throws {
        let png = try writeFile("photo.png", data: try preparedImage(color: .red).pngData)
        let text = try writeFile("notes.txt", data: Data("notes".utf8))
        let pasteboard = makePasteboard()
        copyFilesLikeFinder([text, png], to: pasteboard)

        XCTAssertEqual(
            ClipboardMonitor.content(of: pasteboard, includesImageFiles: true),
            .imageFiles([png]),
            "画像以外のファイルとファイル名の文字列は記録しない"
        )
        XCTAssertNil(ClipboardMonitor.content(of: pasteboard, includesImageFiles: false))

        let onlyText = makePasteboard()
        copyFilesLikeFinder([text], to: onlyText)
        XCTAssertNil(ClipboardMonitor.content(of: onlyText, includesImageFiles: true))
    }

    func testImageFilesAreRecordedWithFirstFileOnTop() async throws {
        let red = try writeFile("red.png", data: try preparedImage(color: .red).pngData)
        let blue = try writeFile("blue.tiff", data: try imageData(color: .blue))
        let broken = try writeFile("broken.jpg", data: Data("not an image".utf8))
        let pasteboard = makePasteboard()
        let store = ClipboardHistoryStore(directory: directory)
        let monitor = ClipboardMonitor(pasteboard: pasteboard, store: store)

        copyFilesLikeFinder([red, broken, blue], to: pasteboard)
        monitor.checkForChanges()
        await monitor.waitForPendingImages()

        XCTAssertEqual(
            store.imageClips.map(\.sha256),
            [red, blue].map { PreparedClipboardImage.prepare(contentsOf: $0)?.sha256 },
            "読めないファイルは飛ばし、最初のファイルを一番上にする"
        )

        monitor.recordsImageFiles = false
        let green = try writeFile("green.png", data: try preparedImage(color: .green).pngData)
        copyFilesLikeFinder([green], to: pasteboard)
        monitor.checkForChanges()
        await monitor.waitForPendingImages()
        XCTAssertEqual(store.imageClips.count, 2, "オフならファイルのコピーは記録しない")
    }

    func testImageFileCountPerCopyIsLimited() throws {
        let data = try preparedImage(color: .red).pngData
        let urls = try (0..<(ClipboardMonitor.maximumImageFileCount + 5)).map {
            try writeFile("image-\($0).png", data: data)
        }
        let pasteboard = makePasteboard()
        copyFilesLikeFinder(urls, to: pasteboard)

        XCTAssertEqual(
            ClipboardMonitor.imageFileURLs(on: pasteboard),
            Array(urls.prefix(ClipboardMonitor.maximumImageFileCount))
        )
    }

    func testPreparingImageFileSkipsFoldersAndMissingFiles() throws {
        let folder = directory.appendingPathComponent("folder.png", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertNil(PreparedClipboardImage.prepare(contentsOf: folder))
        XCTAssertNil(PreparedClipboardImage.prepare(contentsOf: directory.appendingPathComponent("missing.png")))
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
            sendPasteKey: { pasteKeyCount += 1 },
            pastesAfterChoosing: { true }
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

    func testPasteWithoutAutoPasteOnlyCopiesWithoutAskingForPermission() {
        let pasteboard = makePasteboard()
        let store = ClipboardHistoryStore(directory: directory)
        store.addText("only")
        let permission = TestAccessibilityPermission(isTrusted: true)
        var pasteKeyCount = 0
        let paster = ClipboardPaster(
            pasteboard: pasteboard,
            store: store,
            monitor: ClipboardMonitor(pasteboard: pasteboard, store: store),
            accessibility: permission,
            sendPasteKey: { pasteKeyCount += 1 },
            pastesAfterChoosing: { false }
        )

        XCTAssertEqual(paster.paste(.text(store.textClips[0])), .copiedOnly)

        XCTAssertEqual(pasteboard.string(forType: .string), "only")
        XCTAssertEqual(permission.requestCount, 0)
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
            sendPasteKey: { sentPasteKey.fulfill() },
            pastesAfterChoosing: { true }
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

    func testRepeatedActionKeysAreIgnoredButArrowsRepeat() throws {
        XCTAssertEqual(ClipboardHistoryKey.key(for: try keyEvent(kVK_Return, isARepeat: true)), .ignoredRepeat)
        XCTAssertEqual(ClipboardHistoryKey.key(for: try keyEvent(kVK_ANSI_1, isARepeat: true)), .ignoredRepeat)
        XCTAssertEqual(
            ClipboardHistoryKey.key(for: try keyEvent(kVK_Delete, modifiers: .command, isARepeat: true)),
            .ignoredRepeat
        )
        XCTAssertEqual(ClipboardHistoryKey.key(for: try keyEvent(kVK_DownArrow, isARepeat: true)), .down)
        XCTAssertNil(ClipboardHistoryKey.key(for: try keyEvent(kVK_ANSI_A, isARepeat: true)))
    }

    func testHoldingReturnDoesNotSkipClearConfirmation() {
        let store = ClipboardHistoryStore(directory: directory)
        store.addText("a")
        let viewModel = ClipboardHistoryViewModel(store: store, userDefaults: InMemoryPreferences())
        viewModel.prepareForDisplay()
        viewModel.handle(.down)

        viewModel.handle(.choose)
        viewModel.handle(.ignoredRepeat)

        XCTAssertTrue(viewModel.isConfirmingClear)
        XCTAssertEqual(store.textClips.count, 1, "長押しのリピートでは消さない")
    }

    func testSelectionFollowsItemWhenHistoryChangesWhileOpen() throws {
        let store = ClipboardHistoryStore(directory: directory)
        store.addText("a")
        store.addText("b")
        store.addText("c")
        let viewModel = ClipboardHistoryViewModel(store: store, userDefaults: InMemoryPreferences())
        viewModel.prepareForDisplay()
        viewModel.handle(.down)
        let selected = viewModel.selectedItem
        XCTAssertEqual(selected, .text(store.textClips[1]))

        store.addText("late copy")
        drainMainRunLoop()
        XCTAssertEqual(viewModel.selectedItem, selected, "遅れて届いたコピーで別の項目へずれない")

        store.remove(.text(store.textClips[3]))
        store.remove(try XCTUnwrap(selected))
        drainMainRunLoop()
        XCTAssertNotNil(viewModel.selectedItem, "選んでいた項目が消えても「履歴を消去」の行へは移さない")
    }

    func testOpeningPanelOrPastingRecordsPendingCopyFirst() {
        let pasteboard = makePasteboard()
        let store = ClipboardHistoryStore(directory: directory)
        store.addText("older")
        let monitor = ClipboardMonitor(pasteboard: pasteboard, store: store)
        monitor.start()
        defer { monitor.stop() }
        let paster = ClipboardPaster(
            pasteboard: pasteboard,
            store: store,
            monitor: monitor,
            accessibility: TestAccessibilityPermission(isTrusted: true),
            sendPasteKey: {},
            pastesAfterChoosing: { false }
        )

        // 0.5 秒ごとの確認より前に、別のアプリで新しくコピーした
        pasteboard.clearContents()
        pasteboard.setString("just copied", forType: .string)
        paster.paste(.text(store.textClips[0]))

        XCTAssertTrue(store.textClips.contains { $0.text == "just copied" }, "書き戻しで取りこぼさない")
        XCTAssertEqual(pasteboard.string(forType: .string), "older")
    }

    func testViewModelMovesSelectionSwitchesTabsAndChooses() {
        let store = ClipboardHistoryStore(directory: directory)
        store.addText("a")
        store.addText("b")
        let preferences = InMemoryPreferences()
        var options = ClipboardHistoryOptions()
        options.showsClearHistoryItem = false
        let viewModel = ClipboardHistoryViewModel(store: store, userDefaults: preferences, options: options)
        var chosen: [ClipboardHistoryItem] = []
        viewModel.onChoose = { chosen.append($0) }
        viewModel.prepareForDisplay()
        XCTAssertEqual(viewModel.selectedIndex, 0, "開いたときは先頭を選ぶ")

        viewModel.handle(.down)
        viewModel.handle(.down)
        XCTAssertEqual(viewModel.selectedIndex, 1, "最後の項目より先へは進まない")
        viewModel.handle(.choose)
        viewModel.handle(.number(1))
        XCTAssertEqual(chosen.map(\.id), [store.textClips[1].id, store.textClips[0].id])

        viewModel.handle(.switchKind(forward: true))
        XCTAssertEqual(viewModel.kind, .image)
        XCTAssertNil(viewModel.selectedIndex, "空のタブでは何も選ばない")
        XCTAssertEqual(AppSettings.loadClipboardHistoryLastKind(from: preferences), .image)
        viewModel.handle(.choose)
        XCTAssertEqual(chosen.count, 2, "空のタブでは何も選ばない")
    }

    func testDeletingLastItemKeepsSelectionInRange() {
        let store = ClipboardHistoryStore(directory: directory)
        store.addText("a")
        store.addText("b")
        let viewModel = ClipboardHistoryViewModel(store: store, userDefaults: InMemoryPreferences())
        viewModel.prepareForDisplay()
        viewModel.handle(.down)

        viewModel.handle(.delete)

        XCTAssertEqual(store.textClips.map(\.text), ["b"])
        XCTAssertEqual(viewModel.selectedIndex, 0, "「履歴を消去」の行ではなく、残った項目を選ぶ")
    }

    func testSelectionStartsEmptyWhenOptionIsOffAndUpMovesToLastItem() {
        let store = ClipboardHistoryStore(directory: directory)
        store.addText("a")
        store.addText("b")
        var options = ClipboardHistoryOptions()
        options.selectsFirstItemOnOpen = false
        let viewModel = ClipboardHistoryViewModel(store: store, userDefaults: InMemoryPreferences(), options: options)

        viewModel.prepareForDisplay()
        XCTAssertNil(viewModel.selectedIndex)
        viewModel.handle(.up)

        XCTAssertEqual(viewModel.selectedItem?.id, ClipboardHistoryItem.text(store.textClips[1]).id, "一番下の項目へ移る（「履歴を消去」は飛ばす）")
    }

    func testFoldersOpenAndCloseWithArrowKeysAndFallBackToTabSwitching() {
        let store = ClipboardHistoryStore(directory: directory)
        for index in 0..<5 {
            store.addText("item \(index)")
        }
        var options = ClipboardHistoryOptions()
        options.inlineItemCount = 2
        options.folderItemCount = 2
        let viewModel = ClipboardHistoryViewModel(store: store, userDefaults: InMemoryPreferences(), options: options)
        viewModel.prepareForDisplay()

        viewModel.handle(.down)
        viewModel.handle(.down)
        XCTAssertEqual(viewModel.selectedRow, .folder(range: 2..<4, isExpanded: false))

        viewModel.handle(.right)
        XCTAssertEqual(viewModel.selectedRow, .folder(range: 2..<4, isExpanded: true))
        viewModel.handle(.down)
        XCTAssertEqual(viewModel.selectedItem, .text(store.textClips[2]))

        viewModel.handle(.left)
        XCTAssertEqual(viewModel.selectedRow, .folder(range: 2..<4, isExpanded: false), "中の項目からもフォルダを閉じる")

        viewModel.handle(.choose)
        XCTAssertEqual(viewModel.expandedFolderStarts, [2], "Return でも開く")

        viewModel.handle(.up)
        viewModel.handle(.right)
        XCTAssertEqual(viewModel.kind, .image, "フォルダ以外では → でタブを切り替える")
        XCTAssertTrue(viewModel.expandedFolderStarts.isEmpty, "タブを替えたらフォルダを閉じる")
    }

    func testNumberKeysFollowOptions() {
        let store = ClipboardHistoryStore(directory: directory)
        store.addText("a")
        store.addText("b")
        var options = ClipboardHistoryOptions()
        options.numbersStartAtZero = true
        let viewModel = ClipboardHistoryViewModel(store: store, userDefaults: InMemoryPreferences(), options: options)
        var chosen: [ClipboardHistoryItem] = []
        viewModel.onChoose = { chosen.append($0) }

        viewModel.handle(.number(0))
        XCTAssertEqual(chosen, [.text(store.textClips[0])], "0 から数える")

        viewModel.options.usesNumberKeys = false
        XCTAssertTrue(viewModel.handle(.number(1)), "使わない設定でもキーはパネルで止める")
        XCTAssertEqual(chosen.count, 1)
    }

    func testClearHistoryAsksFirstThenClearsEverythingAndCloses() throws {
        let store = ClipboardHistoryStore(directory: directory)
        store.addText("a")
        XCTAssertTrue(store.addImage(try preparedImage(color: .red)))
        let viewModel = ClipboardHistoryViewModel(store: store, userDefaults: InMemoryPreferences())
        var closeCount = 0
        viewModel.onClose = { closeCount += 1 }
        viewModel.prepareForDisplay()

        viewModel.handle(.down)
        XCTAssertEqual(viewModel.selectedRow, .clearHistory)
        viewModel.handle(.choose)
        XCTAssertTrue(viewModel.isConfirmingClear)
        viewModel.handle(.close)
        XCTAssertFalse(viewModel.isConfirmingClear, "esc は確認だけを閉じる")
        XCTAssertEqual(closeCount, 0)
        XCTAssertEqual(store.textClips.count, 1)

        viewModel.handle(.choose)
        viewModel.handle(.choose)
        XCTAssertTrue(store.textClips.isEmpty)
        XCTAssertTrue(store.imageClips.isEmpty, "画像の履歴も消す")
        XCTAssertEqual(closeCount, 1)
    }

    func testClearHistoryWithoutConfirmationClearsImmediately() {
        let store = ClipboardHistoryStore(directory: directory)
        store.addText("a")
        var options = ClipboardHistoryOptions()
        options.confirmsBeforeClearing = false
        let viewModel = ClipboardHistoryViewModel(store: store, userDefaults: InMemoryPreferences(), options: options)

        viewModel.activate(.clearHistory)

        XCTAssertFalse(viewModel.isConfirmingClear)
        XCTAssertTrue(store.textClips.isEmpty)
    }

    // MARK: - 一覧の行

    func testRowsGroupItemsBeyondTopLevelIntoFolders() {
        let items = makeTextItems(count: 25)

        let rows = ClipboardHistoryRow.rows(
            for: items,
            inlineCount: 10,
            folderSize: 10,
            expandedFolderStarts: [20],
            includesClearHistory: true
        )

        XCTAssertEqual(rows.count, 10 + 1 + 1 + 5 + 1)
        XCTAssertEqual(rows[9], .item(items[9], index: 9, isInFolder: false))
        XCTAssertEqual(rows[10], .folder(range: 10..<20, isExpanded: false))
        XCTAssertEqual(rows[11], .folder(range: 20..<25, isExpanded: true))
        XCTAssertEqual(rows[12], .item(items[20], index: 20, isInFolder: true))
        XCTAssertEqual(rows.last, .clearHistory)
    }

    func testZeroTopLevelItemsPutsEverythingInFoldersAndEmptyListHasNoClearRow() {
        let rows = ClipboardHistoryRow.rows(
            for: makeTextItems(count: 3),
            inlineCount: 0,
            folderSize: 2,
            expandedFolderStarts: [],
            includesClearHistory: false
        )

        XCTAssertEqual(rows, [.folder(range: 0..<2, isExpanded: false), .folder(range: 2..<3, isExpanded: false)])
        XCTAssertTrue(ClipboardHistoryRow.rows(
            for: [],
            inlineCount: 10,
            folderSize: 10,
            expandedFolderStarts: [],
            includesClearHistory: true
        ).isEmpty)
    }

    // MARK: - 設定

    func testOptionsAreSavedClampedAndUnknownValuesFallBackToDefaults() {
        let preferences = InMemoryPreferences()
        var options = ClipboardHistoryOptions()
        options.recordsDuplicates = false
        options.folderItemCount = 0
        options.imagePreviewWidth = 1_000
        options.numbersStartAtZero = true
        options.recordsFinderImageFiles = false
        options.save(to: preferences)

        let loaded = ClipboardHistoryOptions.load(from: preferences)
        XCTAssertEqual(loaded.duplicateHandling, .ignore)
        XCTAssertEqual(loaded.folderItemCount, 1)
        XCTAssertEqual(loaded.imagePreviewWidth, 280)
        XCTAssertTrue(loaded.numbersStartAtZero)
        XCTAssertFalse(loaded.recordsFinderImageFiles)
        XCTAssertTrue(ClipboardHistoryOptions().recordsFinderImageFiles, "既定ではオン")

        preferences.set("unknown", forKey: "clipboardHistorySortOrder")
        preferences.set(7, forKey: "clipboardHistoryClearIntervalMinutes")
        let fallback = ClipboardHistoryOptions.load(from: preferences)
        XCTAssertEqual(fallback.sortOrder, .lastUsed)
        XCTAssertEqual(fallback.clearInterval, .oneHour)
        XCTAssertEqual(ClipboardHistoryOptions.load(from: InMemoryPreferences()), ClipboardHistoryOptions())
    }

    func testDuplicateHandlingFollowsBothCheckboxes() {
        var options = ClipboardHistoryOptions()
        XCTAssertEqual(options.duplicateHandling, .moveToTop)
        options.replacesDuplicates = false
        XCTAssertEqual(options.duplicateHandling, .keepBoth)
        options.recordsDuplicates = false
        XCTAssertEqual(options.duplicateHandling, .ignore)
    }

    func testNumberLabelsAndKeysFollowStartingNumber() {
        var options = ClipboardHistoryOptions()
        XCTAssertEqual(options.numberLabel(forIndex: 0), "1")
        XCTAssertEqual(options.itemIndex(forNumberKey: 1), 0)
        XCTAssertNil(options.itemIndex(forNumberKey: 0))
        XCTAssertEqual(options.folderTitle(for: 10..<20), "11 – 20")

        options.numbersStartAtZero = true
        XCTAssertEqual(options.numberLabel(forIndex: 0), "0")
        XCTAssertEqual(options.itemIndex(forNumberKey: 0), 0)
        XCTAssertEqual(options.folderTitle(for: 10..<20), "10 – 19")

        options.showsNumbers = false
        options.usesNumberKeys = false
        XCTAssertNil(options.numberLabel(forIndex: 0))
        XCTAssertNil(options.itemIndex(forNumberKey: 3))
        XCTAssertNil(options.numberKeyRangeLabel)
    }

    func testTitleAndToolTipAreTruncated() {
        var options = ClipboardHistoryOptions()
        options.maximumTitleLength = 5
        options.maximumToolTipLength = 8
        let clip = TextClip(id: UUID(), text: "こんにちは世界\nhello", copiedAt: Date())

        XCTAssertEqual(options.title(for: clip), "こんにちは…")
        XCTAssertEqual(options.toolTip(for: clip), "こんにちは世界\n…")
        XCTAssertEqual(options.title(for: TextClip(id: UUID(), text: "short", copiedAt: Date())), "short")

        options.showsToolTips = false
        XCTAssertNil(options.toolTip(for: clip))
    }

    func testColorCodesAreRecognizedOnlyWithHash() throws {
        let orange = try XCTUnwrap(ClipboardColorCode(text: " #FF8800\n"))
        XCTAssertEqual(orange.red, 1)
        XCTAssertEqual(orange.green, Double(0x88) / 255, accuracy: 0.0001)
        XCTAssertEqual(orange.blue, 0)
        XCTAssertEqual(try XCTUnwrap(ClipboardColorCode(text: "#0f0")).green, 1)
        XCTAssertEqual(try XCTUnwrap(ClipboardColorCode(text: "#00000080")).alpha, Double(0x80) / 255, accuracy: 0.0001)

        XCTAssertNil(ClipboardColorCode(text: "facade"), "# のない英単語は色にしない")
        XCTAssertNil(ClipboardColorCode(text: "#GGGGGG"))
        XCTAssertNil(ClipboardColorCode(text: "#12345"))
        XCTAssertNil(ClipboardColorCode(text: "color: #FF8800"))
    }

    func testControllerAppliesOptionsToStoreAndSchedulesClearing() {
        let preferences = AppPreferences(userDefaults: InMemoryPreferences())
        let store = ClipboardHistoryStore(directory: directory)
        let monitor = ClipboardMonitor(pasteboard: makePasteboard(), store: store)
        let controller = ClipboardHistoryController()
        controller.start(preferences: preferences, monitor: monitor, store: store)
        defer {
            monitor.stop()
            var options = preferences.clipboardHistoryOptions
            options.clearsPeriodically = false
            preferences.setClipboardHistoryOptions(options)
        }
        XCTAssertFalse(controller.isClearingPeriodically)

        var options = preferences.clipboardHistoryOptions
        options.recordsDuplicates = false
        options.sortOrder = .copied
        options.clearsPeriodically = true
        options.clearsOnQuit = true
        options.recordsFinderImageFiles = false
        preferences.setClipboardHistoryOptions(options)

        XCTAssertEqual(store.duplicateHandling, .ignore)
        XCTAssertFalse(monitor.recordsImageFiles)
        XCTAssertEqual(store.sortOrder, .copied)
        XCTAssertTrue(controller.isClearingPeriodically)

        store.addText("secret")
        controller.clearOnQuitIfNeeded(preferences: preferences, store: store)
        XCTAssertTrue(store.textClips.isEmpty, "終了時に消す設定なら消す")
    }

    func testStartingClearsHistoryLeftByAbnormalQuitWhenClearOnQuitIsOn() {
        let preferences = AppPreferences(userDefaults: InMemoryPreferences())
        var options = preferences.clipboardHistoryOptions
        options.clearsOnQuit = true
        preferences.setClipboardHistoryOptions(options)

        // 強制終了などで終了時の削除が動かず、前回の履歴がディスクに残っている
        let previousStore = ClipboardHistoryStore(directory: directory)
        previousStore.addText("left by crash")
        let store = ClipboardHistoryStore(directory: directory)
        XCTAssertEqual(store.textClips.map(\.text), ["left by crash"])

        let monitor = ClipboardMonitor(pasteboard: makePasteboard(), store: store)
        let controller = ClipboardHistoryController()
        controller.start(preferences: preferences, monitor: monitor, store: store)
        defer { monitor.stop() }

        XCTAssertTrue(store.textClips.isEmpty, "起動時に前回の履歴を消す")
        XCTAssertTrue(ClipboardHistoryStore(directory: directory).textClips.isEmpty, "ディスクからも消える")
    }

    func testStartingKeepsHistoryWhenClearOnQuitIsOff() {
        let preferences = AppPreferences(userDefaults: InMemoryPreferences())
        let store = ClipboardHistoryStore(directory: directory)
        store.addText("keep me")

        let monitor = ClipboardMonitor(pasteboard: makePasteboard(), store: store)
        let controller = ClipboardHistoryController()
        controller.start(preferences: preferences, monitor: monitor, store: store)
        defer { monitor.stop() }

        XCTAssertEqual(store.textClips.map(\.text), ["keep me"])
    }

    // MARK: - 低い指摘の修正

    func testImageConvertedAfterClearingIsNotRecorded() async throws {
        let pasteboard = makePasteboard()
        let store = ClipboardHistoryStore(directory: directory)
        let monitor = ClipboardMonitor(pasteboard: pasteboard, store: store)
        monitor.start()
        defer { monitor.stop() }

        pasteboard.clearContents()
        pasteboard.setData(try imageData(color: .red), forType: .tiff)
        monitor.checkForChanges()
        // 変換が終わる前に履歴を消す
        store.removeAll()
        await monitor.waitForPendingImages()

        XCTAssertTrue(store.imageClips.isEmpty, "消去より前のコピーは、変換が後で終わっても記録しない")
    }

    func testImageConvertedAfterStoppingIsNotRecorded() async throws {
        let pasteboard = makePasteboard()
        let store = ClipboardHistoryStore(directory: directory)
        let monitor = ClipboardMonitor(pasteboard: pasteboard, store: store)
        monitor.start()

        pasteboard.clearContents()
        pasteboard.setData(try imageData(color: .red), forType: .tiff)
        monitor.checkForChanges()
        monitor.stop()
        await monitor.waitForPendingImages()

        XCTAssertTrue(store.imageClips.isEmpty, "記録を止めたあとに変換が終わった画像は記録しない")
    }

    func testImagesAreRecordedInCopyOrder() async throws {
        let pasteboard = makePasteboard()
        let store = ClipboardHistoryStore(directory: directory)
        let monitor = ClipboardMonitor(pasteboard: pasteboard, store: store)
        monitor.start()
        defer { monitor.stop() }

        for color in [NSColor.red, .green, .blue] {
            pasteboard.clearContents()
            pasteboard.setData(try imageData(color: color), forType: .tiff)
            monitor.checkForChanges()
        }
        await monitor.waitForPendingImages()

        let expected = try [NSColor.blue, .green, .red].map { try preparedImage(color: $0).sha256 }
        XCTAssertEqual(store.imageClips.map(\.sha256), expected, "新しいコピーが先頭に来る")
    }

    func testUpWithoutSelectionSkipsClearHistoryRow() {
        let store = ClipboardHistoryStore(directory: directory)
        store.addText("older")
        store.addText("newer")
        var options = ClipboardHistoryOptions()
        options.selectsFirstItemOnOpen = false
        options.confirmsBeforeClearing = false
        let viewModel = ClipboardHistoryViewModel(store: store, userDefaults: InMemoryPreferences(), options: options)
        viewModel.prepareForDisplay()
        XCTAssertEqual(viewModel.rows.last, .clearHistory)

        viewModel.handle(.up)
        viewModel.handle(.choose)

        XCTAssertEqual(store.textClips.count, 2, "↑ と Return だけでは全消去にならない")
        XCTAssertEqual(viewModel.selectedItem?.id, store.textClips.last.map(ClipboardHistoryItem.text)?.id)
    }

    func testHoverMovesSelectionOnlyAfterMouseMoves() {
        let store = ClipboardHistoryStore(directory: directory)
        store.addText("first")
        store.addText("second")
        store.addText("third")
        var mouseLocation = CGPoint(x: 10, y: 10)
        let viewModel = ClipboardHistoryViewModel(
            store: store,
            userDefaults: InMemoryPreferences(),
            currentMouseLocation: { mouseLocation }
        )
        viewModel.prepareForDisplay()
        viewModel.handle(.down)
        let rows = viewModel.rows
        let keyboardSelection = viewModel.selectedRow

        // キーでスクロールしてカーソルの下に別の行が来ても、マウスが止まっていれば選択は動かない
        viewModel.hover(rows[2], mouseLocation: mouseLocation)
        XCTAssertEqual(viewModel.selectedRow, keyboardSelection)

        mouseLocation = CGPoint(x: 10, y: 30)
        viewModel.hover(rows[2], mouseLocation: mouseLocation)
        XCTAssertEqual(viewModel.selectedRow, rows[2], "マウスを動かせばホバーで選ぶ")
    }

    func testPreviewOfLongTextMatchesFullPreviewWhenTruncated() {
        let texts = [
            "short",
            "  leading spaces\n\n  second line  \n third",
            String(repeating: "a", count: 100),
            String(repeating: "  \n", count: 50) + "after blank lines",
            "line one\nline two\nline three\nline four",
            "exactly ten",
            String(repeating: "word ", count: 30)
        ]
        for text in texts {
            let clip = TextClip(id: UUID(), text: text, copiedAt: Date())
            for limit in [1, 5, 10, 11, 20, 40] {
                XCTAssertEqual(
                    ClipboardHistoryOptions.truncated(clip.preview(maximumLength: limit), to: limit),
                    ClipboardHistoryOptions.truncated(clip.preview, to: limit),
                    "\(text.debugDescription) / \(limit)"
                )
            }
        }
    }

    func testTitleOfHugeTextIsTruncated() {
        let clip = TextClip(id: UUID(), text: String(repeating: "x", count: 1_000_000), copiedAt: Date())
        var options = ClipboardHistoryOptions()
        options.maximumTitleLength = 40
        options.maximumToolTipLength = 200

        XCTAssertEqual(options.title(for: clip), String(repeating: "x", count: 40) + "…")
        XCTAssertEqual(options.toolTip(for: clip), String(repeating: "x", count: 200) + "…")
        XCTAssertNil(ClipboardColorCode(text: clip.text))
        XCTAssertEqual(ClipboardHistoryOptions.truncated("abc", to: 3), "abc")
        XCTAssertEqual(ClipboardHistoryOptions.truncated("abcd", to: 3), "abc…")
        XCTAssertNotNil(ClipboardColorCode(text: "  #FF8800\n"))
    }

    func testPastingImageWhoseFileWasDeletedFailsAndRemovesIt() throws {
        let pasteboard = makePasteboard()
        let store = ClipboardHistoryStore(directory: directory)
        XCTAssertTrue(store.addImage(try preparedImage(color: .red)))
        let clip = store.imageClips[0]
        try FileManager.default.removeItem(at: store.imageURL(for: clip))
        let paster = ClipboardPaster(
            pasteboard: pasteboard,
            store: store,
            monitor: ClipboardMonitor(pasteboard: pasteboard, store: store),
            accessibility: TestAccessibilityPermission(isTrusted: true),
            sendPasteKey: { XCTFail("戻せなかったときは ⌘V を送らない") },
            pastesAfterChoosing: { true }
        )

        XCTAssertEqual(paster.paste(.image(clip)), .failed)
        XCTAssertTrue(store.imageClips.isEmpty, "ファイルが消えた項目は履歴から外す")
    }

    func testTabStripBackgroundMovesThePanelFromTheFirstClick() {
        let dragArea = WindowDragAreaView()
        XCTAssertTrue(dragArea.mouseDownCanMoveWindow)
        XCTAssertTrue(dragArea.acceptsFirstMouse(for: nil), "FloatPeek はアクティブにならないので、最初のクリックからつかめる")
    }

    func testPanelSwallowsCommandKeysInsteadOfPassingThemToTheMenu() throws {
        let panel = ClipboardHistoryPanel(
            contentRect: CGRect(x: 0, y: 0, width: 100, height: 100),
            styleMask: [.nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        var handledKeyCodes: [UInt16] = []
        var unhandledCount = 0
        panel.keyHandler = { event in
            guard ClipboardHistoryKey.key(for: event) != nil else {
                return false
            }
            handledKeyCodes.append(event.keyCode)
            return true
        }
        panel.onUnhandledKeyEquivalent = { unhandledCount += 1 }

        XCTAssertTrue(panel.performKeyEquivalent(with: try keyEvent(kVK_ANSI_Q, modifiers: .command)))
        XCTAssertEqual(unhandledCount, 1, "⌘Q は FloatPeek を終了させず、パネルを閉じる")
        XCTAssertTrue(panel.performKeyEquivalent(with: try keyEvent(kVK_ANSI_W, modifiers: .command)))
        XCTAssertEqual(handledKeyCodes, [UInt16(kVK_ANSI_W)], "⌘W はパネルの操作として扱う")
        XCTAssertEqual(unhandledCount, 1)
        XCTAssertFalse(panel.performKeyEquivalent(with: try keyEvent(kVK_Return)), "⌘ のないキーは通常どおり")
    }

    // MARK: - Helpers

    /// 履歴の変更のあとに RunLoop.main で行う処理（選択の選び直し）を済ませる
    private func drainMainRunLoop() {
        let drained = expectation(description: "RunLoop.main の処理を済ませる")
        RunLoop.main.perform { drained.fulfill() }
        wait(for: [drained], timeout: 1)
    }

    private func makeTextItems(count: Int) -> [ClipboardHistoryItem] {
        (0..<count).map { .text(TextClip(id: UUID(), text: "item \($0)", copiedAt: Date())) }
    }

    private func makePasteboard() -> NSPasteboard {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("FloatPeekTests-\(UUID().uuidString)"))
        pasteboards.append(pasteboard)
        return pasteboard
    }

    private func preparedImage(color: NSColor) throws -> PreparedClipboardImage {
        try XCTUnwrap(PreparedClipboardImage.prepare(from: try imageData(color: color)))
    }

    /// クリップボードに載るのと同じ TIFF のデータ
    private func imageData(color: NSColor) throws -> Data {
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
        return try XCTUnwrap(bitmap.tiffRepresentation)
    }

    /// テスト用の一時フォルダ（tearDown で消す）にファイルを作る
    private func writeFile(_ name: String, data: Data) throws -> URL {
        let folder = directory.appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    /// Finder の ⌘C と同じく、ファイル URL とファイル名の文字列を載せる
    private func copyFilesLikeFinder(_ urls: [URL], to pasteboard: NSPasteboard) {
        let items = urls.map { url in
            let item = NSPasteboardItem()
            item.setString(url.absoluteString, forType: .fileURL)
            item.setString(url.lastPathComponent, forType: .string)
            return item
        }
        pasteboard.clearContents()
        pasteboard.writeObjects(items)
    }

    /// images フォルダがなければ 0
    private func imageFileCount() -> Int {
        (try? FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("images").path))?.count ?? 0
    }

    private func keyEvent(
        _ keyCode: Int,
        modifiers: NSEvent.ModifierFlags = [],
        isARepeat: Bool = false
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: isARepeat,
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

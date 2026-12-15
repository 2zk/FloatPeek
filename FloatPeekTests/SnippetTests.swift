import AppKit
import XCTest
@testable import FloatPeek

@MainActor
final class SnippetTests: XCTestCase {
    private var directory: URL!
    private var pasteboards: [NSPasteboard] = []

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SnippetTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        pasteboards.forEach { $0.releaseGlobally() }
        pasteboards = []
        super.tearDown()
    }

    // MARK: - 保存

    func testStoreEditsAndReloadsSnippets() throws {
        let store = makeStore()
        let folder = store.addFolder(title: "Mail")
        let greeting = try XCTUnwrap(store.addSnippet(title: "Hello", content: "Hello,\nWorld", to: folder.id))
        let thanks = try XCTUnwrap(store.addSnippet(title: "Thanks", content: "Thank you", to: folder.id))
        store.updateSnippet(greeting.id, in: folder.id) { $0.content = "Dear all," }
        store.updateFolder(folder.id) { $0.title = "Mail templates" }
        XCTAssertTrue(store.move(.snippet(thanks.id, folderID: folder.id), by: -1))
        XCTAssertFalse(store.move(.snippet(thanks.id, folderID: folder.id), by: -1), "先頭より上へは動かない")

        let reloaded = makeStore()
        XCTAssertEqual(reloaded.folders.map(\.title), ["Mail templates"])
        XCTAssertEqual(reloaded.folders[0].snippets.map(\.title), ["Thanks", "Hello"])
        XCTAssertEqual(reloaded.folders[0].snippets[1].content, "Dear all,")

        reloaded.remove(.folder(folder.id))
        XCTAssertTrue(makeStore().folders.isEmpty)
    }

    func testMovingSnippetBetweenFoldersAppendsItToTheTarget() throws {
        let store = makeStore()
        let source = store.addFolder(title: "A")
        let target = store.addFolder(title: "B")
        let snippet = try XCTUnwrap(store.addSnippet(title: "x", to: source.id))
        _ = store.addSnippet(title: "y", to: target.id)

        store.moveSnippet(snippet.id, from: source.id, to: target.id)

        XCTAssertTrue(try XCTUnwrap(store.folder(id: source.id)).snippets.isEmpty)
        XCTAssertEqual(try XCTUnwrap(store.folder(id: target.id)).snippets.map(\.title), ["y", "x"])
    }

    func testBrokenFileIsKeptAsBackupInsteadOfBeingOverwritten() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: fileURL)

        let store = makeStore()

        XCTAssertTrue(store.folders.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: directory.appendingPathComponent("snippets.broken.json").path
        ))
    }

    func testOnlyEnabledFoldersAndSnippetsAppearInThePopup() throws {
        let store = makeStore()
        let shown = store.addFolder(title: "Shown")
        let hidden = store.addFolder(title: "Hidden")
        _ = store.addFolder(title: "Empty")
        _ = store.addSnippet(title: "a", content: "a", to: shown.id)
        let off = try XCTUnwrap(store.addSnippet(title: "b", content: "b", to: shown.id))
        _ = store.addSnippet(title: "c", content: "c", to: hidden.id)
        store.updateSnippet(off.id, in: shown.id) { $0.isEnabled = false }
        store.updateFolder(hidden.id) { $0.isEnabled = false }

        XCTAssertEqual(store.enabledFolders.map(\.title), ["Shown"], "オフのフォルダと空のフォルダは出さない")
        XCTAssertEqual(store.enabledSnippetCount, 1)
    }

    func testSnippetWithoutTitleShowsTheStartOfItsContent() {
        XCTAssertEqual(Snippet(title: "  ", content: "first line\nsecond").displayTitle, "first line second")
        XCTAssertEqual(Snippet(title: "Name", content: "body").displayTitle, "Name")
    }

    // MARK: - Clipy の XML

    func testImportsClipyExportedXML() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <folders>
          <folder>
            <title>署名</title>
            <snippets>
              <snippet>
                <title>会社</title>
                <content>株式会社 Example
        Tel: 03-0000-0000 &amp; Fax &lt;none&gt;</content>
              </snippet>
              <snippet>
                <title></title>
                <content>  indented</content>
              </snippet>
            </snippets>
          </folder>
          <folder>
            <title>Empty</title>
            <snippets/>
          </folder>
        </folders>
        """
        let store = makeStore()
        _ = store.addFolder(title: "Existing")

        XCTAssertEqual(try store.importClipyXML(Data(xml.utf8)), 2)

        XCTAssertEqual(store.folders.map(\.title), ["Existing", "署名", "Empty"], "今のフォルダの後ろに足す")
        let snippets = store.folders[1].snippets
        XCTAssertEqual(snippets.map(\.title), ["会社", ""])
        XCTAssertEqual(snippets[0].content, "株式会社 Example\nTel: 03-0000-0000 & Fax <none>")
        XCTAssertEqual(snippets[1].content, "  indented", "本文の前後の空白はそのまま残す")
        XCTAssertTrue(snippets.allSatisfy(\.isEnabled))
    }

    func testExportedXMLCanBeImportedAgain() throws {
        let store = makeStore()
        let folder = store.addFolder(title: "A & B")
        _ = store.addSnippet(title: "<tag>", content: "line 1\n  line 2\n", to: folder.id)

        let data = store.exportClipyXML()
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(text.contains("<folders>"))

        let imported = try ClipySnippetXML.folders(from: data)
        XCTAssertEqual(imported.map(\.title), ["A & B"])
        XCTAssertEqual(imported[0].snippets.map(\.title), ["<tag>"])
        XCTAssertEqual(imported[0].snippets[0].content, "line 1\n  line 2\n")
    }

    func testFilesThatAreNotSnippetsAreRejected() {
        let store = makeStore()
        XCTAssertThrowsError(try store.importClipyXML(Data("not xml".utf8)))
        XCTAssertThrowsError(try store.importClipyXML(Data("<plist><dict/></plist>".utf8)))
        XCTAssertTrue(store.folders.isEmpty)
    }

    // MARK: - ポップアップ

    func testSnippetTabListsFoldersAndOpensThemWithArrowKeys() throws {
        let (viewModel, store) = makeViewModel()
        let folder = store.addFolder(title: "Mail")
        let snippet = try XCTUnwrap(store.addSnippet(title: "Hi", content: "Hello", to: folder.id))
        var chosen: [Snippet] = []
        var editCount = 0
        viewModel.onChooseSnippet = { chosen.append($0) }
        viewModel.onEditSnippets = { editCount += 1 }

        viewModel.prepareForDisplay(kind: .snippet)
        XCTAssertEqual(viewModel.rows.map(\.id), ["snippet-folder-\(folder.id.uuidString)", "edit-snippets"])
        XCTAssertEqual(viewModel.selectedIndex, 0)

        viewModel.handle(.right)
        XCTAssertEqual(viewModel.rows.count, 3, "→ でフォルダを開く")
        viewModel.handle(.down)
        XCTAssertEqual(viewModel.selectedRow, .snippet(snippet, folderID: folder.id))
        viewModel.handle(.choose)
        XCTAssertEqual(chosen, [snippet])

        viewModel.handle(.left)
        XCTAssertEqual(viewModel.rows.count, 2, "← でフォルダを閉じ、フォルダの行を選ぶ")
        XCTAssertEqual(viewModel.selectedIndex, 0)

        viewModel.handle(.down)
        viewModel.handle(.choose)
        XCTAssertEqual(editCount, 1, "「スニペットを編集…」で編集ウィンドウを開く")
    }

    func testSnippetShortcutDoesNotChangeTheRememberedTab() {
        let preferences = InMemoryPreferences()
        let (viewModel, _) = makeViewModel(preferences: preferences)
        viewModel.kind = .image
        XCTAssertEqual(AppSettings.loadClipboardHistoryLastKind(from: preferences), .image)

        viewModel.prepareForDisplay(kind: .snippet)

        XCTAssertEqual(viewModel.kind, .snippet)
        XCTAssertEqual(
            AppSettings.loadClipboardHistoryLastKind(from: preferences),
            .image,
            "履歴のショートカットでは前回のタブで開く"
        )
    }

    func testTabCyclesThroughTextImagesAndSnippets() {
        let (viewModel, _) = makeViewModel()
        viewModel.kind = .text

        viewModel.handle(.switchKind(forward: true))
        XCTAssertEqual(viewModel.kind, .image)
        viewModel.handle(.switchKind(forward: true))
        XCTAssertEqual(viewModel.kind, .snippet)
        viewModel.handle(.switchKind(forward: true))
        XCTAssertEqual(viewModel.kind, .text)
        viewModel.handle(.switchKind(forward: false))
        XCTAssertEqual(viewModel.kind, .snippet, "Shift+Tab は逆へ回る")
    }

    func testDeleteAndNumberKeysDoNothingInSnippetTab() throws {
        let (viewModel, store) = makeViewModel()
        let folder = store.addFolder(title: "Mail")
        _ = try XCTUnwrap(store.addSnippet(title: "Hi", content: "Hello", to: folder.id))
        var chosenCount = 0
        viewModel.onChooseSnippet = { _ in chosenCount += 1 }
        viewModel.prepareForDisplay(kind: .snippet)
        viewModel.handle(.right)
        viewModel.handle(.down)

        XCTAssertTrue(viewModel.handle(.delete))
        XCTAssertTrue(viewModel.handle(.number(1)))

        XCTAssertEqual(store.folders[0].snippets.count, 1, "ポップアップからはスニペットを消さない")
        XCTAssertEqual(chosenCount, 0)
    }

    // MARK: - 全文表示

    func testSelectedTextAndSnippetShowFullTextAndOnlyHistoryShowsTime() throws {
        let history = ClipboardHistoryStore(directory: directory.appendingPathComponent("history"))
        let copiedAt = Date(timeIntervalSince1970: 1_000)
        history.addText(String(repeating: "long ", count: 30), date: copiedAt)
        let (viewModel, snippets) = makeViewModel(history: history)
        viewModel.kind = .text
        viewModel.prepareForDisplay()

        let detail = try XCTUnwrap(viewModel.selectedDetail)
        XCTAssertEqual(detail.text, history.textClips[0].text)
        XCTAssertEqual(detail.date, copiedAt, "経過時間は全文表示にだけ出す")

        var options = viewModel.options
        options.showsToolTips = false
        viewModel.options = options
        XCTAssertNil(viewModel.selectedDetail, "ツールチップを出さない設定なら出さない")
        options.showsToolTips = true
        viewModel.options = options

        let folder = snippets.addFolder(title: "Mail")
        _ = snippets.addSnippet(title: "Hi", content: "Hello\nWorld", to: folder.id)
        viewModel.prepareForDisplay(kind: .snippet)
        XCTAssertNil(viewModel.selectedDetail, "フォルダの行には出さない")
        viewModel.handle(.right)
        viewModel.handle(.down)
        let snippetDetail = try XCTUnwrap(viewModel.selectedDetail)
        XCTAssertEqual(snippetDetail.text, "Hello\nWorld")
        XCTAssertNil(snippetDetail.date)
    }

    func testDetailIsPlacedBesideTheSelectedRowAndStaysOnScreen() {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1_000, height: 800)
        let panelFrame = CGRect(x: 100, y: 300, width: 360, height: 400)
        let rowFrame = CGRect(x: 4, y: 60, width: 352, height: 22)
        let size = CGSize(width: 200, height: 80)

        let right = ClipboardHistoryPanelController.detailOrigin(
            rowFrame: rowFrame,
            panelFrame: panelFrame,
            detailSize: size,
            visibleFrame: visibleFrame
        )
        XCTAssertEqual(right.x, panelFrame.maxX + ClipboardHistoryPanelController.detailGap)
        XCTAssertEqual(right.y + size.height, panelFrame.maxY - rowFrame.minY, "行の上端に揃える")

        let nearRightEdge = CGRect(x: 700, y: 300, width: 360, height: 400)
        let left = ClipboardHistoryPanelController.detailOrigin(
            rowFrame: rowFrame,
            panelFrame: nearRightEdge,
            detailSize: size,
            visibleFrame: visibleFrame
        )
        XCTAssertEqual(left.x, nearRightEdge.minX - ClipboardHistoryPanelController.detailGap - size.width)

        let nearBottom = CGRect(x: 100, y: 0, width: 360, height: 100)
        let clamped = ClipboardHistoryPanelController.detailOrigin(
            rowFrame: CGRect(x: 4, y: 80, width: 352, height: 22),
            panelFrame: nearBottom,
            detailSize: size,
            visibleFrame: visibleFrame
        )
        XCTAssertEqual(clamped.y, 0, "画面の下にはみ出さない")
    }

    // MARK: - 大きさ

    func testPanelHeightFitsCompactRowsAndIsCapped() throws {
        let history = ClipboardHistoryStore(directory: directory.appendingPathComponent("history"))
        history.addText("a")
        history.addText("b")
        var options = ClipboardHistoryOptions()
        options.showsClearHistoryItem = false
        let (viewModel, _) = makeViewModel(history: history, options: options)
        viewModel.kind = .text

        let chrome = ClipboardHistoryLayout.tabBarHeight + ClipboardHistoryLayout.footerHeight
            + ClipboardHistoryLayout.separatorHeight * 2
        XCTAssertEqual(
            viewModel.panelHeight,
            chrome + ClipboardHistoryLayout.listVerticalPadding * 2 + ClipboardHistoryLayout.compactRowHeight * 2,
            "テキストは1行ずつの高さにする"
        )

        for index in 0..<50 {
            history.addText("item \(index)")
        }
        options.inlineItemCount = 50
        viewModel.options = options
        XCTAssertEqual(viewModel.panelHeight, ClipboardHistoryLayout.maximumHeight, "多ければ最大の高さでスクロールさせる")
    }

    func testImageRowsAreTallEnoughForThumbnails() {
        let row = ClipboardHistoryRow.item(
            .image(ImageClip(id: UUID(), fileName: "a.png", pixelWidth: 1, pixelHeight: 1, sha256: "", copiedAt: Date())),
            index: 0,
            isInFolder: false
        )
        var options = ClipboardHistoryOptions()
        options.imagePreviewHeight = 64
        XCTAssertEqual(ClipboardHistoryLayout.rowHeight(of: row, options: options), 72)
        options.showsImagePreviews = false
        XCTAssertEqual(ClipboardHistoryLayout.rowHeight(of: row, options: options), 40)
    }

    func testPanelGrowsDownwardBelowTheCaretAndUpwardAboveIt() {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1_000, height: 800)
        let frame = CGRect(x: 100, y: 400, width: 360, height: 100)

        let down = ClipboardHistoryPanelController.resizedFrame(
            frame,
            toHeight: 200,
            growsUpward: false,
            visibleFrame: visibleFrame
        )
        XCTAssertEqual(down.maxY, frame.maxY, "上端を保つ")
        XCTAssertEqual(down.height, 200)

        let up = ClipboardHistoryPanelController.resizedFrame(
            frame,
            toHeight: 200,
            growsUpward: true,
            visibleFrame: visibleFrame
        )
        XCTAssertEqual(up.minY, frame.minY, "文字カーソルを覆わないよう下端を保つ")

        let nearBottom = ClipboardHistoryPanelController.resizedFrame(
            CGRect(x: 100, y: 20, width: 360, height: 100),
            toHeight: 300,
            growsUpward: false,
            visibleFrame: visibleFrame
        )
        XCTAssertEqual(nearBottom.minY, 0, "画面の下にはみ出さない")
    }

    func testConfirmationMakesTheShortPanelTallEnough() {
        let history = ClipboardHistoryStore(directory: directory.appendingPathComponent("history"))
        history.addText("a")
        let (viewModel, _) = makeViewModel(history: history)
        viewModel.kind = .text
        XCTAssertLessThan(viewModel.panelHeight, ClipboardHistoryLayout.confirmationHeight)

        viewModel.requestClear()

        XCTAssertEqual(viewModel.panelHeight, ClipboardHistoryLayout.confirmationHeight)
    }

    // MARK: - 貼り付け

    func testPastingSnippetCopiesContentWithoutRecordingIt() {
        let pasteboard = makePasteboard()
        let history = ClipboardHistoryStore(directory: directory.appendingPathComponent("history"))
        let monitor = ClipboardMonitor(pasteboard: pasteboard, store: history)
        let paster = ClipboardPaster(
            pasteboard: pasteboard,
            store: history,
            monitor: monitor,
            sendPasteKey: {},
            pastesAfterChoosing: { false }
        )

        XCTAssertEqual(paster.paste(Snippet(title: "Hi", content: "Hello\nWorld")), .copiedOnly)

        XCTAssertEqual(pasteboard.string(forType: .string), "Hello\nWorld")
        monitor.checkForChanges()
        XCTAssertTrue(history.textClips.isEmpty, "スニペットはコピーの履歴に残さない")
    }

    // MARK: - 編集ウィンドウ

    func testEditorAddsSelectsAndDeletesWithNeighborSelection() throws {
        let store = makeStore()
        let viewModel = SnippetEditorViewModel(store: store)

        viewModel.addSnippet()
        XCTAssertEqual(store.folders.count, 1, "フォルダがなければ作ってから足す")
        let first = try XCTUnwrap(viewModel.selectedSnippet)
        viewModel.setSnippetContent("body")
        viewModel.addSnippet()
        let second = try XCTUnwrap(viewModel.selectedSnippet)
        XCTAssertEqual(store.folders[0].snippets.map(\.id), [first.id, second.id])
        XCTAssertEqual(store.folders[0].snippets[0].content, "body")

        viewModel.deleteSelection()
        XCTAssertEqual(viewModel.selectedSnippet?.id, first.id, "消したら隣を選ぶ")
        viewModel.deleteSelection()
        XCTAssertEqual(viewModel.selection, .folder(store.folders[0].id), "最後の1つを消したらフォルダを選ぶ")
        viewModel.deleteSelection()
        XCTAssertNil(viewModel.selection)
        XCTAssertTrue(store.folders.isEmpty)
    }

    func testEditorReportsImportResult() {
        let viewModel = SnippetEditorViewModel(store: makeStore())

        viewModel.importClipyXML(from: Data("<folders><folder><title>A</title><snippets/></folder></folders>".utf8))
        XCTAssertFalse(viewModel.isErrorMessage)
        XCTAssertNotNil(viewModel.message)

        viewModel.importClipyXML(from: Data("broken".utf8))
        XCTAssertTrue(viewModel.isErrorMessage)
    }

    // MARK: - Helpers

    private var fileURL: URL {
        directory.appendingPathComponent("snippets.json")
    }

    private func makeStore() -> SnippetStore {
        SnippetStore(fileURL: fileURL)
    }

    private func makeViewModel(
        history: ClipboardHistoryStore? = nil,
        preferences: InMemoryPreferences = InMemoryPreferences(),
        options: ClipboardHistoryOptions = ClipboardHistoryOptions()
    ) -> (ClipboardHistoryViewModel, SnippetStore) {
        let snippets = makeStore()
        let viewModel = ClipboardHistoryViewModel(
            store: history ?? ClipboardHistoryStore(directory: directory.appendingPathComponent("history")),
            snippetStore: snippets,
            userDefaults: preferences,
            options: options,
            currentMouseLocation: { .zero }
        )
        return (viewModel, snippets)
    }

    private func makePasteboard() -> NSPasteboard {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("SnippetTests-\(UUID().uuidString)"))
        pasteboards.append(pasteboard)
        return pasteboard
    }
}

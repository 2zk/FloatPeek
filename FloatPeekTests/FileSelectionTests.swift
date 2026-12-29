import XCTest
@testable import FloatPeek

final class FileSelectionTests: XCTestCase {
    private let ids = (0..<6).map {
        URL(fileURLWithPath: "/tmp/image-\($0).png")
    }

    func testReplaceAndToggleSelection() {
        var selection = FileSelection()

        selection.select(ids[1], mode: .replace, orderedIDs: ids)
        selection.select(ids[3], mode: .toggle, orderedIDs: ids)

        XCTAssertEqual(selection.selectedIDs, Set([ids[1], ids[3]]))
        XCTAssertEqual(selection.focusedID, ids[3])

        selection.select(ids[3], mode: .toggle, orderedIDs: ids)

        XCTAssertEqual(selection.selectedIDs, [ids[1]])
        XCTAssertEqual(selection.focusedID, ids[1])
    }

    func testRangeSelectionUsesPreviousSelectionAsAnchor() {
        var selection = FileSelection()
        selection.select(ids[1], mode: .replace, orderedIDs: ids)

        selection.select(ids[4], mode: .range, orderedIDs: ids)

        XCTAssertEqual(selection.selectedIDs, Set(ids[1...4]))
        XCTAssertEqual(selection.focusedID, ids[4])
    }

    func testMovingSelectionUsesGridColumnCount() {
        var selection = FileSelection()
        selection.select(ids[1], mode: .replace, orderedIDs: ids)

        XCTAssertTrue(selection.move(.down, columnCount: 2, orderedIDs: ids))
        XCTAssertEqual(selection.focusedID, ids[3])
        XCTAssertTrue(selection.move(.left, columnCount: 2, orderedIDs: ids))
        XCTAssertEqual(selection.focusedID, ids[2])
    }

    func testMovingBeyondBoundsDoesNotChangeSelection() {
        var selection = FileSelection()
        selection.select(ids[0], mode: .replace, orderedIDs: ids)

        XCTAssertFalse(selection.move(.up, columnCount: 3, orderedIDs: ids))
        XCTAssertEqual(selection.focusedID, ids[0])
    }

    func testShiftMovingSelectionExpandsAndContractsFromAnchor() {
        var selection = FileSelection()
        selection.select(ids[1], mode: .replace, orderedIDs: ids)

        XCTAssertTrue(
            selection.move(
                .down,
                columnCount: 2,
                orderedIDs: ids,
                extendingSelection: true
            )
        )
        XCTAssertEqual(selection.selectedIDs, Set(ids[1...3]))
        XCTAssertEqual(selection.focusedID, ids[3])

        XCTAssertTrue(
            selection.move(
                .right,
                columnCount: 2,
                orderedIDs: ids,
                extendingSelection: true
            )
        )
        XCTAssertEqual(selection.selectedIDs, Set(ids[1...4]))
        XCTAssertEqual(selection.focusedID, ids[4])

        XCTAssertTrue(
            selection.move(
                .left,
                columnCount: 2,
                orderedIDs: ids,
                extendingSelection: true
            )
        )
        XCTAssertEqual(selection.selectedIDs, Set(ids[1...3]))
        XCTAssertEqual(selection.focusedID, ids[3])
    }

    func testReconcileRemovesMissingItemsAndKeepsOrderedFocus() {
        var selection = FileSelection()
        selection.select(ids[1], mode: .replace, orderedIDs: ids)
        selection.select(ids[3], mode: .toggle, orderedIDs: ids)

        selection.reconcile(orderedIDs: [ids[0], ids[1], ids[2]])

        XCTAssertEqual(selection.selectedIDs, [ids[1]])
        XCTAssertEqual(selection.focusedID, ids[1])
    }

    func testReplaceIDKeepsSelectionFocusAndAnchor() {
        var selection = FileSelection()
        let renamedID = URL(fileURLWithPath: "/tmp/renamed.png")
        selection.select(ids[1], mode: .replace, orderedIDs: ids)
        selection.select(ids[3], mode: .toggle, orderedIDs: ids)

        selection.replaceID(ids[3], with: renamedID)

        XCTAssertEqual(selection.selectedIDs, Set([ids[1], renamedID]))
        XCTAssertEqual(selection.focusedID, renamedID)

        // 差し替え後の ID が範囲選択の起点として引き継がれる
        let renamedOrder = [ids[0], ids[1], ids[2], renamedID, ids[4], ids[5]]
        selection.select(ids[5], mode: .range, orderedIDs: renamedOrder)
        XCTAssertEqual(selection.selectedIDs, Set([renamedID, ids[4], ids[5]]))
    }

    func testReplaceIDIgnoresUnselectedItem() {
        var selection = FileSelection()
        selection.select(ids[1], mode: .replace, orderedIDs: ids)

        selection.replaceID(ids[3], with: URL(fileURLWithPath: "/tmp/renamed.png"))

        XCTAssertEqual(selection.selectedIDs, [ids[1]])
        XCTAssertEqual(selection.focusedID, ids[1])
    }

    func testGridColumnCountMatchesColumnWidthAndSpacing() {
        XCTAssertEqual(FileGridLayout.columnCount(forAvailableWidth: 0), 1)
        XCTAssertEqual(FileGridLayout.columnCount(forAvailableWidth: 160), 1)
        // 余白12×2 + 列140×2 + 間隔12 = 316
        XCTAssertEqual(FileGridLayout.columnCount(forAvailableWidth: 315), 1)
        XCTAssertEqual(FileGridLayout.columnCount(forAvailableWidth: 316), 2)
        XCTAssertEqual(FileGridLayout.columnCount(forAvailableWidth: 468), 3)
    }
}

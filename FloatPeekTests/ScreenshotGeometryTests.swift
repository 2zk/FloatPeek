import AppKit
import XCTest
@testable import FloatPeek

final class ScreenshotGeometryTests: XCTestCase {
    private let screenSize = CGSize(width: 1440, height: 900)

    // MARK: - 切り抜き範囲

    func testPixelRectOnStandardDisplayMatchesPoints() {
        let rect = ScreenshotGeometry.pixelRect(
            forSelection: CGRect(x: 10, y: 20, width: 100, height: 50),
            screenSize: screenSize,
            imageSize: screenSize
        )

        XCTAssertEqual(rect, CGRect(x: 10, y: 20, width: 100, height: 50))
    }

    func testPixelRectOnRetinaDisplayDoublesPoints() {
        let rect = ScreenshotGeometry.pixelRect(
            forSelection: CGRect(x: 10, y: 20, width: 100, height: 50),
            screenSize: screenSize,
            imageSize: CGSize(width: 2880, height: 1800)
        )

        XCTAssertEqual(rect, CGRect(x: 20, y: 40, width: 200, height: 100))
    }

    func testPixelRectExpandsFractionalEdgesOutward() {
        let rect = ScreenshotGeometry.pixelRect(
            forSelection: CGRect(x: 10.3, y: 20.6, width: 100.2, height: 50.1),
            screenSize: screenSize,
            imageSize: screenSize
        )

        XCTAssertEqual(rect, CGRect(x: 10, y: 20, width: 101, height: 51))
    }

    func testPixelRectIsClampedToImage() {
        let rect = ScreenshotGeometry.pixelRect(
            forSelection: CGRect(x: 1400, y: 880, width: 100, height: 100),
            screenSize: screenSize,
            imageSize: screenSize
        )

        XCTAssertEqual(rect, CGRect(x: 1400, y: 880, width: 40, height: 20))
    }

    func testTinySelectionIsTreatedAsClick() {
        XCTAssertNil(ScreenshotGeometry.pixelRect(
            forSelection: CGRect(x: 10, y: 10, width: 2, height: 200),
            screenSize: screenSize,
            imageSize: screenSize
        ))
    }

    func testSelectionRectNormalizesReverseDragAndClampsToScreen() {
        let bounds = CGRect(origin: .zero, size: screenSize)

        let reversed = ScreenshotGeometry.selectionRect(from: CGPoint(x: 300, y: 200), to: CGPoint(x: 100, y: 50), in: bounds)
        XCTAssertEqual(reversed, CGRect(x: 100, y: 50, width: 200, height: 150))

        let outside = ScreenshotGeometry.selectionRect(from: CGPoint(x: 1400, y: 800), to: CGPoint(x: 2000, y: 1200), in: bounds)
        XCTAssertEqual(outside, CGRect(x: 1400, y: 800, width: 40, height: 100))
    }

    func testScaleFromMeasuredImageWidth() {
        XCTAssertEqual(ScreenshotGeometry.scale(screenSize: screenSize, imageSize: CGSize(width: 2880, height: 1800)), 2)
        XCTAssertEqual(ScreenshotGeometry.scale(screenSize: .zero, imageSize: screenSize), 1)
    }

    // MARK: - 保存先

    func testResolveFolderPrefersCustomFolder() {
        let tabs = [FolderTab(name: "Shots", folderPath: "/tmp/Shots")]

        let folder = ScreenshotGeometry.resolveFolder(
            customPath: "/tmp/Custom",
            tabs: tabs,
            selectedTabID: nil,
            homeDirectory: URL(fileURLWithPath: "/Users/me")
        )

        XCTAssertEqual(folder.path, "/tmp/Custom")
    }

    func testResolveFolderFallsBackToFirstTabWithFolder() {
        let tabs = [
            FolderTab(name: "Empty"),
            FolderTab(name: "Shots", folderPath: "/tmp/Shots"),
            FolderTab(name: "Other", folderPath: "/tmp/Other")
        ]

        let folder = ScreenshotGeometry.resolveFolder(
            customPath: "  ",
            tabs: tabs,
            selectedTabID: nil,
            homeDirectory: URL(fileURLWithPath: "/Users/me")
        )

        XCTAssertEqual(folder.path, "/tmp/Shots")
    }

    func testResolveFolderFallsBackToDesktop() {
        let folder = ScreenshotGeometry.resolveFolder(
            customPath: "",
            tabs: [FolderTab(name: "Empty")],
            selectedTabID: nil,
            homeDirectory: URL(fileURLWithPath: "/Users/me")
        )

        XCTAssertEqual(folder.path, "/Users/me/Desktop")
    }

    func testResolveFolderPrefersSelectedTabOverFirstTab() {
        let tabs = [
            FolderTab(name: "First", folderPath: "/tmp/First"),
            FolderTab(name: "Shown", folderPath: "/tmp/Shown")
        ]

        let folder = ScreenshotGeometry.resolveFolder(
            customPath: "",
            tabs: tabs,
            selectedTabID: tabs[1].id,
            homeDirectory: URL(fileURLWithPath: "/Users/me")
        )

        XCTAssertEqual(folder.path, "/tmp/Shown")
    }

    func testResolveFolderSkipsSelectedTabWithoutFolder() {
        let tabs = [
            FolderTab(name: "Empty"),
            FolderTab(name: "Shots", folderPath: "/tmp/Shots")
        ]

        let folder = ScreenshotGeometry.resolveFolder(
            customPath: "",
            tabs: tabs,
            selectedTabID: tabs[0].id,
            homeDirectory: URL(fileURLWithPath: "/Users/me")
        )

        XCTAssertEqual(folder.path, "/tmp/Shots")
    }

    // MARK: - ファイル名

    func testFileNameUsesSortableTimestamp() throws {
        let timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 11
        components.hour = 13
        components.minute = 5
        components.second = 12
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let date = try XCTUnwrap(calendar.date(from: components))

        XCTAssertEqual(
            ScreenshotGeometry.baseFileName(for: date, timeZone: timeZone),
            "Screenshot 2026-12-11 13.05.12"
        )
    }

    func testOutputURLNumbersDuplicates() throws {
        let timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let date = Date(timeIntervalSince1970: 0)
        let folder = URL(fileURLWithPath: "/tmp/Shots", isDirectory: true)
        let existing: Set<String> = ["Screenshot 1970-01-01 00.00.00.png", "Screenshot 1970-01-01 00.00.00 2.png"]

        let url = ScreenshotGeometry.outputURL(in: folder, date: date, timeZone: timeZone) {
            existing.contains($0.lastPathComponent)
        }

        XCTAssertEqual(url.lastPathComponent, "Screenshot 1970-01-01 00.00.00 3.png")
        XCTAssertEqual(url.deletingLastPathComponent().path, "/tmp/Shots")
    }

    // MARK: - ファイル名の書式

    private let utc = TimeZone(identifier: "UTC")!
    private let epoch = Date(timeIntervalSince1970: 0)
    private let shots = URL(fileURLWithPath: "/tmp/Shots", isDirectory: true)

    private func name(_ template: String, sequence: Int = 1) -> String {
        ScreenshotGeometry.baseFileName(template: template, date: epoch, sequence: sequence, timeZone: utc)
    }

    private func output(_ template: String, format: ScreenshotFileFormat = .png, existing: Set<String> = []) -> String {
        ScreenshotGeometry.outputURL(in: shots, template: template, format: format, date: epoch, timeZone: utc) {
            existing.contains($0.lastPathComponent)
        }.lastPathComponent
    }

    func testDefaultTemplateKeepsPreviousName() {
        XCTAssertEqual(name(ScreenshotGeometry.defaultFileNameTemplate), "Screenshot 1970-01-01 00.00.00")
        XCTAssertEqual(output(ScreenshotGeometry.defaultFileNameTemplate), "Screenshot 1970-01-01 00.00.00.png")
    }

    func testTokensAreCaseInsensitiveAndUnknownTokensStay() {
        XCTAssertEqual(name("{DATE}_{Time}_{seq}"), "1970-01-01_00.00.00_001")
        XCTAssertEqual(name("{foo} {date"), "{foo} {date")
        XCTAssertEqual(name("x{a{date}}"), "x{a1970-01-01}")
        XCTAssertEqual(name("Cap {seq}", sequence: 1234), "Cap 1234")
    }

    func testSanitizingRemovesProblematicCharacters() {
        XCTAssertEqual(ScreenshotGeometry.sanitizedFileName("a/b:c"), "a-b-c")
        XCTAssertEqual(ScreenshotGeometry.sanitizedFileName("..hidden"), "hidden")
        XCTAssertEqual(ScreenshotGeometry.sanitizedFileName("name. "), "name")
        XCTAssertEqual(ScreenshotGeometry.sanitizedFileName("line\nbreak\tTab"), "linebreakTab")
        XCTAssertEqual(name("{date}/{time}"), "1970-01-01-00.00.00")
    }

    func testEmptyResultFallsBackToDefaultName() {
        for template in ["", "   ", "...", " . "] {
            XCTAssertEqual(name(template), "Screenshot 1970-01-01 00.00.00", template)
        }
    }

    func testLongNameIsTruncatedOnCharacterBoundary() {
        let long = String(repeating: "あ", count: 300)
        let result = name(long)

        XCTAssertLessThanOrEqual(result.utf8.count, ScreenshotGeometry.maxBaseNameUTF8Length)
        XCTAssertEqual(result, String(repeating: "あ", count: ScreenshotGeometry.maxBaseNameUTF8Length / 3))
    }

    func testSequenceUsesSmallestFreeNumber() {
        XCTAssertEqual(output("Shot {seq}", existing: ["Shot 001.png", "Shot 002.png"]), "Shot 003.png")
        XCTAssertEqual(output("Shot {seq}", existing: ["Shot 001.png", "Shot 003.png"]), "Shot 002.png")
        XCTAssertEqual(output("Shot {seq}", existing: ["Shot 001.png"]), "Shot 002.png")
    }

    func testFixedNameGetsNumberedAndJPEGUsesJpgExtension() {
        XCTAssertEqual(output("Shot", format: .jpeg), "Shot.jpg")
        XCTAssertEqual(output("Shot", format: .jpeg, existing: ["Shot.jpg"]), "Shot 2.jpg")
        XCTAssertEqual(output("Shot", format: .png, existing: ["Shot.jpg"]), "Shot.png")
    }

    func testSequenceTruncatedAwayFallsBackToNumbering() {
        let template = String(repeating: "a", count: 250) + "{seq}"
        let first = output(template)
        XCTAssertEqual(first, String(repeating: "a", count: ScreenshotGeometry.maxBaseNameUTF8Length) + ".png")
        XCTAssertEqual(
            output(template, existing: [first]),
            String(repeating: "a", count: ScreenshotGeometry.maxBaseNameUTF8Length) + " 2.png"
        )
    }

    func testSanitizingKeepsJoinersButRemovesDirectionOverrides() {
        XCTAssertEqual(ScreenshotGeometry.sanitizedFileName("👨\u{200D}👩\u{200D}👧"), "👨\u{200D}👩\u{200D}👧")
        XCTAssertEqual(ScreenshotGeometry.sanitizedFileName("abc\u{202E}gpj.exe"), "abcgpj.exe")
        XCTAssertEqual(ScreenshotGeometry.sanitizedFileName("a\u{2028}b"), "ab")
    }

    func testLeadingDotWithCombiningMarkDoesNotMakeHiddenFile() {
        let result = ScreenshotGeometry.sanitizedFileName(".\u{0301}abc")
        XCTAssertFalse(result.unicodeScalars.first == ".")
        XCTAssertTrue(result.hasSuffix("abc"))
    }

    func testSequenceSearchStopsWhenTruncationRepeatsName() {
        // 197 バイトの名前に連番を付けると、1000 以降は切り詰めで「…100」と同じになる
        let template = String(repeating: "a", count: 197) + "{seq}"
        var checked = 0
        let url = ScreenshotGeometry.outputURL(in: shots, template: template, date: epoch, timeZone: utc) { url in
            checked += 1
            // 番号付きの名前はすべて使用中、「 2」を付けた名前だけ空いている
            return !url.lastPathComponent.contains(" 2.")
        }

        XCTAssertLessThan(checked, 1100, "空回りせずに「 2」を付ける方式へ切り替える")
        XCTAssertEqual(url.lastPathComponent, String(repeating: "a", count: 197) + "001 2.png")
    }
}

import AppKit
import XCTest
@testable import FloatPeek

@MainActor
final class ScreenshotCoordinatorTests: XCTestCase {
    private var temporaryDirectory: URL!
    private var pasteboard: NSPasteboard!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        pasteboard = NSPasteboard(name: NSPasteboard.Name("FloatPeekTests-\(UUID().uuidString)"))
        pasteboard.clearContents()
        pasteboard.setString("before", forType: .string)
    }

    override func tearDownWithError() throws {
        pasteboard.releaseGlobally()
        pasteboard = nil
        try? FileManager.default.removeItem(at: temporaryDirectory)
        temporaryDirectory = nil
    }

    func testFirstTimeWithoutPermissionShowsOnlySystemDialog() async {
        let capturer = FakeCapturer(hasPermission: false, systemShowsDialog: true)
        let alerts = FakeAlerts()
        let coordinator = makeCoordinator(capturer: capturer, selector: FakeSelector(result: nil), alerts: alerts)

        let url = await coordinator.capture()

        XCTAssertNil(url)
        XCTAssertEqual(capturer.permissionRequests, 1)
        XCTAssertEqual(capturer.captureCount, 0)
        XCTAssertEqual(alerts.events, [])
        XCTAssertFalse(coordinator.isCapturing)
    }

    func testWithoutPermissionAsksAndDoesNotCapture() async {
        let capturer = FakeCapturer(hasPermission: false)
        let alerts = FakeAlerts()
        let selector = FakeSelector(result: nil)
        let coordinator = makeCoordinator(capturer: capturer, selector: selector, alerts: alerts)

        let url = await coordinator.capture()

        XCTAssertNil(url)
        XCTAssertEqual(capturer.permissionRequests, 1)
        XCTAssertEqual(capturer.captureCount, 0)
        XCTAssertEqual(alerts.events, ["permission"])
        XCTAssertFalse(selector.wasShown)
    }

    func testCapturedSelectionIsSavedWithDPIAndClipboardUntouchedWhenCopyIsOff() async throws {
        let preferences = makePreferences()
        preferences.setCopyScreenshotToClipboard(false)
        let coordinator = makeCoordinator(selector: FakeSelector(result: selection(scale: 2)), preferences: preferences)

        let capturedURL = await coordinator.capture()
        let url = try XCTUnwrap(capturedURL)

        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL, temporaryDirectory.standardizedFileURL)
        XCTAssertTrue(url.lastPathComponent.hasPrefix("Screenshot "))
        XCTAssertEqual(AnnotationDocument.loadDPI(at: url), 144)
        XCTAssertEqual(pasteboard.string(forType: .string), "before")
        XCTAssertFalse(coordinator.isCapturing)
    }

    func testCopyIsOnByDefaultAndClipboardImageKeepsRetinaSize() async throws {
        let coordinator = makeCoordinator(selector: FakeSelector(result: selection(scale: 2)))

        let url = await coordinator.capture()
        XCTAssertNotNil(url)

        // 20×10 ピクセルを 144 DPI で置くので、貼り付け先では 10×5 ポイントになる
        let data = try XCTUnwrap(pasteboard.data(forType: .png))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
        XCTAssertEqual(bitmap.size.width, 10, accuracy: 0.01)
        XCTAssertEqual(bitmap.size.height, 5, accuracy: 0.01)
    }

    func testSavedScreenshotOpensInEditorWhenEnabled() async throws {
        var openedURLs: [URL] = []
        var copiedFlags: [Bool] = []
        var savedURLs: [URL] = []
        let coordinator = makeCoordinator(
            selector: FakeSelector(result: selection(scale: 1)),
            onSaved: { savedURLs.append($0) },
            openEditor: { url, copied in
                openedURLs.append(url)
                copiedFlags.append(copied)
            }
        )

        let capturedURL = await coordinator.capture()
        let url = try XCTUnwrap(capturedURL)

        XCTAssertEqual(savedURLs, [url])
        XCTAssertEqual(openedURLs, [url])
        // 保存時にエディタがクリップボードも注釈入りへ差し替えられるよう、コピーしたことを伝える
        XCTAssertEqual(copiedFlags, [true])
    }

    func testSavedScreenshotDoesNotOpenEditorWhenDisabled() async throws {
        var openedURLs: [URL] = []
        let preferences = makePreferences()
        preferences.setOpenEditorAfterScreenshot(false)
        let coordinator = makeCoordinator(
            selector: FakeSelector(result: selection(scale: 1)),
            preferences: preferences,
            openEditor: { url, _ in openedURLs.append(url) }
        )

        let url = await coordinator.capture()

        XCTAssertNotNil(url)
        XCTAssertTrue(openedURLs.isEmpty)
    }

    func testFailedSaveDoesNotOpenEditor() async {
        var openedURLs: [URL] = []
        let preferences = makePreferences()
        preferences.setScreenshotFolderPath(temporaryDirectory.appendingPathComponent("missing").path)
        let coordinator = makeCoordinator(
            selector: FakeSelector(result: selection(scale: 1)),
            preferences: preferences,
            openEditor: { url, _ in openedURLs.append(url) }
        )

        let url = await coordinator.capture()

        XCTAssertNil(url)
        XCTAssertTrue(openedURLs.isEmpty)
    }

    func testUnsetFolderUsesSelectedTab() async throws {
        let preferences = AppPreferences(userDefaults: InMemoryPreferences())
        let other = temporaryDirectory.appendingPathComponent("Other", isDirectory: true)
        let shown = temporaryDirectory.appendingPathComponent("Shown", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: shown, withIntermediateDirectories: true)
        let tabs = [
            FolderTab(name: "Other", folderPath: other.path),
            FolderTab(name: "Shown", folderPath: shown.path)
        ]
        let coordinator = makeCoordinator(
            selector: FakeSelector(result: selection(scale: 1)),
            preferences: preferences,
            tabs: (tabs, tabs[1].id)
        )

        let capturedURL = await coordinator.capture()
        let url = try XCTUnwrap(capturedURL)

        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL, shown.standardizedFileURL)
    }

    func testCancelledSelectionSavesNothing() async throws {
        let coordinator = makeCoordinator(selector: FakeSelector(result: nil))

        let url = await coordinator.capture()

        XCTAssertNil(url)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: temporaryDirectory.path).isEmpty)
        XCTAssertFalse(coordinator.isCapturing)
    }

    func testSaveFailureStillCopiesWhenEnabledAndShowsAlert() async {
        let preferences = makePreferences()
        preferences.setCopyScreenshotToClipboard(true)
        let missingFolder = temporaryDirectory.appendingPathComponent("missing", isDirectory: true)
        preferences.setScreenshotFolderPath(missingFolder.path)
        let alerts = FakeAlerts()
        let coordinator = makeCoordinator(
            selector: FakeSelector(result: selection(scale: 1)),
            alerts: alerts,
            preferences: preferences
        )

        let url = await coordinator.capture()

        XCTAssertNil(url)
        XCTAssertEqual(alerts.events, ["save:\(missingFolder.path):copied"])
        XCTAssertNotNil(pasteboard.data(forType: .png))
    }

    func testSaveFailureCopiesImageEvenWhenCopyIsOff() async {
        let preferences = makePreferences()
        preferences.setCopyScreenshotToClipboard(false)
        let missingFolder = temporaryDirectory.appendingPathComponent("missing", isDirectory: true)
        preferences.setScreenshotFolderPath(missingFolder.path)
        let alerts = FakeAlerts()
        let coordinator = makeCoordinator(
            selector: FakeSelector(result: selection(scale: 1)),
            alerts: alerts,
            preferences: preferences
        )

        let url = await coordinator.capture()

        XCTAssertNil(url)
        XCTAssertEqual(alerts.events, ["save:\(missingFolder.path):copied"])
        XCTAssertNotNil(pasteboard.data(forType: .png))
    }

    func testCaptureFailureShowsAlert() async {
        let capturer = FakeCapturer(hasPermission: true, shouldFail: true)
        let alerts = FakeAlerts()
        let coordinator = makeCoordinator(capturer: capturer, selector: FakeSelector(result: nil), alerts: alerts)

        let url = await coordinator.capture()

        XCTAssertNil(url)
        XCTAssertEqual(alerts.events, ["capture"])
        XCTAssertFalse(coordinator.isCapturing)
    }

    func testSecondRequestWhileSelectingIsIgnored() async {
        let selector = FakeSelector(result: nil, completesImmediately: false)
        let capturer = FakeCapturer(hasPermission: true)
        let coordinator = makeCoordinator(capturer: capturer, selector: selector)

        let first = Task { await coordinator.capture() }
        while !selector.wasShown {
            await Task.yield()
        }
        let second = await coordinator.capture()

        XCTAssertNil(second)
        XCTAssertEqual(capturer.captureCount, 1)
        selector.complete()
        _ = await first.value
        XCTAssertFalse(coordinator.isCapturing)
    }

    func testSavedTabsAreReadFromPreferences() throws {
        let preferences = InMemoryPreferences()
        let tabs = [FolderTab(name: "Shots", folderPath: "/tmp/Shots")]
        preferences.set(try JSONEncoder().encode(tabs), forKey: AppSettings.folderTabsKey)

        XCTAssertEqual(ScreenshotCoordinator.savedTabs(from: preferences), tabs)
        XCTAssertEqual(ScreenshotCoordinator.savedTabs(from: InMemoryPreferences()), [])

        let legacy = InMemoryPreferences()
        legacy.set("/tmp/Legacy", forKey: AppSettings.selectedFolderPathKey)
        XCTAssertEqual(ScreenshotCoordinator.savedTabs(from: legacy).map(\.folderPath), ["/tmp/Legacy"])

        let selectedID = UUID()
        preferences.set(selectedID.uuidString, forKey: AppSettings.selectedFolderTabIDKey)
        XCTAssertEqual(ScreenshotCoordinator.savedSelectedTabID(from: preferences), selectedID)
        XCTAssertNil(ScreenshotCoordinator.savedSelectedTabID(from: InMemoryPreferences()))
    }


    func testFormatAndTemplateSettingsAreUsedAndClipboardStaysPNG() async throws {
        let preferences = makePreferences()
        preferences.setScreenshotFileFormat(.jpeg)
        preferences.setScreenshotFileNameTemplate("Cap {seq}")
        preferences.setCopyScreenshotToClipboard(true)
        let coordinator = makeCoordinator(selector: FakeSelector(result: selection(scale: 2)), preferences: preferences)

        let capturedURL = await coordinator.capture()
        let url = try XCTUnwrap(capturedURL)

        XCTAssertEqual(url.lastPathComponent, "Cap 001.jpg")
        XCTAssertEqual(AnnotationDocument.loadDPI(at: url), 144)
        XCTAssertNotNil(pasteboard.data(forType: .png))
    }

    // MARK: - 準備

    private func makePreferences() -> AppPreferences {
        let preferences = AppPreferences(userDefaults: InMemoryPreferences())
        preferences.setScreenshotFolderPath(temporaryDirectory.path)
        return preferences
    }

    private func makeCoordinator(
        capturer: FakeCapturer? = nil,
        selector: FakeSelector,
        alerts: FakeAlerts? = nil,
        preferences: AppPreferences? = nil,
        tabs: (tabs: [FolderTab], selectedTabID: FolderTab.ID?) = ([], nil),
        onSaved: @escaping @MainActor (URL) -> Void = { _ in },
        openEditor: @escaping @MainActor (URL, Bool) -> Void = { _, _ in }
    ) -> ScreenshotCoordinator {
        ScreenshotCoordinator(
            capturer: capturer ?? FakeCapturer(hasPermission: true),
            selector: selector,
            alerts: alerts ?? FakeAlerts(),
            preferences: preferences ?? makePreferences(),
            tabsProvider: { tabs },
            pasteboard: pasteboard,
            homeDirectory: temporaryDirectory,
            onSaved: onSaved,
            openEditor: openEditor
        )
    }

    private func selection(scale: CGFloat) -> ScreenshotSelection {
        ScreenshotSelection(image: TestImages.solid(width: 20, height: 10), scale: scale)
    }
}

@MainActor
private final class FakeCapturer: ScreenCapturing {
    private let permission: Bool
    private let shouldFail: Bool
    private let systemShowsDialog: Bool
    private(set) var permissionRequests = 0
    private(set) var captureCount = 0

    init(hasPermission: Bool, shouldFail: Bool = false, systemShowsDialog: Bool = false) {
        permission = hasPermission
        self.shouldFail = shouldFail
        self.systemShowsDialog = systemShowsDialog
    }

    func hasPermission() -> Bool {
        permission
    }

    func requestPermission() -> Bool {
        permissionRequests += 1
        return systemShowsDialog
    }

    func captureScreens() async throws -> [CapturedScreen] {
        captureCount += 1
        if shouldFail {
            throw ScreenCaptureError.noDisplays
        }
        return [CapturedScreen(screenFrame: CGRect(x: 0, y: 0, width: 20, height: 10), image: TestImages.solid(width: 20, height: 10))]
    }
}

@MainActor
private final class FakeSelector: ScreenshotSelecting {
    private let result: ScreenshotSelection?
    private let completesImmediately: Bool
    private var pendingCompletion: (@MainActor (ScreenshotSelection?) -> Void)?
    private(set) var wasShown = false

    init(result: ScreenshotSelection?, completesImmediately: Bool = true) {
        self.result = result
        self.completesImmediately = completesImmediately
    }

    func selectArea(on screens: [CapturedScreen], completion: @escaping @MainActor (ScreenshotSelection?) -> Void) {
        wasShown = true
        if completesImmediately {
            completion(result)
        } else {
            pendingCompletion = completion
        }
    }

    func complete() {
        pendingCompletion?(result)
        pendingCompletion = nil
    }
}

@MainActor
private final class FakeAlerts: ScreenshotAlerting {
    private(set) var events: [String] = []

    func showPermissionRequired() {
        events.append("permission")
    }

    func showCaptureFailed() {
        events.append("capture")
    }

    func showSaveFailed(folderURL: URL, copiedToClipboard: Bool) {
        events.append("save:\(folderURL.path)" + (copiedToClipboard ? ":copied" : ""))
    }
}

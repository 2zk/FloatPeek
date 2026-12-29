import AppKit
import Combine
import XCTest
@testable import FloatPeek

@MainActor
final class AppCoordinatorTests: XCTestCase {
    func testSettingsRequestUpdatesPresentationState() {
        let coordinator = AppCoordinator()

        coordinator.requestSettings()

        XCTAssertTrue(coordinator.isShowingSettings)
    }

    func testDismissingSettingsClearsPresentationState() {
        let coordinator = AppCoordinator()
        coordinator.requestSettings()

        coordinator.dismissSettings()

        XCTAssertFalse(coordinator.isShowingSettings)
    }

    func testWindowVisibilityFollowsLatestChange() {
        let coordinator = AppCoordinator()
        XCTAssertTrue(coordinator.isWindowVisible)

        coordinator.windowBecameHidden()
        XCTAssertFalse(coordinator.isWindowVisible)

        coordinator.windowBecameVisible()
        XCTAssertTrue(coordinator.isWindowVisible)
    }

    func testWindowManagerReportsMiniaturizeAndRestoreToCoordinator() {
        let coordinator = AppCoordinator()
        let windowManager = WindowManager(
            userDefaults: InMemoryPreferences(),
            coordinator: coordinator
        )

        windowManager.windowDidMiniaturize(
            Notification(name: NSWindow.didMiniaturizeNotification)
        )
        XCTAssertFalse(coordinator.isWindowVisible)

        windowManager.windowDidDeminiaturize(
            Notification(name: NSWindow.didDeminiaturizeNotification)
        )
        XCTAssertTrue(coordinator.isWindowVisible)
    }

    func testWindowManagerFollowsVisibilityChangedOutsideWindowManager() {
        let coordinator = AppCoordinator()
        let windowManager = WindowManager(
            userDefaults: InMemoryPreferences(),
            coordinator: coordinator
        )
        let window = makeWindow()
        windowManager.configure(window: window)
        defer {
            window.orderOut(nil)
        }

        // Dock やウインドウメニューなど、WindowManager を経由せずに表示・非表示が変わる場合
        coordinator.windowBecameHidden()
        window.orderFront(nil)
        windowManager.windowDidChangeOcclusionState(occlusionNotification(for: window))
        XCTAssertTrue(coordinator.isWindowVisible)

        window.orderOut(nil)
        windowManager.windowDidChangeOcclusionState(occlusionNotification(for: window))
        XCTAssertFalse(coordinator.isWindowVisible)
    }

    func testWindowManagerIgnoresVisibilityOfUnmanagedWindows() {
        let coordinator = AppCoordinator()
        let windowManager = WindowManager(
            userDefaults: InMemoryPreferences(),
            coordinator: coordinator
        )
        let managedWindow = makeWindow()
        let otherWindow = makeWindow()
        windowManager.configure(window: managedWindow)
        coordinator.windowBecameHidden()
        defer {
            otherWindow.orderOut(nil)
        }

        otherWindow.orderFront(nil)
        windowManager.windowDidChangeOcclusionState(occlusionNotification(for: otherWindow))

        XCTAssertFalse(coordinator.isWindowVisible)
    }

    func testCoordinatorPublishesVisibilityOnlyWhenItChanges() {
        let coordinator = AppCoordinator()
        var changeCount = 0
        let observation = coordinator.objectWillChange.sink { changeCount += 1 }
        defer {
            observation.cancel()
        }

        coordinator.windowBecameVisible()
        XCTAssertEqual(changeCount, 0)

        coordinator.windowBecameHidden()
        coordinator.windowBecameHidden()
        XCTAssertEqual(changeCount, 1)
    }

    func testAutoHideIsPostponedWhileQuickLookIsVisible() {
        XCTAssertFalse(shouldAutoHide(isPreviewing: true))
    }

    func testAutoHideIsAllowedWhenWindowIsIdle() {
        XCTAssertTrue(shouldAutoHide())
    }

    func testAutoHideIsPostponedWhilePointerIsInWindowOrMouseIsPressed() {
        XCTAssertFalse(shouldAutoHide(isPointerInWindow: true))
        XCTAssertFalse(shouldAutoHide(isMouseButtonPressed: true))
    }

    func testAutoHideIsPostponedWhileSettingsSheetIsAttached() {
        XCTAssertFalse(shouldAutoHide(hasAttachedSheet: true))
    }

    func testRevealRequestsAreDistinctForSameFile() {
        let coordinator = AppCoordinator()
        let url = URL(fileURLWithPath: "/tmp/shot.png")

        coordinator.requestReveal(of: url)
        let first = coordinator.fileRevealRequest
        coordinator.requestReveal(of: url)

        XCTAssertEqual(coordinator.fileRevealRequest?.url, url)
        XCTAssertNotEqual(coordinator.fileRevealRequest, first)
    }

    func testAutoHideDoesNotWaitForPreviewWhenWindowIsHidden() {
        XCTAssertTrue(shouldAutoHide(isWindowVisible: false, isPreviewing: true))
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 160, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        return window
    }

    private func occlusionNotification(for window: NSWindow) -> Notification {
        Notification(name: NSWindow.didChangeOcclusionStateNotification, object: window)
    }

    private func shouldAutoHide(
        isWindowVisible: Bool = true,
        isPreviewing: Bool = false,
        isPointerInWindow: Bool = false,
        isMouseButtonPressed: Bool = false,
        hasAttachedSheet: Bool = false
    ) -> Bool {
        WindowManager.shouldAutoHide(
            isWindowVisible: isWindowVisible,
            isPreviewing: isPreviewing,
            isPointerInWindow: isPointerInWindow,
            isMouseButtonPressed: isMouseButtonPressed,
            hasAttachedSheet: hasAttachedSheet
        )
    }
}

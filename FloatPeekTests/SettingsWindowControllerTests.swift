import AppKit
import XCTest
@testable import FloatPeek

@MainActor
final class SettingsWindowControllerTests: XCTestCase {
    private let visibleFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private var controllers: [SettingsWindowController] = []

    override func tearDown() {
        for controller in controllers {
            controller.window?.close()
        }
        controllers = []
        super.tearDown()
    }

    // MARK: - ウィンドウ枠

    func testKeepsTopEdgeWhenHeightChanges() {
        let frame = SettingsWindowController.frame(
            fittingContentHeight: 372,
            currentFrame: CGRect(x: 100, y: 300, width: 640, height: 500),
            chromeHeight: 28,
            visibleFrame: visibleFrame
        )

        XCTAssertEqual(frame, CGRect(x: 100, y: 400, width: 640, height: 400))
    }

    func testMovesUpWhenBottomWouldLeaveScreen() {
        let frame = SettingsWindowController.frame(
            fittingContentHeight: 572,
            currentFrame: CGRect(x: 100, y: 50, width: 640, height: 400),
            chromeHeight: 28,
            visibleFrame: visibleFrame
        )

        XCTAssertEqual(frame, CGRect(x: 100, y: 0, width: 640, height: 600))
    }

    func testIsLimitedToScreenHeight() {
        let frame = SettingsWindowController.frame(
            fittingContentHeight: 1500,
            currentFrame: CGRect(x: 100, y: 300, width: 640, height: 500),
            chromeHeight: 28,
            visibleFrame: visibleFrame
        )

        XCTAssertEqual(frame, CGRect(x: 100, y: 0, width: 640, height: 900))
    }

    func testMovesBackOntoScreenHorizontally() {
        let offRight = SettingsWindowController.frame(
            fittingContentHeight: 372,
            currentFrame: CGRect(x: 2000, y: 300, width: 640, height: 400),
            chromeHeight: 28,
            visibleFrame: visibleFrame
        )
        let offLeft = SettingsWindowController.frame(
            fittingContentHeight: 372,
            currentFrame: CGRect(x: -900, y: 300, width: 640, height: 400),
            chromeHeight: 28,
            visibleFrame: visibleFrame
        )

        XCTAssertEqual(offRight.minX, 800)
        XCTAssertEqual(offLeft.minX, 0)
    }

    func testKeepsFrameWithoutScreen() {
        let frame = SettingsWindowController.frame(
            fittingContentHeight: 372,
            currentFrame: CGRect(x: -900, y: -100, width: 640, height: 500),
            chromeHeight: 28,
            visibleFrame: nil
        )

        XCTAssertEqual(frame, CGRect(x: -900, y: 0, width: 640, height: 400))
    }

    func testWindowUsesNormalLevel() {
        let controller = makeController(coordinator: AppCoordinator())

        show(controller)

        XCTAssertEqual(controller.window?.level, .normal)
    }

    // MARK: - 開閉

    func testShowingOpensWindowAndUpdatesPresentationState() {
        let coordinator = AppCoordinator()
        let controller = makeController(coordinator: coordinator)

        show(controller)

        XCTAssertTrue(coordinator.isShowingSettings)
        XCTAssertEqual(controller.window?.isVisible, true)
        XCTAssertNotNil(controller.window?.contentView)
    }

    func testDismissingSettingsClosesWindow() {
        let coordinator = AppCoordinator()
        let controller = makeController(coordinator: coordinator)
        show(controller)

        coordinator.dismissSettings()

        XCTAssertEqual(controller.window?.isVisible, false)
        XCTAssertNil(controller.window?.contentView)
    }

    func testClosingWindowClearsPresentationState() {
        let coordinator = AppCoordinator()
        let controller = makeController(coordinator: coordinator)
        show(controller)

        controller.window?.close()

        XCTAssertFalse(coordinator.isShowingSettings)
        XCTAssertNil(controller.window?.contentView)
    }

    func testShowingAgainWhileOpenKeepsCurrentDraft() {
        let controller = makeController(coordinator: AppCoordinator())
        show(controller)
        let contentView = controller.window?.contentView

        show(controller)

        XCTAssertTrue(controller.window?.contentView === contentView)
    }

    func testShowingAfterCloseCreatesNewDraft() {
        let controller = makeController(coordinator: AppCoordinator())
        show(controller)
        let contentView = controller.window?.contentView
        controller.window?.close()

        show(controller)

        XCTAssertNotNil(controller.window?.contentView)
        XCTAssertFalse(controller.window?.contentView === contentView)
    }

    // MARK: - Helpers

    private func makeController(coordinator: AppCoordinator) -> SettingsWindowController {
        let controller = SettingsWindowController(
            coordinator: coordinator,
            frameAutosaveName: nil
        )
        controllers.append(controller)
        return controller
    }

    private func show(_ controller: SettingsWindowController) {
        let preferences = InMemoryPreferences()
        controller.show(
            preferences: AppPreferences(userDefaults: preferences),
            localization: LocalizationManager(userDefaults: preferences),
            tabManager: FolderTabManager(userDefaults: preferences),
            updateManager: UpdateManager()
        )
    }
}

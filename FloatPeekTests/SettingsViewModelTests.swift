import AppKit
import Carbon
import XCTest
@testable import FloatPeek

@MainActor
final class SettingsViewModelTests: XCTestCase {
    func testImageScalingDefaultsToEnabledAndPersistsDisabledValue() {
        let preferences = InMemoryPreferences()

        XCTAssertTrue(AppSettings.loadScaleImagesWithWindow(from: preferences))

        AppSettings.saveScaleImagesWithWindow(false, to: preferences)

        XCTAssertFalse(AppSettings.loadScaleImagesWithWindow(from: preferences))
    }

    func testDisplayedFileExtensionsDefaultToThumbnailsAndPersistEmptySelection() {
        let preferences = InMemoryPreferences()

        XCTAssertEqual(
            AppSettings.loadDisplayedFileExtensions(from: preferences),
            AppSettings.defaultDisplayedFileExtensions
        )
        XCTAssertTrue(
            AppSettings.defaultDisplayedFileExtensions
                .isDisjoint(with: AppSettings.allIconFileExtensions)
        )

        AppSettings.saveDisplayedFileExtensions([], to: preferences)

        XCTAssertEqual(AppSettings.loadDisplayedFileExtensions(from: preferences), [])
    }

    func testLegacyDisplayedExtensionsAddNewThumbnailsOnce() {
        let preferences = InMemoryPreferences()
        preferences.set(
            ["png", "txt"],
            forKey: AppSettings.displayedFileExtensionsKey
        )

        XCTAssertEqual(
            AppSettings.loadDisplayedFileExtensions(from: preferences),
            ["png", "txt", "webp", "tif", "tiff", "bmp", "svg"]
        )

        AppSettings.saveDisplayedFileExtensions(["png", "txt"], to: preferences)

        XCTAssertEqual(
            AppSettings.loadDisplayedFileExtensions(from: preferences),
            ["png", "txt"]
        )
    }

    func testLegacyEmptySelectionAddsOnlyNewThumbnails() {
        let preferences = InMemoryPreferences()
        preferences.set([], forKey: AppSettings.displayedFileExtensionsKey)

        XCTAssertEqual(
            AppSettings.loadDisplayedFileExtensions(from: preferences),
            ["webp", "tif", "tiff", "bmp", "svg"]
        )
    }

    func testBulkFileExtensionSelectionChangesOnlyTargetGroup() {
        let context = makeContext()
        context.viewModel.displayedFileExtensions = ["txt"]

        context.viewModel.setDisplayedFileExtensions(
            AppSettings.thumbnailFileExtensions,
            isDisplayed: true
        )

        XCTAssertEqual(
            context.viewModel.displayedFileExtensions,
            AppSettings.allThumbnailFileExtensions.union(["txt"])
        )

        context.viewModel.setDisplayedFileExtensions(
            AppSettings.thumbnailFileExtensions,
            isDisplayed: false
        )

        XCTAssertEqual(context.viewModel.displayedFileExtensions, ["txt"])

        context.viewModel.setDisplayedFileExtensions(
            AppSettings.iconFileExtensions,
            isDisplayed: false
        )

        XCTAssertEqual(context.viewModel.displayedFileExtensions, [])
        XCTAssertEqual(
            AppSettings.loadDisplayedFileExtensions(from: context.preferences),
            AppSettings.defaultDisplayedFileExtensions
        )
    }

    func testKeyboardShortcutDisplayNameListsModifiersAndKey() {
        let defaultShortcut = AppSettings.defaultShortcut
        XCTAssertEqual(defaultShortcut.displayName, "⌘⇧1")
        XCTAssertTrue(defaultShortcut.isValid)

        let allModifiers = KeyboardShortcut(
            keyCode: UInt32(kVK_F12),
            carbonModifiers: UInt32(cmdKey | optionKey | controlKey | shiftKey)
        )
        XCTAssertEqual(allModifiers.displayName, "⌘⌥⌃⇧F12")

        let space = KeyboardShortcut(
            keyCode: UInt32(kVK_Space),
            carbonModifiers: UInt32(controlKey)
        )
        XCTAssertEqual(space.displayName, "⌃" + localized("Space"))

        let unsupported = KeyboardShortcut(
            keyCode: UInt32(kVK_ANSI_Minus),
            carbonModifiers: UInt32(cmdKey)
        )
        XCTAssertFalse(unsupported.isValid)
        XCTAssertEqual(unsupported.displayName, "⌘" + localized("Unknown"))
    }

    func testKeyboardShortcutReadsCarbonModifiersFromEvent() throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command, .shift],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "k",
            charactersIgnoringModifiers: "k",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_K)
        ))

        XCTAssertEqual(
            KeyboardShortcut(event: event),
            KeyboardShortcut(
                keyCode: UInt32(kVK_ANSI_K),
                carbonModifiers: UInt32(cmdKey | shiftKey)
            )
        )
    }

    func testKeyboardShortcutRejectsShiftOnlyAndNoModifierEvents() throws {
        // Shift だけのショートカットは、ほかのアプリで大文字が打てなくなるので記録しない
        for flags: NSEvent.ModifierFlags in [[], [.shift]] {
            let event = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                characters: "k",
                charactersIgnoringModifiers: "k",
                isARepeat: false,
                keyCode: UInt16(kVK_ANSI_K)
            ))
            XCTAssertNil(KeyboardShortcut(event: event))
        }
    }

    func testQuickLookBackgroundColorDefaultsAndPersists() {
        let preferences = InMemoryPreferences()
        let color = QuickLookBackgroundColor(
            red: 0.1,
            green: 0.2,
            blue: 0.3
        )

        XCTAssertEqual(
            AppSettings.loadQuickLookBackgroundColor(from: preferences),
            .defaultColor
        )

        AppSettings.saveQuickLookBackgroundColor(color, to: preferences)

        XCTAssertEqual(
            AppSettings.loadQuickLookBackgroundColor(from: preferences),
            color
        )
    }

    func testQuickLookBackgroundColorFallsBackForInvalidColor() {
        let preferences = InMemoryPreferences()
        preferences.set(
            [1.1, 0.2, 0.3],
            forKey: AppSettings.quickLookBackgroundColorComponentsKey
        )

        let color = AppSettings.loadQuickLookBackgroundColor(from: preferences)

        XCTAssertEqual(
            color.colorComponents,
            QuickLookBackgroundColor.defaultColor.colorComponents
        )
    }

    func testQuickLookBackgroundColorMigratesLegacyBorderColor() {
        let preferences = InMemoryPreferences()
        preferences.set([0.1, 0.2, 0.3], forKey: "quickLookBorderColorComponents")

        XCTAssertEqual(
            AppSettings.loadQuickLookBackgroundColor(from: preferences),
            QuickLookBackgroundColor(red: 0.1, green: 0.2, blue: 0.3)
        )
    }

    func testAddingAndRemovingTabsKeepsSelectionValid() {
        let context = makeContext()

        context.viewModel.addTab()
        let addedTabID = context.viewModel.selectedTabID

        XCTAssertEqual(context.viewModel.tabs.count, 2)
        XCTAssertEqual(context.viewModel.tabs.last?.name, "Folder 2")

        context.viewModel.removeTab(id: addedTabID!)

        XCTAssertEqual(context.viewModel.tabs, context.initialTabs)
        XCTAssertEqual(context.viewModel.selectedTabID, context.initialTabs.first?.id)
    }

    func testChoosingFolderUpdatesDraftWithoutSavingTabs() {
        let folderURL = URL(fileURLWithPath: "/tmp/Images")
        let folderChooser = TestFolderChooser(folderURL: folderURL)
        let context = makeContext(folderChooser: folderChooser)
        let tabID = context.initialTabs[0].id

        context.viewModel.chooseFolder(for: tabID)

        XCTAssertEqual(context.viewModel.tabs[0].folderPath, folderURL.path)
        XCTAssertEqual(context.tabManager.tabs, context.initialTabs)
    }

    func testMovingFolderChangesDraftOrderAndSavePersistsIt() {
        let context = makeContext()
        context.viewModel.addTab()
        context.viewModel.addTab()
        let movedFolder = context.viewModel.tabs[2]
        let firstFolder = context.viewModel.tabs[0]

        context.viewModel.moveTab(id: movedFolder.id, to: firstFolder.id)

        XCTAssertEqual(
            context.viewModel.tabs.map(\.name),
            ["Folder 3", "First", "Folder 2"]
        )
        XCTAssertEqual(context.viewModel.selectedTabID, movedFolder.id)
        XCTAssertEqual(context.tabManager.tabs, context.initialTabs)

        XCTAssertTrue(context.viewModel.save())
        XCTAssertEqual(context.tabManager.tabs, context.viewModel.tabs)
    }

    func testSuccessfulSaveAppliesAllSettings() {
        let context = makeContext()
        let shortcut = KeyboardShortcut(
            keyCode: UInt32(kVK_ANSI_K),
            carbonModifiers: UInt32(cmdKey | optionKey)
        )
        context.viewModel.shortcut = shortcut
        context.viewModel.language = .japanese
        context.viewModel.scaleImagesWithWindow = false
        context.viewModel.displayedFileExtensions = ["png", "pdf"]
        context.viewModel.automaticallyChecksForUpdates = false
        context.viewModel.updateCheckFrequency = .monthly
        context.viewModel.quickLookBackgroundColor = QuickLookBackgroundColor(
            red: 0.1,
            green: 0.2,
            blue: 0.3
        )
        context.viewModel.addTab()

        XCTAssertTrue(context.viewModel.save())

        XCTAssertEqual(context.localization.language, .japanese)
        XCTAssertEqual(context.tabManager.tabs, context.viewModel.tabs)
        XCTAssertEqual(context.tabManager.selectedTabID, context.viewModel.selectedTabID)
        XCTAssertEqual(context.shortcutRegistrar.registeredShortcut, shortcut)
        XCTAssertEqual(context.appPreferences.shortcut, shortcut)
        XCTAssertEqual(KeyboardShortcut.load(from: context.preferences), shortcut)
        XCTAssertFalse(context.appPreferences.scaleImagesWithWindow)
        XCTAssertFalse(AppSettings.loadScaleImagesWithWindow(from: context.preferences))
        XCTAssertEqual(context.appPreferences.displayedFileExtensions, ["png", "pdf"])
        XCTAssertEqual(
            AppSettings.loadDisplayedFileExtensions(from: context.preferences),
            ["png", "pdf"]
        )
        XCTAssertEqual(
            context.appPreferences.quickLookBackgroundColor,
            context.viewModel.quickLookBackgroundColor
        )
        XCTAssertEqual(
            AppSettings.loadQuickLookBackgroundColor(from: context.preferences),
            context.viewModel.quickLookBackgroundColor
        )
        XCTAssertFalse(context.updateSettings.automaticallyChecksForUpdates)
        XCTAssertEqual(context.updateSettings.updateCheckFrequency, .monthly)
    }

    func testAutoHideDefaultsToDisabledAndClampsDelay() {
        let preferences = InMemoryPreferences()

        XCTAssertFalse(AppSettings.loadAutoHideEnabled(from: preferences))
        XCTAssertEqual(
            AppSettings.loadAutoHideDelaySeconds(from: preferences),
            AppSettings.defaultAutoHideDelaySeconds
        )

        AppSettings.saveAutoHideDelaySeconds(0, to: preferences)
        XCTAssertEqual(AppSettings.loadAutoHideDelaySeconds(from: preferences), 1)

        preferences.set(10_000, forKey: AppSettings.autoHideDelaySecondsKey)
        XCTAssertEqual(AppSettings.loadAutoHideDelaySeconds(from: preferences), 600)
    }

    func testAutoHideDraftIsAppliedOnlyOnSave() {
        let context = makeContext()

        context.viewModel.autoHideEnabled = true
        context.viewModel.autoHideDelaySeconds = 999

        XCTAssertFalse(context.appPreferences.autoHideEnabled)
        XCTAssertEqual(
            context.appPreferences.autoHideDelaySeconds,
            AppSettings.defaultAutoHideDelaySeconds
        )

        XCTAssertTrue(context.viewModel.save())

        XCTAssertTrue(context.appPreferences.autoHideEnabled)
        XCTAssertEqual(context.appPreferences.autoHideDelaySeconds, 600)
        XCTAssertEqual(context.viewModel.autoHideDelaySeconds, 600)
        XCTAssertTrue(AppSettings.loadAutoHideEnabled(from: context.preferences))
        XCTAssertEqual(AppSettings.loadAutoHideDelaySeconds(from: context.preferences), 600)
    }

    func testDraftStartsFromSavedSettings() {
        let preferences = InMemoryPreferences()
        let appPreferences = AppPreferences(userDefaults: preferences)
        appPreferences.setScaleImagesWithWindow(false)
        appPreferences.setDisplayedFileExtensions(["txt"])
        let updateSettings = TestUpdateSettings(
            automaticallyChecksForUpdates: false,
            updateCheckFrequency: .daily
        )

        let context = makeContext(
            preferences: preferences,
            appPreferences: appPreferences,
            updateSettings: updateSettings
        )

        XCTAssertFalse(context.viewModel.scaleImagesWithWindow)
        XCTAssertEqual(context.viewModel.displayedFileExtensions, ["txt"])
        XCTAssertFalse(context.viewModel.automaticallyChecksForUpdates)
        XCTAssertEqual(context.viewModel.updateCheckFrequency, .daily)
        XCTAssertEqual(context.viewModel.tabs, context.initialTabs)
        XCTAssertEqual(context.viewModel.selectedTabID, context.initialTabs[0].id)
    }

    func testImageScalingDraftIsNotAppliedBeforeSave() {
        let context = makeContext()

        context.viewModel.scaleImagesWithWindow = false
        context.viewModel.displayedFileExtensions = ["png"]
        context.viewModel.automaticallyChecksForUpdates = false
        context.viewModel.updateCheckFrequency = .daily
        context.viewModel.quickLookBackgroundColor = QuickLookBackgroundColor(
            red: 0.1,
            green: 0.2,
            blue: 0.3
        )

        assertSavedSettingsAreUnchanged(context)
        XCTAssertTrue(context.updateSettings.automaticallyChecksForUpdates)
        XCTAssertEqual(context.updateSettings.updateCheckFrequency, .weekly)
    }

    func testRegistrationFailureDoesNotApplyDraft() {
        let shortcutRegistrar = TestShortcutRegistrar(shouldRegister: false)
        let context = makeContext(shortcutRegistrar: shortcutRegistrar)
        // 変えたショートカットだけを登録し直すので、失敗させるには値を変える
        context.viewModel.shortcut = changedToggleShortcut
        context.viewModel.language = .japanese
        context.viewModel.scaleImagesWithWindow = false
        context.viewModel.displayedFileExtensions = ["png"]
        context.viewModel.quickLookBackgroundColor = QuickLookBackgroundColor(
            red: 0.1,
            green: 0.2,
            blue: 0.3
        )
        context.viewModel.addTab()

        XCTAssertFalse(context.viewModel.save())

        XCTAssertEqual(context.localization.language, .english)
        XCTAssertEqual(context.tabManager.tabs, context.initialTabs)
        assertSavedSettingsAreUnchanged(context)
        XCTAssertNotNil(context.viewModel.errorMessage)
        XCTAssertEqual(context.viewModel.errorPane, .general)
    }

    // MARK: - 保存エラーのタブ

    func testErrorPaneIsNilInitiallyAndAfterSuccessfulSave() {
        let context = makeContext()
        XCTAssertNil(context.viewModel.errorPane)

        XCTAssertTrue(context.viewModel.save())

        XCTAssertNil(context.viewModel.errorPane)
    }

    func testRestoringDefaultOrRecordingShortcutClearsToggleError() {
        let context = makeContext(shortcutRegistrar: TestShortcutRegistrar(shouldRegister: false))
        context.viewModel.shortcut = changedToggleShortcut
        XCTAssertFalse(context.viewModel.save())
        XCTAssertEqual(context.viewModel.errorPane, .general)

        context.viewModel.restoreDefaultShortcut()
        XCTAssertNil(context.viewModel.errorMessage)
        XCTAssertNil(context.viewModel.errorPane)

        context.viewModel.shortcut = changedToggleShortcut
        XCTAssertFalse(context.viewModel.save())
        context.viewModel.shortcut = KeyboardShortcut(
            keyCode: UInt32(kVK_ANSI_L),
            carbonModifiers: UInt32(cmdKey | optionKey)
        )
        XCTAssertNil(context.viewModel.errorMessage)
        XCTAssertNil(context.viewModel.errorPane)
    }

    func testClearingOrRecordingScreenshotShortcutClearsScreenshotError() {
        let context = makeContext()
        context.viewModel.screenshotShortcut = context.viewModel.shortcut
        XCTAssertFalse(context.viewModel.save())
        // 撮影のショートカットも一般タブにあるので、一般タブを開く
        XCTAssertEqual(context.viewModel.errorPane, .general)

        context.viewModel.clearScreenshotShortcut()
        XCTAssertNil(context.viewModel.screenshotErrorMessage)
        XCTAssertNil(context.viewModel.errorPane)

        context.viewModel.screenshotShortcut = context.viewModel.shortcut
        XCTAssertFalse(context.viewModel.save())
        context.viewModel.screenshotShortcut = screenshotShortcut
        XCTAssertNil(context.viewModel.screenshotErrorMessage)
        XCTAssertNil(context.viewModel.errorPane)
    }

    // MARK: - スクリーンショット

    private let screenshotShortcut = KeyboardShortcut(
        keyCode: UInt32(kVK_ANSI_6),
        carbonModifiers: UInt32(cmdKey | shiftKey)
    )

    func testScreenshotSettingsDefaultToUnsetWithCopyAndEditorOn() {
        let context = makeContext()

        XCTAssertNil(context.viewModel.screenshotShortcut)
        XCTAssertEqual(context.viewModel.screenshotFolderPath, "")
        XCTAssertTrue(context.viewModel.copyScreenshotToClipboard)
        XCTAssertTrue(context.viewModel.openEditorAfterScreenshot)
        XCTAssertNil(context.appPreferences.screenshotShortcut)
        XCTAssertTrue(context.appPreferences.copyScreenshotToClipboard)
        XCTAssertTrue(context.appPreferences.openEditorAfterScreenshot)
    }

    func testScreenshotSettingsAreSavedAndRegistered() {
        let folderChooser = TestFolderChooser(folderURL: URL(fileURLWithPath: "/tmp/Shots", isDirectory: true))
        let context = makeContext(folderChooser: folderChooser)
        context.viewModel.screenshotShortcut = screenshotShortcut
        context.viewModel.chooseScreenshotFolder()
        context.viewModel.copyScreenshotToClipboard = true

        XCTAssertNil(context.appPreferences.screenshotShortcut, "保存するまでは反映しない")
        XCTAssertTrue(context.viewModel.save())

        XCTAssertEqual(context.shortcutRegistrar.registrations[.captureScreenshot], screenshotShortcut)
        let reloaded = AppPreferences(userDefaults: context.preferences)
        XCTAssertEqual(reloaded.screenshotShortcut, screenshotShortcut)
        XCTAssertEqual(reloaded.screenshotFolderPath, "/tmp/Shots")
        XCTAssertTrue(reloaded.copyScreenshotToClipboard)
    }

    func testClearingScreenshotSettingsRemovesSavedValues() {
        let folderChooser = TestFolderChooser(folderURL: URL(fileURLWithPath: "/tmp/Shots", isDirectory: true))
        let context = makeContext(folderChooser: folderChooser)
        context.viewModel.screenshotShortcut = screenshotShortcut
        context.viewModel.chooseScreenshotFolder()
        XCTAssertTrue(context.viewModel.save())

        context.viewModel.clearScreenshotShortcut()
        context.viewModel.clearScreenshotFolder()
        XCTAssertTrue(context.viewModel.save())

        XCTAssertNil(context.shortcutRegistrar.registrations[.captureScreenshot])
        XCTAssertNil(context.preferences.object(forKey: AppSettings.screenshotShortcutKeyCodeKey))
        XCTAssertNil(context.preferences.object(forKey: AppSettings.screenshotFolderPathKey))
        XCTAssertNil(AppPreferences(userDefaults: context.preferences).screenshotShortcut)
    }

    func testSwappingToggleAndScreenshotShortcutsCanBeSaved() {
        let context = makeContext()
        let toggleShortcut = context.viewModel.shortcut
        context.viewModel.screenshotShortcut = screenshotShortcut
        XCTAssertTrue(context.viewModel.save())

        context.viewModel.shortcut = screenshotShortcut
        context.viewModel.screenshotShortcut = toggleShortcut

        XCTAssertTrue(context.viewModel.save())
        XCTAssertEqual(context.shortcutRegistrar.registrations[.toggleWindow], screenshotShortcut)
        XCTAssertEqual(context.shortcutRegistrar.registrations[.captureScreenshot], toggleShortcut)
        XCTAssertEqual(context.appPreferences.shortcut, screenshotShortcut)
        XCTAssertEqual(context.appPreferences.screenshotShortcut, toggleShortcut)
    }

    func testToggleRegistrationFailureKeepsSavedScreenshotShortcut() {
        let context = makeContext()
        context.viewModel.screenshotShortcut = screenshotShortcut
        XCTAssertTrue(context.viewModel.save())

        // 撮影側を外した後に表示切り替えの登録が失敗しても、撮影側は元に戻る
        let failing = TestShortcutRegistrar(failingIDs: [.toggleWindow])
        let failingContext = makeContext(shortcutRegistrar: failing, preferences: context.preferences)
        _ = failing.registerShortcut(screenshotShortcut, for: .captureScreenshot) {}
        failingContext.viewModel.shortcut = KeyboardShortcut(
            keyCode: UInt32(kVK_ANSI_K),
            carbonModifiers: UInt32(cmdKey | optionKey)
        )

        XCTAssertFalse(failingContext.viewModel.save())
        XCTAssertEqual(failing.registrations[.captureScreenshot], screenshotShortcut)
    }

    func testScreenshotShortcutSameAsToggleShortcutIsRejected() {
        let context = makeContext()
        context.viewModel.screenshotShortcut = context.viewModel.shortcut

        XCTAssertFalse(context.viewModel.save())

        XCTAssertNotNil(context.viewModel.screenshotErrorMessage)
        XCTAssertEqual(context.viewModel.errorPane, .general)
        XCTAssertNil(context.shortcutRegistrar.registrations[.captureScreenshot])
        XCTAssertNil(context.appPreferences.screenshotShortcut)
    }

    func testScreenshotRegistrationFailureRestoresToggleShortcutAndSavesNothing() {
        let shortcutRegistrar = TestShortcutRegistrar(failingIDs: [.captureScreenshot])
        let context = makeContext(shortcutRegistrar: shortcutRegistrar)
        let savedToggleShortcut = context.appPreferences.shortcut
        context.viewModel.shortcut = KeyboardShortcut(
            keyCode: UInt32(kVK_ANSI_K),
            carbonModifiers: UInt32(cmdKey | optionKey)
        )
        context.viewModel.screenshotShortcut = screenshotShortcut
        context.viewModel.copyScreenshotToClipboard = false

        XCTAssertFalse(context.viewModel.save())

        XCTAssertEqual(shortcutRegistrar.registrations[.toggleWindow], savedToggleShortcut)
        XCTAssertNil(shortcutRegistrar.registrations[.captureScreenshot])
        XCTAssertEqual(context.appPreferences.shortcut, savedToggleShortcut)
        XCTAssertNil(context.appPreferences.screenshotShortcut)
        XCTAssertTrue(context.appPreferences.copyScreenshotToClipboard)
        XCTAssertNotNil(context.viewModel.screenshotErrorMessage)
        XCTAssertEqual(context.viewModel.errorPane, .general)
    }

    private func assertSavedSettingsAreUnchanged(
        _ context: TestContext,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(context.appPreferences.scaleImagesWithWindow, file: file, line: line)
        XCTAssertTrue(
            AppSettings.loadScaleImagesWithWindow(from: context.preferences),
            file: file,
            line: line
        )
        XCTAssertEqual(
            context.appPreferences.displayedFileExtensions,
            AppSettings.defaultDisplayedFileExtensions,
            file: file,
            line: line
        )
        XCTAssertEqual(
            AppSettings.loadDisplayedFileExtensions(from: context.preferences),
            AppSettings.defaultDisplayedFileExtensions,
            file: file,
            line: line
        )
        XCTAssertEqual(
            context.appPreferences.quickLookBackgroundColor,
            .defaultColor,
            file: file,
            line: line
        )
        XCTAssertEqual(
            AppSettings.loadQuickLookBackgroundColor(from: context.preferences),
            .defaultColor,
            file: file,
            line: line
        )
    }


    func testScreenshotFileSettingsDefaultToPNGAndDefaultTemplate() {
        let context = makeContext()

        XCTAssertEqual(context.viewModel.screenshotFileFormat, .png)
        XCTAssertEqual(context.viewModel.screenshotFileNameTemplate, ScreenshotGeometry.defaultFileNameTemplate)
        XCTAssertTrue(context.viewModel.isDefaultScreenshotFileNameTemplate)
    }

    func testScreenshotFileSettingsAreSavedTrimmed() {
        let context = makeContext()
        context.viewModel.screenshotFileFormat = .jpeg
        context.viewModel.screenshotFileNameTemplate = "  Cap {seq} "

        XCTAssertEqual(context.appPreferences.screenshotFileFormat, .png, "保存するまでは反映しない")
        XCTAssertTrue(context.viewModel.save())

        let reloaded = AppPreferences(userDefaults: context.preferences)
        XCTAssertEqual(reloaded.screenshotFileFormat, .jpeg)
        XCTAssertEqual(reloaded.screenshotFileNameTemplate, "Cap {seq}")
        XCTAssertEqual(context.viewModel.screenshotFileNameTemplate, "Cap {seq}")
    }

    func testBlankScreenshotTemplateRestoresDefault() {
        let preferences = InMemoryPreferences()
        preferences.set("Old {seq}", forKey: AppSettings.screenshotFileNameTemplateKey)
        let context = makeContext(preferences: preferences)
        context.viewModel.screenshotFileNameTemplate = "   "

        XCTAssertTrue(context.viewModel.save())

        XCTAssertNil(preferences.object(forKey: AppSettings.screenshotFileNameTemplateKey))
        XCTAssertEqual(context.viewModel.screenshotFileNameTemplate, ScreenshotGeometry.defaultFileNameTemplate)
    }

    func testUnknownScreenshotFormatIsReadAsPNG() {
        let preferences = InMemoryPreferences()
        preferences.set("heic", forKey: AppSettings.screenshotFileFormatKey)

        XCTAssertEqual(AppPreferences(userDefaults: preferences).screenshotFileFormat, .png)
    }

    func testScreenshotFileNamePreviewUsesTemplateAndFormat() throws {
        let context = makeContext()
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let epoch = Date(timeIntervalSince1970: 0)

        XCTAssertEqual(
            context.viewModel.screenshotFileNamePreview(date: epoch, timeZone: utc),
            "Screenshot 1970-01-01 00.00.00.png"
        )

        context.viewModel.screenshotFileFormat = .jpeg
        context.viewModel.screenshotFileNameTemplate = "Cap {seq}"
        XCTAssertEqual(context.viewModel.screenshotFileNamePreview(date: epoch, timeZone: utc), "Cap 001.jpg")

        context.viewModel.resetScreenshotFileNameTemplate()
        XCTAssertTrue(context.viewModel.isDefaultScreenshotFileNameTemplate)
    }

    // MARK: - 変更したショートカットだけの登録

    private let changedToggleShortcut = KeyboardShortcut(
        keyCode: UInt32(kVK_ANSI_K),
        carbonModifiers: UInt32(cmdKey | optionKey)
    )

    func testUnchangedShortcutRegistrationFailureDoesNotBlockSaving() {
        // 起動時に登録できなかったキーが残っていても、ほかの設定は保存できる
        let context = makeContext(shortcutRegistrar: TestShortcutRegistrar(shouldRegister: false))
        context.viewModel.language = .japanese

        XCTAssertTrue(context.viewModel.save())

        XCTAssertEqual(context.localization.language, .japanese)
        XCTAssertNil(context.viewModel.errorMessage)
    }

    func testChangingOnlyToggleShortcutKeepsScreenshotRegistration() {
        let context = makeContext()
        context.viewModel.screenshotShortcut = screenshotShortcut
        XCTAssertTrue(context.viewModel.save())

        context.viewModel.shortcut = changedToggleShortcut
        XCTAssertTrue(context.viewModel.save())

        XCTAssertEqual(context.shortcutRegistrar.registrations[.toggleWindow], changedToggleShortcut)
        XCTAssertEqual(context.shortcutRegistrar.registrations[.captureScreenshot], screenshotShortcut)
        XCTAssertFalse(context.shortcutRegistrar.unregisteredIDs.contains(.captureScreenshot))
    }

    func testChangingToggleShortcutClearsScreenshotDuplicateError() {
        let context = makeContext()
        context.viewModel.screenshotShortcut = context.viewModel.shortcut
        XCTAssertFalse(context.viewModel.save())
        XCTAssertNotNil(context.viewModel.screenshotErrorMessage)

        context.viewModel.shortcut = changedToggleShortcut

        XCTAssertNil(context.viewModel.screenshotErrorMessage)
        XCTAssertNil(context.viewModel.errorPane)
    }

    // MARK: - 記録中の一時停止

    func testRecordingSuspendsShortcutsAndSavingResumesThem() {
        let context = makeContext()

        context.viewModel.setRecordingShortcut(true)
        XCTAssertEqual(context.shortcutRegistrar.suspendedStates, [true])

        XCTAssertTrue(context.viewModel.save())
        XCTAssertEqual(context.shortcutRegistrar.suspendedStates, [true, false])
    }

    // MARK: - 撮影後の動作・権限・保存先

    func testOpenEditorAfterScreenshotIsSavedOnlyOnSave() {
        let context = makeContext()
        context.viewModel.openEditorAfterScreenshot = false
        XCTAssertTrue(AppSettings.loadOpenEditorAfterScreenshot(from: context.preferences))

        XCTAssertTrue(context.viewModel.save())

        XCTAssertFalse(context.appPreferences.openEditorAfterScreenshot)
        XCTAssertFalse(AppSettings.loadOpenEditorAfterScreenshot(from: context.preferences))
    }

    func testScreenCapturePermissionRequestOpensSystemSettingsWhenNoDialog() {
        let permission = TestScreenCapturePermission(hasPermission: false, requestResult: false)
        var openedURLs: [URL] = []
        let context = makeContext(screenCapturePermission: permission, openURL: { openedURLs.append($0) })
        XCTAssertFalse(context.viewModel.hasScreenCapturePermission)

        context.viewModel.requestScreenCapturePermission()
        XCTAssertEqual(openedURLs, [ScreenCapturer.screenRecordingSettingsURL].compactMap { $0 })

        permission.hasPermissionValue = true
        context.viewModel.refreshScreenCapturePermission()
        XCTAssertTrue(context.viewModel.hasScreenCapturePermission)
    }

    func testScreenCapturePermissionRequestShowsOnlySystemDialogFirstTime() {
        let permission = TestScreenCapturePermission(hasPermission: false, requestResult: true)
        var openedURLs: [URL] = []
        let context = makeContext(screenCapturePermission: permission, openURL: { openedURLs.append($0) })

        context.viewModel.requestScreenCapturePermission()

        XCTAssertEqual(permission.requestCount, 1)
        XCTAssertTrue(openedURLs.isEmpty)
    }

    func testScreenshotFolderWarningAppearsOnlyForMissingCustomFolder() {
        let context = makeContext(directoryExists: { $0 == "/exists" })
        XCTAssertNil(context.viewModel.screenshotFolderWarning)

        context.viewModel.screenshotFolderPath = "/missing"
        XCTAssertNotNil(context.viewModel.screenshotFolderWarning)

        context.viewModel.screenshotFolderPath = "/exists"
        XCTAssertNil(context.viewModel.screenshotFolderWarning)
    }

    func testDefaultScreenshotFolderFollowsSelectedDraftTab() {
        let context = makeContext()
        XCTAssertEqual(context.viewModel.defaultScreenshotFolderPath, "/tmp/First")

        context.viewModel.addTab()
        let secondID = context.viewModel.tabs[1].id
        context.viewModel.tabs[1].folderPath = "/tmp/Second"
        context.viewModel.selectTab(id: secondID)

        XCTAssertEqual(context.viewModel.defaultScreenshotFolderPath, "/tmp/Second")
    }

    func testImageDoubleClickActionIsSavedOnlyOnSave() {
        let context = makeContext()
        XCTAssertEqual(context.viewModel.imageDoubleClickAction, .openInPreview)

        context.viewModel.imageDoubleClickAction = .editInFloatPeek
        XCTAssertEqual(context.appPreferences.imageDoubleClickAction, .openInPreview)

        XCTAssertTrue(context.viewModel.save())
        XCTAssertEqual(context.appPreferences.imageDoubleClickAction, .editInFloatPeek)
        XCTAssertEqual(AppSettings.loadImageDoubleClickAction(from: context.preferences), .editInFloatPeek)
    }

    func testUnknownImageDoubleClickActionFallsBackToPreview() {
        let preferences = InMemoryPreferences()
        preferences.set("unknown", forKey: AppSettings.imageDoubleClickActionKey)

        XCTAssertEqual(AppSettings.loadImageDoubleClickAction(from: preferences), .openInPreview)
    }

    func testRecordingShortcutStateIsTrackedAndClearedOnSave() {
        let context = makeContext()

        context.viewModel.setRecordingShortcut(true)
        XCTAssertTrue(context.viewModel.isRecordingShortcut)

        XCTAssertTrue(context.viewModel.save())
        XCTAssertFalse(context.viewModel.isRecordingShortcut)
    }

    func testSettingsPanesWrapAroundInBothDirections() {
        XCTAssertEqual(
            SettingsPane.allCases,
            [.general, .display, .screenshot, .clipboard, .clipboardList, .updates]
        )
        XCTAssertEqual(SettingsPane.general.next, .display)
        XCTAssertEqual(SettingsPane.updates.next, .general)
        XCTAssertEqual(SettingsPane.general.previous, .updates)
        XCTAssertEqual(SettingsPane.screenshot.previous, .display)
    }

    func testControlTabSwitchesSettingsPanes() {
        XCTAssertEqual(SettingsPaneKeyBridge.direction(keyCode: kVK_Tab, modifiers: .control), .next)
        XCTAssertEqual(
            SettingsPaneKeyBridge.direction(keyCode: kVK_Tab, modifiers: [.control, .shift]),
            .previous
        )
        // 修飾キーなしの Tab はフォーカス移動に使うので扱わない
        XCTAssertNil(SettingsPaneKeyBridge.direction(keyCode: kVK_Tab, modifiers: []))
        XCTAssertNil(SettingsPaneKeyBridge.direction(keyCode: kVK_Tab, modifiers: [.command]))
        XCTAssertNil(SettingsPaneKeyBridge.direction(keyCode: kVK_Tab, modifiers: [.control, .option]))
        XCTAssertNil(SettingsPaneKeyBridge.direction(keyCode: kVK_ANSI_A, modifiers: .control))
        // CapsLock などの無関係なフラグは無視する
        XCTAssertEqual(
            SettingsPaneKeyBridge.direction(keyCode: kVK_Tab, modifiers: [.control, .capsLock]),
            .next
        )
    }

    func testListSelectionWhileSettingsAreOpenIsKeptOnSave() {
        let first = FolderTab(name: "First", folderPath: "/tmp/First")
        let second = FolderTab(name: "Second", folderPath: "/tmp/Second")
        let context = makeContext(initialTabs: [first, second])

        context.tabManager.selectTab(id: second.id)

        XCTAssertEqual(context.viewModel.selectedTabID, second.id)

        context.viewModel.language = .japanese
        XCTAssertTrue(context.viewModel.save())

        XCTAssertEqual(context.tabManager.selectedTabID, second.id)
    }

    func testListSelectionOfTabRemovedInDraftDoesNotChangeDraftSelection() {
        let first = FolderTab(name: "First", folderPath: "/tmp/First")
        let second = FolderTab(name: "Second", folderPath: "/tmp/Second")
        let context = makeContext(initialTabs: [first, second])

        context.viewModel.removeTab(id: second.id)
        context.tabManager.selectTab(id: second.id)

        XCTAssertEqual(context.viewModel.selectedTabID, first.id)
    }

    // MARK: - クリップボード履歴

    func testClipboardHistoryDefaultsAndLimitClamping() {
        let preferences = InMemoryPreferences()
        let appPreferences = AppPreferences(userDefaults: preferences)

        XCTAssertTrue(appPreferences.clipboardHistoryEnabled)
        XCTAssertEqual(appPreferences.clipboardTextHistoryLimit, 100)
        XCTAssertEqual(appPreferences.clipboardImageHistoryLimit, 50)
        XCTAssertEqual(appPreferences.clipboardHistoryShortcut, AppSettings.defaultClipboardHistoryShortcut)

        appPreferences.setClipboardHistoryLimits(text: 0, image: 9_999)

        XCTAssertEqual(appPreferences.clipboardTextHistoryLimit, 1)
        XCTAssertEqual(appPreferences.clipboardImageHistoryLimit, 200)
    }

    func testClipboardShortcutIsRegisteredAndRemovedWhenHistoryIsDisabled() {
        let context = makeContext()
        XCTAssertTrue(context.viewModel.save())
        XCTAssertEqual(
            context.shortcutRegistrar.registrations[.showClipboardHistory],
            AppSettings.defaultClipboardHistoryShortcut
        )

        context.viewModel.clipboardHistoryEnabled = false
        XCTAssertTrue(context.viewModel.save())

        XCTAssertNil(context.shortcutRegistrar.registrations[.showClipboardHistory])
        XCTAssertFalse(AppPreferences(userDefaults: context.preferences).clipboardHistoryEnabled)
    }

    func testClipboardShortcutUsedByAnotherFloatPeekShortcutIsRejected() {
        let context = makeContext()
        context.viewModel.clipboardHistoryShortcut = context.viewModel.shortcut

        XCTAssertFalse(context.viewModel.save())

        XCTAssertNotNil(context.viewModel.clipboardErrorMessage)
        XCTAssertEqual(context.viewModel.errorPane, .clipboard)
        XCTAssertEqual(context.appPreferences.clipboardHistoryShortcut, AppSettings.defaultClipboardHistoryShortcut)
    }

    func testClipboardRegistrationFailureSavesNothing() {
        let shortcutRegistrar = TestShortcutRegistrar(failingIDs: [.showClipboardHistory])
        let context = makeContext(shortcutRegistrar: shortcutRegistrar)
        let changedShortcut = KeyboardShortcut(
            keyCode: UInt32(kVK_ANSI_V),
            carbonModifiers: UInt32(cmdKey | optionKey)
        )
        context.viewModel.clipboardHistoryShortcut = changedShortcut
        context.viewModel.clipboardTextHistoryLimit = 20

        XCTAssertFalse(context.viewModel.save())

        XCTAssertNotNil(context.viewModel.clipboardErrorMessage)
        XCTAssertEqual(context.appPreferences.clipboardHistoryShortcut, AppSettings.defaultClipboardHistoryShortcut)
        XCTAssertEqual(context.appPreferences.clipboardTextHistoryLimit, 100)
    }

    func testClipboardFailureAfterSwappingShortcutsRestoresBothSwappedShortcuts() {
        let context = makeContext()
        let toggleShortcut = context.viewModel.shortcut
        context.viewModel.screenshotShortcut = screenshotShortcut
        XCTAssertTrue(context.viewModel.save())

        // 表示切り替えと撮影を入れ替え、同時にクリップボードを登録できないキーへ変える
        let failing = TestShortcutRegistrar(failingIDs: [.showClipboardHistory])
        let failingContext = makeContext(shortcutRegistrar: failing, preferences: context.preferences)
        _ = failing.registerShortcut(toggleShortcut, for: .toggleWindow) {}
        _ = failing.registerShortcut(screenshotShortcut, for: .captureScreenshot) {}
        failingContext.viewModel.shortcut = screenshotShortcut
        failingContext.viewModel.screenshotShortcut = toggleShortcut
        failingContext.viewModel.clipboardHistoryShortcut = KeyboardShortcut(
            keyCode: UInt32(kVK_ANSI_V),
            carbonModifiers: UInt32(cmdKey | optionKey)
        )

        XCTAssertFalse(failingContext.viewModel.save())

        XCTAssertEqual(failing.registrations[.toggleWindow], toggleShortcut)
        XCTAssertEqual(failing.registrations[.captureScreenshot], screenshotShortcut)
        XCTAssertEqual(failingContext.appPreferences.shortcut, toggleShortcut)
        XCTAssertEqual(failingContext.appPreferences.screenshotShortcut, screenshotShortcut)
        XCTAssertNotNil(failingContext.viewModel.clipboardErrorMessage)
    }

    func testSnippetShortcutIsUnsetByDefaultAndRegisteredOnlyWhileHistoryIsOn() {
        let context = makeContext()
        XCTAssertNil(context.viewModel.snippetShortcut)
        let snippetShortcut = KeyboardShortcut(keyCode: UInt32(kVK_ANSI_B), carbonModifiers: UInt32(cmdKey | shiftKey))
        context.viewModel.snippetShortcut = snippetShortcut

        XCTAssertTrue(context.viewModel.save())
        XCTAssertEqual(context.shortcutRegistrar.registrations[.showSnippets], snippetShortcut)
        XCTAssertEqual(AppPreferences(userDefaults: context.preferences).snippetShortcut, snippetShortcut)

        context.viewModel.clipboardHistoryEnabled = false
        XCTAssertTrue(context.viewModel.save())
        XCTAssertNil(context.shortcutRegistrar.registrations[.showSnippets], "同じポップアップを使うので、記録をオフにしたら外す")
        XCTAssertEqual(context.appPreferences.snippetShortcut, snippetShortcut, "設定した値は残す")

        context.viewModel.clipboardHistoryEnabled = true
        context.viewModel.clearSnippetShortcut()
        XCTAssertTrue(context.viewModel.save())
        XCTAssertNil(context.shortcutRegistrar.registrations[.showSnippets])
        XCTAssertNil(context.appPreferences.snippetShortcut)
    }

    func testSnippetShortcutUsedByClipboardHistoryIsRejected() {
        let context = makeContext()
        context.viewModel.snippetShortcut = context.viewModel.clipboardHistoryShortcut

        XCTAssertFalse(context.viewModel.save())

        XCTAssertNotNil(context.viewModel.clipboardErrorMessage)
        XCTAssertEqual(context.viewModel.errorPane, .clipboard)
        XCTAssertNil(context.appPreferences.snippetShortcut)
    }

    func testSnippetRegistrationFailureRestoresChangedClipboardShortcutAndSavesNothing() {
        let shortcutRegistrar = TestShortcutRegistrar(failingIDs: [.showSnippets])
        let context = makeContext(shortcutRegistrar: shortcutRegistrar)
        _ = shortcutRegistrar.registerShortcut(AppSettings.defaultClipboardHistoryShortcut, for: .showClipboardHistory) {}
        context.viewModel.clipboardHistoryShortcut = KeyboardShortcut(
            keyCode: UInt32(kVK_ANSI_V),
            carbonModifiers: UInt32(cmdKey | optionKey)
        )
        context.viewModel.snippetShortcut = KeyboardShortcut(
            keyCode: UInt32(kVK_ANSI_B),
            carbonModifiers: UInt32(cmdKey | shiftKey)
        )

        XCTAssertFalse(context.viewModel.save())

        XCTAssertEqual(
            shortcutRegistrar.registrations[.showClipboardHistory],
            AppSettings.defaultClipboardHistoryShortcut,
            "同時に変えた履歴のショートカットも保存済みの値へ戻す"
        )
        XCTAssertNil(shortcutRegistrar.registrations[.showSnippets])
        XCTAssertEqual(context.appPreferences.clipboardHistoryShortcut, AppSettings.defaultClipboardHistoryShortcut)
        XCTAssertNil(context.appPreferences.snippetShortcut)
        XCTAssertNotNil(context.viewModel.clipboardErrorMessage)
    }

    func testEditSnippetsOpensEditorWithoutSaving() {
        var openCount = 0
        let preferences = InMemoryPreferences()
        let viewModel = SettingsViewModel(
            preferences: AppPreferences(userDefaults: preferences),
            localization: LocalizationManager(userDefaults: preferences),
            tabManager: FolderTabManager(userDefaults: preferences),
            updateSettings: TestUpdateSettings(),
            shortcutRegistrar: TestShortcutRegistrar(),
            onToggleWindow: {},
            onEditSnippets: { openCount += 1 }
        )

        viewModel.editSnippets()

        XCTAssertEqual(openCount, 1)
    }

    func testShortcutThatCouldNotBeRestoredAfterRecordingIsReported() {
        let shortcutRegistrar = TestShortcutRegistrar()
        let context = makeContext(shortcutRegistrar: shortcutRegistrar)
        context.viewModel.setRecordingShortcut(true)
        shortcutRegistrar.failingRestoreIDs = [.toggleWindow, .showClipboardHistory]

        context.viewModel.setRecordingShortcut(false)

        XCTAssertNotNil(context.viewModel.errorMessage, "表示切り替えが効かなくなったことを知らせる")
        XCTAssertNotNil(context.viewModel.clipboardErrorMessage)
        XCTAssertNil(context.viewModel.screenshotErrorMessage)
    }

    func testSavedShortcutWithoutRequiredModifierFallsBackToDefault() {
        let preferences = InMemoryPreferences()
        let shiftOnly = KeyboardShortcut(keyCode: UInt32(kVK_ANSI_A), carbonModifiers: UInt32(shiftKey))
        shiftOnly.save(to: preferences)
        AppSettings.saveScreenshotShortcut(shiftOnly, to: preferences)

        XCTAssertEqual(KeyboardShortcut.load(from: preferences), AppSettings.defaultShortcut)
        XCTAssertNil(AppSettings.loadScreenshotShortcut(from: preferences))
        XCTAssertFalse(shiftOnly.isValid)
        XCTAssertTrue(KeyboardShortcut(keyCode: UInt32(kVK_ANSI_A), carbonModifiers: UInt32(optionKey | shiftKey)).isValid)
    }

    func testDebugBuildDoesNotStartUpdater() {
        let feedURL = "https://example.com/appcast.xml"
        let publicKey = "public-key"
        XCTAssertTrue(SparkleUpdateDriver.hasValidConfiguration(
            bundleIdentifier: "com.floatpeek.FloatPeek",
            feedURL: feedURL,
            publicKey: publicKey
        ))
        XCTAssertFalse(SparkleUpdateDriver.hasValidConfiguration(
            bundleIdentifier: "com.floatpeek.FloatPeek.debug",
            feedURL: feedURL,
            publicKey: publicKey
        ), "Debug ビルドが配布版に置き換わらないよう、本番の更新を動かさない")
        XCTAssertFalse(SparkleUpdateDriver.hasValidConfiguration(
            bundleIdentifier: "com.floatpeek.FloatPeek",
            feedURL: feedURL,
            publicKey: "$(SPARKLE_PUBLIC_ED_KEY)"
        ))
    }

    func testClipboardLimitsAreSavedClamped() {
        let context = makeContext()
        context.viewModel.clipboardTextHistoryLimit = 30
        context.viewModel.clipboardImageHistoryLimit = 0

        XCTAssertTrue(context.viewModel.save())

        let reloaded = AppPreferences(userDefaults: context.preferences)
        XCTAssertEqual(reloaded.clipboardTextHistoryLimit, 30)
        XCTAssertEqual(reloaded.clipboardImageHistoryLimit, 1)
        XCTAssertEqual(context.viewModel.clipboardImageHistoryLimit, 1)
    }

    func testClipboardHistoryOptionsAreSavedClampedOnlyOnSave() {
        let context = makeContext()
        context.viewModel.clipboardHistoryOptions.pastesAfterChoosing = false
        context.viewModel.clipboardHistoryOptions.sortOrder = .copied
        context.viewModel.clipboardHistoryOptions.inlineItemCount = 500
        context.viewModel.clipboardHistoryOptions.clearsPeriodically = true
        context.viewModel.clipboardHistoryOptions.clearInterval = .sixHours

        XCTAssertTrue(context.appPreferences.clipboardHistoryOptions.pastesAfterChoosing, "保存するまで反映しない")
        XCTAssertTrue(context.viewModel.save())

        let reloaded = AppPreferences(userDefaults: context.preferences).clipboardHistoryOptions
        XCTAssertFalse(reloaded.pastesAfterChoosing)
        XCTAssertEqual(reloaded.sortOrder, .copied)
        XCTAssertEqual(reloaded.inlineItemCount, 100)
        XCTAssertTrue(reloaded.clearsPeriodically)
        XCTAssertEqual(reloaded.clearInterval, .sixHours)
        XCTAssertEqual(context.viewModel.clipboardHistoryOptions.inlineItemCount, 100, "下書きも範囲内に戻す")
    }

    private func makeContext(
        shortcutRegistrar: TestShortcutRegistrar? = nil,
        screenCapturePermission: TestScreenCapturePermission? = nil,
        openURL: @escaping @MainActor (URL) -> Void = { _ in },
        directoryExists: @escaping (String) -> Bool = { _ in true },
        folderChooser: TestFolderChooser? = nil,
        preferences: InMemoryPreferences? = nil,
        appPreferences: AppPreferences? = nil,
        updateSettings: TestUpdateSettings? = nil,
        initialTabs: [FolderTab] = [FolderTab(name: "First", folderPath: "/tmp/First")]
    ) -> TestContext {
        let shortcutRegistrar = shortcutRegistrar ?? TestShortcutRegistrar()
        let folderChooser = folderChooser ?? TestFolderChooser()
        let preferences = preferences ?? InMemoryPreferences()
        let appPreferences = appPreferences ?? AppPreferences(userDefaults: preferences)
        let updateSettings = updateSettings ?? TestUpdateSettings()
        preferences.set(AppLanguage.english.rawValue, forKey: AppSettings.languageKey)
        let localization = LocalizationManager(userDefaults: preferences)
        let tabManager = FolderTabManager(userDefaults: preferences)
        tabManager.replaceTabs(initialTabs, selectedTabID: initialTabs[0].id)
        let viewModel = SettingsViewModel(
            preferences: appPreferences,
            localization: localization,
            tabManager: tabManager,
            updateSettings: updateSettings,
            shortcutRegistrar: shortcutRegistrar,
            folderChooser: folderChooser,
            screenCapturePermission: screenCapturePermission ?? TestScreenCapturePermission(),
            openURL: openURL,
            directoryExists: directoryExists,
            homeDirectory: URL(fileURLWithPath: "/Users/test"),
            onToggleWindow: {}
        )
        return TestContext(
            viewModel: viewModel,
            localization: localization,
            tabManager: tabManager,
            initialTabs: initialTabs,
            shortcutRegistrar: shortcutRegistrar,
            preferences: preferences,
            appPreferences: appPreferences,
            updateSettings: updateSettings
        )
    }
}

@MainActor
private struct TestContext {
    let viewModel: SettingsViewModel
    let localization: LocalizationManager
    let tabManager: FolderTabManager
    let initialTabs: [FolderTab]
    let shortcutRegistrar: TestShortcutRegistrar
    let preferences: InMemoryPreferences
    let appPreferences: AppPreferences
    let updateSettings: TestUpdateSettings
}

@MainActor
private final class TestUpdateSettings: UpdateSettingsManaging {
    private(set) var automaticallyChecksForUpdates: Bool
    private(set) var updateCheckFrequency: UpdateCheckFrequency

    init(
        automaticallyChecksForUpdates: Bool = true,
        updateCheckFrequency: UpdateCheckFrequency = .weekly
    ) {
        self.automaticallyChecksForUpdates = automaticallyChecksForUpdates
        self.updateCheckFrequency = updateCheckFrequency
    }

    func setAutomaticallyChecksForUpdates(_ isEnabled: Bool) {
        automaticallyChecksForUpdates = isEnabled
    }

    func setUpdateCheckFrequency(_ frequency: UpdateCheckFrequency) {
        updateCheckFrequency = frequency
    }
}

private final class TestShortcutRegistrar: ShortcutRegistering {
    private let failingIDs: Set<HotKeyAction>
    private(set) var registrations: [HotKeyAction: KeyboardShortcut] = [:]
    private(set) var unregisteredIDs: [HotKeyAction] = []
    private(set) var suspendedStates: [Bool] = []

    var registeredShortcut: KeyboardShortcut? {
        registrations[.toggleWindow]
    }

    init(shouldRegister: Bool = true, failingIDs: Set<HotKeyAction> = []) {
        self.failingIDs = shouldRegister ? failingIDs : Set(HotKeyAction.allCases)
    }

    func registerShortcut(
        _ shortcut: KeyboardShortcut?,
        for id: HotKeyAction,
        action: @escaping @MainActor () -> Void
    ) -> Bool {
        guard let shortcut else {
            registrations[id] = nil
            unregisteredIDs.append(id)
            return true
        }
        // Carbon と同じく、別の用途に登録済みのショートカットは登録できない
        guard !failingIDs.contains(id),
              !registrations.contains(where: { $0.key != id && $0.value == shortcut }) else {
            return false
        }
        registrations[id] = shortcut
        return true
    }

    /// 記録を終えて戻すときに戻せない用途（記録中にほかのアプリが同じキーを取った場合）
    var failingRestoreIDs: [HotKeyAction] = []

    func setSuspended(_ isSuspended: Bool) -> [HotKeyAction] {
        suspendedStates.append(isSuspended)
        return isSuspended ? [] : failingRestoreIDs
    }
}

private final class TestScreenCapturePermission: ScreenCapturePermissionProviding {
    var hasPermissionValue: Bool
    private let requestResult: Bool
    private(set) var requestCount = 0

    init(hasPermission: Bool = true, requestResult: Bool = true) {
        hasPermissionValue = hasPermission
        self.requestResult = requestResult
    }

    func hasPermission() -> Bool {
        hasPermissionValue
    }

    func requestPermission() -> Bool {
        requestCount += 1
        return requestResult
    }
}

@MainActor
private final class TestFolderChooser: FolderChoosing {
    private let folderURL: URL?

    init(folderURL: URL? = nil) {
        self.folderURL = folderURL
    }

    func chooseFolder(initialURL: URL?) -> URL? {
        folderURL
    }
}

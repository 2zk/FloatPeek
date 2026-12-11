import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    private static let settingsSize = CGSize(width: 640, height: 520)
    /// ラベルと操作部品が離れすぎないよう、フォルダ以外のタブは内容の幅を抑える
    private static let paneContentMaxWidth: CGFloat = 460

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var localization: LocalizationManager

    @StateObject private var viewModel: SettingsViewModel
    @ObservedObject private var updateManager: UpdateManager
    @State private var draggedTabID: FolderTab.ID?
    @State private var selectedPane: SettingsPane = .general

    init(viewModel: SettingsViewModel, updateManager: UpdateManager) {
        _viewModel = StateObject(wrappedValue: viewModel)
        _updateManager = ObservedObject(wrappedValue: updateManager)
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsPaneBar(
                selectedPane: selectedPane,
                errorPane: viewModel.errorPane,
                onSelect: selectPane
            )
            .padding(.horizontal, 20)
            .padding(.vertical, 8)

            Divider()

            paneContent
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()

            actionButtons
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
        .frame(width: Self.settingsSize.width, height: Self.settingsSize.height)
    }

    // MARK: - Panes

    @ViewBuilder
    private var paneContent: some View {
        switch selectedPane {
        case .general:
            scrollablePane {
                languageSection

                Divider()

                windowSection
            }
        case .folders:
            tabsSection
                .padding(20)
        case .display:
            scrollablePane {
                displaySection
            }
        case .screenshot:
            scrollablePane {
                screenshotSection
            }
        case .updates:
            scrollablePane {
                UpdateSettingsSection(viewModel: viewModel, updateManager: updateManager)
            }
        }
    }

    /// 通常の文字サイズでは収まるが、文字を大きくしたときに崩れないようスクロールできるようにしておく
    private func scrollablePane<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 16) {
                content()
            }
            .frame(maxWidth: Self.paneContentMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(20)
        }
    }

    private func selectPane(_ pane: SettingsPane) {
        commitPendingEdits()
        selectedPane = pane
    }

    /// 数値欄は確定するまで下書きへ反映されないので、タブ切り替えや保存の前に編集を終わらせる
    private func commitPendingEdits() {
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    // MARK: - Sections

    private var tabsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Spacer()

                Button {
                    viewModel.addTab()
                } label: {
                    Label(localization.localized("Add Tab"), systemImage: "plus")
                }
            }

            if viewModel.tabs.isEmpty {
                Text(localization.localized("No tabs configured"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 8) {
                        ForEach($viewModel.tabs) { $tab in
                            TabSettingsRow(
                                tab: $tab,
                                isSelected: viewModel.selectedTabID == tab.id,
                                onSelect: { viewModel.selectTab(id: tab.id) },
                                onChooseFolder: { viewModel.chooseFolder(for: tab.id) },
                                onRemove: { viewModel.removeTab(id: tab.id) },
                                onBeginDrag: { draggedTabID = tab.id }
                            )
                                .onDrop(
                                    of: [UTType.text],
                                    delegate: FolderReorderDropDelegate(
                                        targetID: tab.id,
                                        draggedTabID: $draggedTabID,
                                        onMove: { sourceID, targetID in
                                            withAnimation {
                                                viewModel.moveTab(id: sourceID, to: targetID)
                                            }
                                        }
                                    )
                                )
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }

            Button {
                viewModel.reloadCurrentTab()
            } label: {
                Label(
                    localization.localized("Reload Current Tab"),
                    systemImage: "arrow.clockwise"
                )
            }
            .disabled(!viewModel.canReloadCurrentTab)
        }
    }

    private var displaySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(
                localization.localized("Scale images and PDFs with window width"),
                isOn: $viewModel.scaleImagesWithWindow
            )

            Text(localization.localized("Displayed File Extensions"))
                .font(.subheadline)
                .padding(.top, 6)

            FileExtensionGroup(
                title: localization.localized("Images and PDFs"),
                fileExtensions: AppSettings.thumbnailFileExtensions,
                displayedFileExtensions: viewModel.displayedFileExtensions,
                onChange: viewModel.setDisplayedFileExtensions
            )

            FileExtensionGroup(
                title: localization.localized("Other Files"),
                fileExtensions: AppSettings.iconFileExtensions,
                displayedFileExtensions: viewModel.displayedFileExtensions,
                onChange: viewModel.setDisplayedFileExtensions
            )

            Text(localization.localized("Quick Look Background"))
                .font(.subheadline)
                .padding(.top, 6)

            ColorPicker(
                localization.localized("Background Color"),
                selection: quickLookBackgroundColorBinding,
                supportsOpacity: false
            )
        }
    }

    private var windowSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(localization.localized("Window"))
                .font(.headline)

            Text(localization.localized("Show/Hide Shortcut"))
                .font(.subheadline)
            Text(localization.localized("Click the field, then press the shortcut to show or hide FloatPeek."))
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                ShortcutRecorderView(shortcut: $viewModel.shortcut)
                    .frame(width: 200, height: 36)

                Button(localization.localized("Restore Default")) {
                    viewModel.restoreDefaultShortcut()
                }
            }

            if let errorMessage = viewModel.errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Toggle(
                localization.localized("Automatically hide when inactive"),
                isOn: $viewModel.autoHideEnabled
            )
            .toggleStyle(.checkbox)
            .padding(.top, 6)

            HStack(spacing: 6) {
                Text(localization.localized("Hide after"))

                TextField(
                    localization.localized("Seconds"),
                    value: autoHideDelayBinding,
                    format: .number.grouping(.never)
                )
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 56)

                Stepper(
                    localization.localized("Seconds"),
                    value: $viewModel.autoHideDelaySeconds,
                    in: AppSettings.autoHideDelayRange
                )
                .labelsHidden()

                Text(localization.localized("seconds"))
            }
            .padding(.leading, 20)
            .disabled(!viewModel.autoHideEnabled)
        }
    }

    private var autoHideDelayBinding: Binding<Int> {
        Binding(
            get: { viewModel.autoHideDelaySeconds },
            set: { viewModel.autoHideDelaySeconds = AppSettings.clampedAutoHideDelaySeconds($0) }
        )
    }

    private var languageSection: some View {
        HStack {
            Text(localization.localized("Language"))
                .font(.headline)

            Spacer()

            Picker(
                localization.localized("Language"),
                selection: $viewModel.language
            ) {
                ForEach(AppLanguage.allCases) { language in
                    Text(language.displayName).tag(language)
                }
            }
            .labelsHidden()
            .frame(width: 180)
        }
    }

    private var screenshotSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(localization.localized("Shortcut"))
                .font(.subheadline)
            Text(localization.localized("Press the shortcut, then drag to capture an area. Esc cancels."))
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                ShortcutRecorderView(optionalShortcut: $viewModel.screenshotShortcut)
                    .frame(width: 200, height: 36)

                Button(localization.localized("Clear")) {
                    viewModel.clearScreenshotShortcut()
                }
                .disabled(viewModel.screenshotShortcut == nil)
            }

            if let screenshotErrorMessage = viewModel.screenshotErrorMessage {
                Text(screenshotErrorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Text(localization.localized("Screenshot Save Folder"))
                .font(.subheadline)
                .padding(.top, 6)

            screenshotFolderLabel

            HStack(spacing: 8) {
                Button(localization.localized("Choose Folder…")) {
                    viewModel.chooseScreenshotFolder()
                }

                Button(localization.localized("Use Default")) {
                    viewModel.clearScreenshotFolder()
                }
                .disabled(viewModel.screenshotFolderPath.isEmpty)
            }

            HStack(spacing: 8) {
                Text(localization.localized("File Format"))
                    .font(.subheadline)

                Picker(localization.localized("File Format"), selection: $viewModel.screenshotFileFormat) {
                    ForEach(ScreenshotFileFormat.allCases) { format in
                        Text(format.displayName).tag(format)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 140)
            }
            .padding(.top, 6)

            Text(localization.localized("File Name"))
                .font(.subheadline)
                .padding(.top, 6)

            HStack(spacing: 8) {
                TextField("", text: $viewModel.screenshotFileNameTemplate)
                    .textFieldStyle(.roundedBorder)

                Button(localization.localized("Use Default")) {
                    viewModel.resetScreenshotFileNameTemplate()
                }
                .disabled(viewModel.isDefaultScreenshotFileNameTemplate)
            }

            Text(localization.localized("Use {date}, {time} and {seq} (number)."))
                .font(.caption)
                .foregroundStyle(.secondary)

            let preview = viewModel.screenshotFileNamePreview()
            Text(localization.localizedFormat("Example: %@", preview))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(preview)

            Toggle(
                localization.localized("Copy to clipboard when saving"),
                isOn: $viewModel.copyScreenshotToClipboard
            )
            .toggleStyle(.checkbox)
            .padding(.top, 6)
        }
    }

    @ViewBuilder
    private var screenshotFolderLabel: some View {
        if viewModel.screenshotFolderPath.isEmpty {
            Text(localization.localized("First folder tab (or Desktop)"))
                .foregroundStyle(.secondary)
        } else {
            Text(viewModel.screenshotFolderPath)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(viewModel.screenshotFolderPath)
        }
    }

    private var actionButtons: some View {
        HStack {
            Spacer()

            Button(localization.localized("Cancel")) {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

            Button(localization.localized("Save")) {
                commitPendingEdits()
                if viewModel.save() {
                    dismiss()
                } else if let errorPane = viewModel.errorPane {
                    selectedPane = errorPane
                }
            }
            .keyboardShortcut(.defaultAction)
        }
    }

    private var quickLookBackgroundColorBinding: Binding<Color> {
        Binding(
            get: {
                Color(
                    .sRGB,
                    red: viewModel.quickLookBackgroundColor.red,
                    green: viewModel.quickLookBackgroundColor.green,
                    blue: viewModel.quickLookBackgroundColor.blue,
                    opacity: 1
                )
            },
            set: { color in
                guard let color = NSColor(color).usingColorSpace(.sRGB) else {
                    return
                }

                viewModel.quickLookBackgroundColor.red = color.redComponent
                viewModel.quickLookBackgroundColor.green = color.greenComponent
                viewModel.quickLookBackgroundColor.blue = color.blueComponent
            }
        )
    }
}

/// 設定画面上部のタブ。シート内の TabView ではアイコンやエラー印を出せないため独自に並べる
private struct SettingsPaneBar: View {
    @EnvironmentObject private var localization: LocalizationManager

    let selectedPane: SettingsPane
    let errorPane: SettingsPane?
    let onSelect: (SettingsPane) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(SettingsPane.allCases) { pane in
                paneButton(pane)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }

    private func paneButton(_ pane: SettingsPane) -> some View {
        let isSelected = pane == selectedPane
        let hasError = pane == errorPane
        let title = localization.localized(pane.titleKey)

        return Button {
            onSelect(pane)
        } label: {
            VStack(spacing: 3) {
                Image(systemName: pane.systemImage)
                    .font(.system(size: 18))
                    .frame(height: 22)
                    .overlay(alignment: .topTrailing) {
                        if hasError {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.system(size: 11))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .red)
                                .offset(x: 8, y: -4)
                        }
                    }

                Text(title)
                    .font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            .frame(width: 100, height: 48)
            .background {
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSelected ? Color.primary.opacity(0.1) : Color.clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(hasError ? "\(title), \(localization.localized("Has error"))" : title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct FolderReorderDropDelegate: DropDelegate {
    let targetID: FolderTab.ID
    @Binding var draggedTabID: FolderTab.ID?
    let onMove: (FolderTab.ID, FolderTab.ID) -> Void

    func dropEntered(info: DropInfo) {
        guard let draggedTabID,
              draggedTabID != targetID else {
            return
        }

        onMove(draggedTabID, targetID)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggedTabID = nil
        return true
    }
}

private struct TabSettingsRow: View {
    @EnvironmentObject private var localization: LocalizationManager

    @Binding var tab: FolderTab
    let isSelected: Bool
    let onSelect: () -> Void
    let onChooseFolder: () -> Void
    let onRemove: () -> Void
    let onBeginDrag: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 28)
                    .contentShape(Rectangle())
                    .help(localization.localized("Drag to reorder"))
                    .onDrag {
                        onBeginDrag()
                        return NSItemProvider(object: tab.id.uuidString as NSString)
                    }

                Button(action: onSelect) {
                    Image(systemName: isSelected ? "circle.inset.filled" : "circle")
                }
                .buttonStyle(.plain)
                .help(localization.localized("Show this tab"))

                TextField(localization.localized("Tab Name"), text: $tab.name)

                Button(localization.localized("Choose Folder…"), action: onChooseFolder)

                Button(action: onRemove) {
                    Image(systemName: "xmark")
                }
                .help(localization.localized("Remove Tab"))
            }

            Text(
                tab.folderPath.isEmpty
                    ? localization.localized("No folder selected")
                    : tab.folderPath
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.leading, 54)
        }
        .padding(10)
        .background {
            RoundedRectangle(cornerRadius: 8)
                .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.08))
        }
    }
}

private struct FileExtensionGroup: View {
    private static let columns = Array(
        repeating: GridItem(.flexible(minimum: 60), spacing: 8, alignment: .leading),
        count: 4
    )

    @EnvironmentObject private var localization: LocalizationManager

    let title: String
    let fileExtensions: [String]
    let displayedFileExtensions: Set<String>
    let onChange: (_ fileExtensions: [String], _ isDisplayed: Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Button(localization.localized("Select All")) {
                    onChange(fileExtensions, true)
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .disabled(Set(fileExtensions).isSubset(of: displayedFileExtensions))

                Button(localization.localized("Deselect All")) {
                    onChange(fileExtensions, false)
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .disabled(Set(fileExtensions).isDisjoint(with: displayedFileExtensions))
            }

            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 4) {
                ForEach(fileExtensions, id: \.self) { fileExtension in
                    Toggle(".\(fileExtension)", isOn: binding(for: fileExtension))
                        .toggleStyle(.checkbox)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func binding(for fileExtension: String) -> Binding<Bool> {
        Binding(
            get: { displayedFileExtensions.contains(fileExtension) },
            set: { isDisplayed in onChange([fileExtension], isDisplayed) }
        )
    }
}

private struct UpdateSettingsSection: View {
    @EnvironmentObject private var localization: LocalizationManager

    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject var updateManager: UpdateManager

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle(
                    localization.localized("Automatically check for updates"),
                    isOn: $viewModel.automaticallyChecksForUpdates
                )
                .toggleStyle(.checkbox)

                Spacer()

                Picker(
                    localization.localized("Update Check Frequency"),
                    selection: $viewModel.updateCheckFrequency
                ) {
                    ForEach(UpdateCheckFrequency.allCases) { frequency in
                        Text(localization.localized(frequency.localizationKey)).tag(frequency)
                    }
                }
                .labelsHidden()
                .frame(width: 110)
                .disabled(!viewModel.automaticallyChecksForUpdates)
            }

            Button(localization.localized("Check Now")) {
                updateManager.checkForUpdates()
            }
            .disabled(!updateManager.canCheckForUpdates)

            if let lastUpdateCheckDate = updateManager.lastUpdateCheckDate {
                HStack(spacing: 4) {
                    Text(localization.localized("Last checked"))
                    Text(lastUpdateCheckDate, format: .dateTime.year().month().day().hour().minute())
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            } else {
                Text(localization.localized("Not checked yet"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(localization.localizedFormat("Version %@", appVersion))
                .font(.caption)
                .foregroundStyle(.secondary)

            Link(AppLinks.repositoryName, destination: AppLinks.repositoryURL)
                .font(.caption)
        }
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
}

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    /// 表示タブでフォルダを2つ登録してもスクロールせずに収まる高さ
    private static let settingsSize = CGSize(width: 640, height: 670)
    /// ラベルと操作部品が離れすぎないよう、タブの内容の幅を抑える
    private static let paneContentMaxWidth: CGFloat = 460
    /// 表示タブはフォルダの行（名前・フォルダ選択・削除）を並べるため、少し広くする
    private static let displayPaneContentMaxWidth: CGFloat = 560

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var localization: LocalizationManager

    @StateObject private var viewModel: SettingsViewModel
    @ObservedObject private var updateManager: UpdateManager
    @State private var draggedTabID: FolderTab.ID?
    @State private var selectedPane: SettingsPane = .general

    /// シートの再描画のたびに ViewModel を作り直さないよう、最初の1回だけ評価する
    init(
        viewModel: @autoclosure @escaping () -> SettingsViewModel,
        updateManager: UpdateManager,
        initialPane: SettingsPane = .general
    ) {
        _viewModel = StateObject(wrappedValue: viewModel())
        _updateManager = ObservedObject(wrappedValue: updateManager)
        _selectedPane = State(initialValue: initialPane)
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
        .background(
            SettingsPaneKeyBridge(isEnabled: !viewModel.isRecordingShortcut) { direction in
                switch direction {
                case .next:
                    selectPane(selectedPane.next)
                case .previous:
                    selectPane(selectedPane.previous)
                }
            }
        )
        .onDisappear {
            // 記録中に閉じても、止めたショートカットを必ず戻す
            viewModel.setRecordingShortcut(false)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // システム設定で許可してから戻ってきたときに表示を更新する
            viewModel.refreshScreenCapturePermission()
        }
    }

    // MARK: - Panes

    @ViewBuilder
    private var paneContent: some View {
        switch selectedPane {
        case .general:
            scrollablePane {
                languageSection
                toggleShortcutSection
                screenshotShortcutSection
                windowSection
                imageDoubleClickSection
            }
        case .display:
            scrollablePane(maxWidth: Self.displayPaneContentMaxWidth) {
                displaySection
                foldersSection
            }
        case .screenshot:
            scrollablePane {
                caption(localization.localized("Set the capture shortcut in the General tab."))
                screenRecordingSection
                screenshotFolderSection
                screenshotFileSection
                afterCaptureSection
            }
        case .updates:
            scrollablePane {
                UpdateSettingsSection(viewModel: viewModel, updateManager: updateManager)
            }
        }
    }

    /// 通常の文字サイズでは収まるが、文字を大きくしたときに崩れないようスクロールできるようにしておく
    private func scrollablePane<Content: View>(
        maxWidth: CGFloat = paneContentMaxWidth,
        @ViewBuilder content: () -> Content
    ) -> some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 14) {
                content()
            }
            .frame(maxWidth: maxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(20)
        }
    }

    /// 見出しと中身のまとまり。全タブで見出しの大きさをそろえる
    private func settingsGroup<Content: View>(
        _ titleKey: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(localization.localized(titleKey))
                .font(.headline)
            content()
        }
    }

    private func caption(_ text: String, color: Color = .secondary) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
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

    /// 一覧に表示するフォルダ。表示タブ全体と一緒にスクロールさせ、入れ子のスクロールにしない
    private var foldersSection: some View {
        settingsGroup("Tabs") {
            HStack {
                caption(localization.localized("The selected folder is shown in the list."))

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
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            } else {
                VStack(spacing: 8) {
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
        }
    }

    private var displaySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsGroup("Display") {
                Toggle(
                    localization.localized("Scale images and PDFs with window width"),
                    isOn: $viewModel.scaleImagesWithWindow
                )
            }

            settingsGroup("Displayed File Extensions") {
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
            }

            settingsGroup("Quick Look Background") {
                ColorPicker(
                    localization.localized("Background Color"),
                    selection: quickLookBackgroundColorBinding,
                    supportsOpacity: false
                )
            }
        }
    }

    private var languageSection: some View {
        settingsGroup("Language") {
            HStack(spacing: 8) {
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

                Spacer(minLength: 0)
            }
        }
    }

    private var toggleShortcutSection: some View {
        settingsGroup("Show/Hide Shortcut") {
            caption(localization.localized("Click the field, then press the shortcut to show or hide FloatPeek."))

            HStack(spacing: 8) {
                ShortcutRecorderView(
                    shortcut: $viewModel.shortcut,
                    label: localization.localized("Show/Hide Shortcut"),
                    onRecordingChange: viewModel.setRecordingShortcut
                )
                .frame(width: 200, height: 36)

                Button(localization.localized("Reset to Default")) {
                    viewModel.restoreDefaultShortcut()
                }
            }

            if let errorMessage = viewModel.errorMessage {
                caption(errorMessage, color: .red)
            }
        }
    }

    private var windowSection: some View {
        settingsGroup("Window") {
            Toggle(
                localization.localized("Automatically hide when inactive"),
                isOn: $viewModel.autoHideEnabled
            )
            .toggleStyle(.checkbox)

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

    private var imageDoubleClickSection: some View {
        settingsGroup("Double-Click on Images") {
            Picker(
                localization.localized("Double-Click on Images"),
                selection: $viewModel.imageDoubleClickAction
            ) {
                ForEach(ImageDoubleClickAction.allCases) { action in
                    Text(localization.localized(action.titleKey)).tag(action)
                }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()

            caption(localization.localized("Other files open in their default app."))
        }
    }

    private var autoHideDelayBinding: Binding<Int> {
        Binding(
            get: { viewModel.autoHideDelaySeconds },
            set: { viewModel.autoHideDelaySeconds = AppSettings.clampedAutoHideDelaySeconds($0) }
        )
    }

    private var screenRecordingSection: some View {
        settingsGroup("Screen Recording") {
            if viewModel.hasScreenCapturePermission {
                Label(localization.localized("Allowed"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                HStack(spacing: 8) {
                    Label(
                        localization.localized("Not allowed. FloatPeek cannot capture the screen."),
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(.orange)

                    Spacer(minLength: 0)

                    Button(localization.localized("Allow…")) {
                        viewModel.requestScreenCapturePermission()
                    }
                }
                caption(localization.localized("You may need to restart FloatPeek after allowing."))
            }
        }
    }

    private var screenshotShortcutSection: some View {
        settingsGroup("Screenshot Shortcut") {
            caption(
                viewModel.screenshotShortcut == nil
                    ? localization.localized("No shortcut is set. Set one to capture with FloatPeek.")
                    : localization.localized("Press the shortcut, then drag to capture an area. Esc cancels.")
            )

            HStack(spacing: 8) {
                ShortcutRecorderView(
                    optionalShortcut: $viewModel.screenshotShortcut,
                    label: localization.localized("Screenshot Shortcut"),
                    onRecordingChange: viewModel.setRecordingShortcut
                )
                .frame(width: 200, height: 36)

                Button(localization.localized("Clear")) {
                    viewModel.clearScreenshotShortcut()
                }
                .disabled(viewModel.screenshotShortcut == nil)
            }

            if let screenshotErrorMessage = viewModel.screenshotErrorMessage {
                caption(screenshotErrorMessage, color: .red)
            }
        }
    }

    private var screenshotFolderSection: some View {
        settingsGroup("Screenshot Save Folder") {
            screenshotFolderLabel

            HStack(spacing: 8) {
                Button(localization.localized("Choose Folder…")) {
                    viewModel.chooseScreenshotFolder()
                }

                Button(localization.localized("Reset to Default")) {
                    viewModel.clearScreenshotFolder()
                }
                .disabled(viewModel.screenshotFolderPath.isEmpty)
            }

            if let warning = viewModel.screenshotFolderWarning {
                caption(warning, color: .orange)
            }
        }
    }

    @ViewBuilder
    private var screenshotFolderLabel: some View {
        if viewModel.screenshotFolderPath.isEmpty {
            // 実際に保存するフォルダはポインタを乗せると分かる
            Text(localization.localized("Current folder (or Desktop)"))
                .foregroundStyle(.secondary)
                .help(viewModel.defaultScreenshotFolderPath)
        } else {
            Text(viewModel.screenshotFolderPath)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(viewModel.screenshotFolderPath)
        }
    }

    private var screenshotFileSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(localization.localized("File Format"))
                    .font(.headline)

                Picker(localization.localized("File Format"), selection: $viewModel.screenshotFileFormat) {
                    ForEach(ScreenshotFileFormat.allCases) { format in
                        Text(format.displayName).tag(format)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 140)
            }

            settingsGroup("File Name Format") {
                HStack(spacing: 8) {
                    TextField(
                        localization.localized("File Name Format"),
                        text: $viewModel.screenshotFileNameTemplate
                    )
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)

                    Button(localization.localized("Reset to Default")) {
                        viewModel.resetScreenshotFileNameTemplate()
                    }
                    .disabled(viewModel.isDefaultScreenshotFileNameTemplate)
                }

                let preview = viewModel.screenshotFileNamePreview()
                caption(
                    localization.localized("Use {date}, {time} and {seq} (number).")
                        + "  "
                        + localization.localizedFormat("Example: %@", preview)
                )
                .lineLimit(2)
                .truncationMode(.middle)
                .help(preview)
            }
        }
    }

    private var afterCaptureSection: some View {
        settingsGroup("After Capture") {
            Toggle(
                localization.localized("Copy to clipboard when saving"),
                isOn: $viewModel.copyScreenshotToClipboard
            )
            .toggleStyle(.checkbox)

            Toggle(
                localization.localized("Open in editor after capture"),
                isOn: $viewModel.openEditorAfterScreenshot
            )
            .toggleStyle(.checkbox)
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
            ForEach(Array(SettingsPane.allCases.enumerated()), id: \.element) { index, pane in
                paneButton(pane)
                    // ⌘1 から順に、タブの数だけ ⌘ + 数字で切り替える
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(localization.localized("Settings sections"))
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
                .accessibilityLabel(localization.localized("Show this tab"))
                .accessibilityAddTraits(isSelected ? .isSelected : [])

                TextField(localization.localized("Tab Name"), text: $tab.name)

                Button(localization.localized("Choose Folder…"), action: onChooseFolder)

                Button(action: onRemove) {
                    Image(systemName: "xmark")
                }
                .help(localization.localized("Remove Tab"))
                .accessibilityLabel(localization.localizedFormat("Remove %@", tab.displayName))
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
            Text(localization.localized("Updates"))
                .font(.headline)

            if PoCBranding.isEnabled {
                // PoC 版は main 版の更新で置き換わらないよう、更新の確認を止めている
                Text(localization.localized("Update checks are disabled in this PoC build."))
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 8) {
                Toggle(
                    localization.localized("Automatically check for updates"),
                    isOn: $viewModel.automaticallyChecksForUpdates
                )
                .toggleStyle(.checkbox)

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

                Spacer(minLength: 0)
            }
            .disabled(PoCBranding.isEnabled)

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

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    /// ラベルと操作部品が離れすぎないよう、タブの内容の幅を抑える
    private static let paneContentMaxWidth: CGFloat = 460
    /// 表示タブはフォルダの行（名前・フォルダ選択・削除）を並べるため、少し広くする
    private static let displayPaneContentMaxWidth: CGFloat = 560

    @EnvironmentObject private var localization: LocalizationManager

    @StateObject private var viewModel: SettingsViewModel
    @ObservedObject private var updateManager: UpdateManager
    @State private var draggedTabID: FolderTab.ID?
    @State private var selectedPane: SettingsPane = .general
    /// 表示中のタブの内容の高さ。タブを切り替えるたびに測り直す
    @State private var paneContentHeight: CGFloat?
    /// タブバーとボタン行の高さ。ウィンドウに必要な高さを求めるのに使う
    @State private var paneBarHeight: CGFloat = 0
    @State private var actionBarHeight: CGFloat = 0
    @State private var isConfirmingClipboardHistoryClear = false

    /// 選んだタブ。ウィンドウのタイトルに使う
    private let onPaneChange: (SettingsPane) -> Void
    /// スクロールせずに全体が収まる高さ。ウィンドウの高さを合わせるのに使う
    private let onPreferredHeightChange: (CGFloat) -> Void
    /// 入力中の欄を確定させる。設定画面のウィンドウだけを対象にする
    private let onCommitPendingEdits: () -> Void
    private let onClose: () -> Void

    /// 再描画のたびに ViewModel を作り直さないよう、最初の1回だけ評価する
    init(
        viewModel: @autoclosure @escaping () -> SettingsViewModel,
        updateManager: UpdateManager,
        initialPane: SettingsPane = .general,
        onPaneChange: @escaping (SettingsPane) -> Void = { _ in },
        onPreferredHeightChange: @escaping (CGFloat) -> Void = { _ in },
        onCommitPendingEdits: @escaping () -> Void = { NSApp.keyWindow?.makeFirstResponder(nil) },
        onClose: @escaping () -> Void
    ) {
        _viewModel = StateObject(wrappedValue: viewModel())
        _updateManager = ObservedObject(wrappedValue: updateManager)
        _selectedPane = State(initialValue: initialPane)
        self.onPaneChange = onPaneChange
        self.onPreferredHeightChange = onPreferredHeightChange
        self.onCommitPendingEdits = onCommitPendingEdits
        self.onClose = onClose
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                SettingsPaneBar(
                    selectedPane: selectedPane,
                    errorPane: viewModel.errorPane,
                    onSelect: selectPane
                )
                .padding(.horizontal, 20)
                .padding(.vertical, 8)

                Divider()
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                paneBarHeight = height
            }

            // ウィンドウが内容より低いとき（画面に収まらないとき）だけスクロールする
            paneContent
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            VStack(spacing: 0) {
                Divider()

                actionButtons
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                actionBarHeight = height
            }
        }
        .frame(width: SettingsWindowController.contentWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .onChange(of: selectedPane, initial: true) { _, pane in
            onPaneChange(pane)
        }
        .onChange(of: preferredHeight, initial: true) { _, height in
            if let height {
                onPreferredHeightChange(height)
            }
        }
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
            viewModel.refreshAccessibilityPermission()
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
        case .clipboard:
            scrollablePane {
                clipboardHistorySection
                clipboardShortcutSection
                snippetSection
                accessibilitySection
                clipboardBehaviorSection
                clipboardLimitSection
                clipboardAutoClearSection
            }
        case .clipboardList:
            scrollablePane {
                if !viewModel.clipboardHistoryEnabled {
                    caption(localization.localized("Turn on the clipboard history in the Clipboard tab."))
                }
                Group {
                    clipboardListLayoutSection
                    clipboardListItemsSection
                    clipboardListClearSection
                    clipboardListToolTipSection
                    clipboardListPreviewSection
                }
                .disabled(!viewModel.clipboardHistoryEnabled)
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
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                paneContentHeight = height
            }
        }
    }

    /// タブバー・表示中のタブの内容・ボタン行がすべて収まる高さ。測り終えるまでは nil
    private var preferredHeight: CGFloat? {
        guard let paneContentHeight, paneBarHeight > 0, actionBarHeight > 0 else {
            return nil
        }

        return (paneBarHeight + paneContentHeight + actionBarHeight).rounded(.up)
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
        onCommitPendingEdits()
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

    private var clipboardHistorySection: some View {
        settingsGroup("Clipboard History") {
            Toggle(
                localization.localized("Keep a history of copied text and images"),
                isOn: $viewModel.clipboardHistoryEnabled
            )
            .toggleStyle(.checkbox)

            caption(localization.localized(
                "Items that password managers mark as confidential and copied files are not recorded."
            ))

            HStack(spacing: 8) {
                Button(localization.localized("Clear History…")) {
                    isConfirmingClipboardHistoryClear = true
                }
                Spacer(minLength: 0)
            }
            .confirmationDialog(
                localization.localized("Clear all clipboard history?"),
                isPresented: $isConfirmingClipboardHistoryClear
            ) {
                Button(localization.localized("Clear History"), role: .destructive) {
                    viewModel.clearClipboardHistory()
                }
                Button(localization.localized("Cancel"), role: .cancel) {}
            } message: {
                Text(localization.localized("This cannot be undone."))
            }
        }
    }

    private var clipboardShortcutSection: some View {
        settingsGroup("Clipboard History Shortcut") {
            caption(localization.localized(
                "Press the shortcut while typing to show the history at the text cursor."
            ))

            HStack(spacing: 8) {
                ShortcutRecorderView(
                    shortcut: $viewModel.clipboardHistoryShortcut,
                    label: localization.localized("Clipboard History Shortcut"),
                    onRecordingChange: viewModel.setRecordingShortcut
                )
                .frame(width: 200, height: 36)

                Button(localization.localized("Reset to Default")) {
                    viewModel.restoreDefaultClipboardHistoryShortcut()
                }
            }
            .disabled(!viewModel.clipboardHistoryEnabled)

            if let clipboardErrorMessage = viewModel.clipboardErrorMessage {
                caption(clipboardErrorMessage, color: .red)
            }
        }
    }

    /// スニペットのショートカットと編集ウィンドウ。スニペットの中身は設定の下書きにせず、編集ウィンドウですぐ保存する
    private var snippetSection: some View {
        settingsGroup("Snippets") {
            caption(localization.localized(
                "Snippets appear in the Snippets tab of the popup. Set a shortcut to open the popup on that tab."
            ))

            HStack(spacing: 8) {
                ShortcutRecorderView(
                    optionalShortcut: $viewModel.snippetShortcut,
                    label: localization.localized("Snippets Shortcut"),
                    onRecordingChange: viewModel.setRecordingShortcut
                )
                .frame(width: 200, height: 36)
                .disabled(!viewModel.clipboardHistoryEnabled)

                Button(localization.localized("Clear")) {
                    viewModel.clearSnippetShortcut()
                }
                .disabled(viewModel.snippetShortcut == nil || !viewModel.clipboardHistoryEnabled)

                Spacer(minLength: 0)

                Button(localization.localized("Edit Snippets…")) {
                    viewModel.editSnippets()
                }
            }
        }
    }

    private var accessibilitySection: some View {
        settingsGroup("Accessibility") {
            if viewModel.hasAccessibilityPermission {
                Label(localization.localized("Allowed"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                HStack(spacing: 8) {
                    Label(
                        localization.localized("Not allowed. Items are copied but not pasted automatically."),
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(.orange)

                    Spacer(minLength: 0)

                    Button(localization.localized("Allow…")) {
                        viewModel.requestAccessibilityPermission()
                    }
                }
            }
            caption(localization.localized(
                "Needed to paste into the front app and to find the text cursor."
            ))
        }
    }

    private var clipboardLimitSection: some View {
        settingsGroup("History Size") {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                GridRow {
                    Text(localization.localized("Text"))
                    Stepper(
                        value: $viewModel.clipboardTextHistoryLimit,
                        in: ClipboardHistoryStore.textLimitRange,
                        step: 10
                    ) {
                        Text("\(viewModel.clipboardTextHistoryLimit)")
                            .monospacedDigit()
                            .frame(minWidth: 36, alignment: .trailing)
                    }
                    Text(localization.localized("items"))
                }
                GridRow {
                    Text(localization.localized("Images"))
                    Stepper(
                        value: $viewModel.clipboardImageHistoryLimit,
                        in: ClipboardHistoryStore.imageLimitRange,
                        step: 10
                    ) {
                        Text("\(viewModel.clipboardImageHistoryLimit)")
                            .monospacedDigit()
                            .frame(minWidth: 36, alignment: .trailing)
                    }
                    Text(localization.localized("items"))
                }
            }
            .disabled(!viewModel.clipboardHistoryEnabled)

            caption(localization.localized("When the history is full, the oldest items are removed."))
        }
    }

    private var clipboardBehaviorSection: some View {
        settingsGroup("Behavior") {
            Toggle(
                localization.localized("Paste automatically after choosing an item"),
                isOn: $viewModel.clipboardHistoryOptions.pastesAfterChoosing
            )
            .toggleStyle(.checkbox)
            caption(localization.localized("When off, the chosen item is only copied to the clipboard."))

            Toggle(
                localization.localized("Also record image files copied in Finder"),
                isOn: $viewModel.clipboardHistoryOptions.recordsFinderImageFiles
            )
            .toggleStyle(.checkbox)
            caption(localization.localized(
                "The image inside the file is saved to the image history. Other files are not recorded."
            ))

            Picker(
                localization.localized("History order"),
                selection: $viewModel.clipboardHistoryOptions.sortOrder
            ) {
                ForEach(ClipboardHistorySortOrder.allCases) { order in
                    Text(localization.localized(order.titleKey)).tag(order)
                }
            }
            .fixedSize()
            caption(localization.localized(
                "Last Used moves items you paste from the history to the top. Date Copied keeps the order in which they were copied."
            ))

            Toggle(
                localization.localized("Record content that is already in the history"),
                isOn: $viewModel.clipboardHistoryOptions.recordsDuplicates
            )
            .toggleStyle(.checkbox)
            Toggle(
                localization.localized("Remove the older copy and replace it"),
                isOn: $viewModel.clipboardHistoryOptions.replacesDuplicates
            )
            .toggleStyle(.checkbox)
            .padding(.leading, 20)
            .disabled(!viewModel.clipboardHistoryOptions.recordsDuplicates)
        }
        .disabled(!viewModel.clipboardHistoryEnabled)
    }

    private var clipboardAutoClearSection: some View {
        settingsGroup("Automatic Clearing") {
            Toggle(
                localization.localized("Clear history when FloatPeek quits"),
                isOn: $viewModel.clipboardHistoryOptions.clearsOnQuit
            )
            .toggleStyle(.checkbox)

            HStack(spacing: 8) {
                Toggle(
                    localization.localized("Clear history periodically"),
                    isOn: $viewModel.clipboardHistoryOptions.clearsPeriodically
                )
                .toggleStyle(.checkbox)

                Picker(
                    localization.localized("Interval"),
                    selection: $viewModel.clipboardHistoryOptions.clearInterval
                ) {
                    ForEach(ClipboardHistoryClearInterval.allCases) { interval in
                        Text(localization.localized(interval.titleKey)).tag(interval)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(!viewModel.clipboardHistoryOptions.clearsPeriodically)
            }
            caption(localization.localized(
                "While FloatPeek is running, the whole history is cleared at the chosen interval."
            ))
        }
        // 記録をオフにしても残っている履歴には効くので、オフの間も変えられるようにする
    }

    private var clipboardListLayoutSection: some View {
        settingsGroup("Layout") {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                GridRow {
                    Text(localization.localized("Items at the top level"))
                    integerField(
                        $viewModel.clipboardHistoryOptions.inlineItemCount,
                        in: ClipboardHistoryOptions.inlineItemCountRange,
                        label: "Items at the top level",
                        unit: "items"
                    )
                }
                GridRow {
                    Text(localization.localized("Items per folder"))
                    integerField(
                        $viewModel.clipboardHistoryOptions.folderItemCount,
                        in: ClipboardHistoryOptions.folderItemCountRange,
                        label: "Items per folder",
                        unit: "items"
                    )
                }
                GridRow {
                    Text(localization.localized("Maximum title length"))
                    integerField(
                        $viewModel.clipboardHistoryOptions.maximumTitleLength,
                        in: ClipboardHistoryOptions.titleLengthRange,
                        label: "Maximum title length",
                        unit: "characters"
                    )
                }
            }
            caption(localization.localized(
                "Items beyond the top level are grouped into folders. Set it to 0 to put every item in a folder."
            ))
        }
    }

    private var clipboardListItemsSection: some View {
        settingsGroup("Items") {
            Toggle(
                localization.localized("Show icons"),
                isOn: $viewModel.clipboardHistoryOptions.showsIcons
            )
            .toggleStyle(.checkbox)
            Toggle(
                localization.localized("Show numbers before items"),
                isOn: $viewModel.clipboardHistoryOptions.showsNumbers
            )
            .toggleStyle(.checkbox)
            Toggle(
                localization.localized("Start numbering at 0"),
                isOn: $viewModel.clipboardHistoryOptions.numbersStartAtZero
            )
            .toggleStyle(.checkbox)
            .padding(.leading, 20)
            .disabled(!viewModel.clipboardHistoryOptions.showsNumbers)
            Toggle(
                localization.localized("Choose items with number keys"),
                isOn: $viewModel.clipboardHistoryOptions.usesNumberKeys
            )
            .toggleStyle(.checkbox)
            Toggle(
                localization.localized("Select the first item when the history opens"),
                isOn: $viewModel.clipboardHistoryOptions.selectsFirstItemOnOpen
            )
            .toggleStyle(.checkbox)
            caption(localization.localized("When off, press ↑ to move to the last item."))
        }
    }

    private var clipboardListClearSection: some View {
        settingsGroup("Clear History") {
            Toggle(
                localization.localized("Show “Clear History” at the end of the list"),
                isOn: $viewModel.clipboardHistoryOptions.showsClearHistoryItem
            )
            .toggleStyle(.checkbox)
            Toggle(
                localization.localized("Ask before clearing the history"),
                isOn: $viewModel.clipboardHistoryOptions.confirmsBeforeClearing
            )
            .toggleStyle(.checkbox)
            .padding(.leading, 20)
            .disabled(!viewModel.clipboardHistoryOptions.showsClearHistoryItem)
        }
    }

    private var clipboardListToolTipSection: some View {
        settingsGroup("Tooltips") {
            Toggle(
                localization.localized("Show the full text in a tooltip"),
                isOn: $viewModel.clipboardHistoryOptions.showsToolTips
            )
            .toggleStyle(.checkbox)
            HStack(spacing: 8) {
                Text(localization.localized("Maximum length"))
                integerField(
                    $viewModel.clipboardHistoryOptions.maximumToolTipLength,
                    in: ClipboardHistoryOptions.toolTipLengthRange,
                    step: 50,
                    label: "Maximum length",
                    unit: "characters"
                )
            }
            .padding(.leading, 20)
            .disabled(!viewModel.clipboardHistoryOptions.showsToolTips)
        }
    }

    private var clipboardListPreviewSection: some View {
        settingsGroup("Previews") {
            Toggle(
                localization.localized("Show image previews"),
                isOn: $viewModel.clipboardHistoryOptions.showsImagePreviews
            )
            .toggleStyle(.checkbox)
            HStack(spacing: 16) {
                HStack(spacing: 8) {
                    Text(localization.localized("Width"))
                    integerField(
                        $viewModel.clipboardHistoryOptions.imagePreviewWidth,
                        in: ClipboardHistoryOptions.imagePreviewWidthRange,
                        step: 4,
                        label: "Width",
                        unit: "px"
                    )
                }
                HStack(spacing: 8) {
                    Text(localization.localized("Height"))
                    integerField(
                        $viewModel.clipboardHistoryOptions.imagePreviewHeight,
                        in: ClipboardHistoryOptions.imagePreviewHeightRange,
                        step: 4,
                        label: "Height",
                        unit: "px"
                    )
                }
            }
            .padding(.leading, 20)
            .disabled(!viewModel.clipboardHistoryOptions.showsImagePreviews)

            Toggle(
                localization.localized("Show color code previews"),
                isOn: $viewModel.clipboardHistoryOptions.showsColorCodePreviews
            )
            .toggleStyle(.checkbox)
            caption(localization.localized("Text such as #FF8800 is shown with a color swatch."))
        }
    }

    /// 数値の入力欄と増減ボタン。範囲外の値は保存するときに範囲内へ収める
    private func integerField(
        _ value: Binding<Int>,
        in range: ClosedRange<Int>,
        step: Int = 1,
        label: String,
        unit: String
    ) -> some View {
        HStack(spacing: 4) {
            TextField(localization.localized(label), value: value, format: .number.grouping(.never))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 56)
            Stepper(localization.localized(label), value: value, in: range, step: step)
                .labelsHidden()
            Text(localization.localized(unit))
        }
    }

    private var actionButtons: some View {
        HStack {
            Spacer()

            Button(localization.localized("Cancel")) {
                onClose()
            }
            .keyboardShortcut(.cancelAction)

            Button(localization.localized("Save")) {
                commitPendingEdits()
                if viewModel.save() {
                    onClose()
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
            // 6 つのタブが設定画面の幅（640pt）に収まるようにする
            .frame(width: 96, height: 48)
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

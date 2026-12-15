import SwiftUI

/// スニペットの編集ウィンドウ。左にフォルダとスニペットの一覧、右に選んだものの編集欄（Clipy と同じ並び）
struct SnippetEditorView: View {
    @EnvironmentObject private var localization: LocalizationManager
    @ObservedObject var viewModel: SnippetEditorViewModel
    let onImport: () -> Void
    let onExport: () -> Void

    @State private var isConfirmingDelete = false

    var body: some View {
        HSplitView {
            sidebar
                .frame(minWidth: 220, idealWidth: 240, maxWidth: 360)
            detail
                .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 620, minHeight: 380)
        .alert(deleteTitle, isPresented: $isConfirmingDelete) {
            Button(localization.localized("Delete"), role: .destructive) {
                viewModel.deleteSelection()
            }
            Button(localization.localized("Cancel"), role: .cancel) {}
        } message: {
            Text(localization.localized("This cannot be undone."))
        }
    }

    // MARK: - 一覧

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $viewModel.selection) {
                ForEach(viewModel.folders) { folder in
                    Label(folder.displayTitle, systemImage: "folder")
                        .foregroundStyle(folder.isEnabled ? .primary : .secondary)
                        .tag(SnippetSelection.folder(folder.id))
                    ForEach(folder.snippets) { snippet in
                        Label(snippet.displayTitle, systemImage: "text.quote")
                            .lineLimit(1)
                            .padding(.leading, 18)
                            .foregroundStyle(folder.isEnabled && snippet.isEnabled ? .primary : .secondary)
                            .tag(SnippetSelection.snippet(snippet.id, folderID: folder.id))
                    }
                }
            }
            .onDeleteCommand {
                requestDelete()
            }

            Divider()

            HStack(spacing: 2) {
                toolbarButton("folder.badge.plus", help: "Add Folder") {
                    viewModel.addFolder()
                }
                toolbarButton("plus", help: "Add Snippet") {
                    viewModel.addSnippet()
                }
                toolbarButton("minus", help: "Delete") {
                    requestDelete()
                }
                .disabled(viewModel.selection == nil)
                toolbarButton("chevron.up", help: "Move Up") {
                    viewModel.moveSelection(by: -1)
                }
                .disabled(!viewModel.canMoveUp)
                toolbarButton("chevron.down", help: "Move Down") {
                    viewModel.moveSelection(by: 1)
                }
                .disabled(!viewModel.canMoveDown)

                Spacer(minLength: 0)

                Menu {
                    Button(localization.localized("Import from Clipy…"), action: onImport)
                    Button(localization.localized("Export…"), action: onExport)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(localization.localized("Import and Export"))
            }
            .buttonStyle(.borderless)
            .padding(6)

            if let message = viewModel.message {
                HStack(alignment: .top, spacing: 4) {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(viewModel.isErrorMessage ? Color.red : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button {
                        viewModel.clearMessage()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
            }
        }
    }

    private func toolbarButton(_ systemImage: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .frame(width: 22, height: 18)
        }
        .help(localization.localized(help))
        .accessibilityLabel(localization.localized(help))
    }

    private var deleteTitle: String {
        if case .folder = viewModel.selection {
            return localization.localized("Delete this folder and its snippets?")
        }
        return localization.localized("Delete this snippet?")
    }

    private func requestDelete() {
        guard viewModel.selection != nil else {
            return
        }
        isConfirmingDelete = true
    }

    // MARK: - 編集欄

    @ViewBuilder
    private var detail: some View {
        if let folder = viewModel.selectedFolder {
            folderDetail(folder)
        } else if let snippet = viewModel.selectedSnippet, let folderID = viewModel.selection?.folderID {
            snippetDetail(snippet, folderID: folderID)
        } else if viewModel.folders.isEmpty {
            StateMessageView(
                title: localization.localized("No snippets yet"),
                message: localization.localized("Add a folder, then add snippets to it.")
            )
        } else {
            StateMessageView(
                title: localization.localized("Select a folder or snippet."),
                message: ""
            )
        }
    }

    private func folderDetail(_ folder: SnippetFolder) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            labeledField("Name") {
                TextField(
                    localization.localized("Name"),
                    text: Binding(get: { folder.title }, set: viewModel.setFolderTitle)
                )
                .labelsHidden()
            }
            Toggle(
                localization.localized("Show in the popup"),
                isOn: Binding(get: { folder.isEnabled }, set: viewModel.setFolderEnabled)
            )
            .toggleStyle(.checkbox)
            Text(localization.localizedFormat("%d snippets", folder.snippets.count))
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(16)
        .id(folder.id)
    }

    private func snippetDetail(_ snippet: Snippet, folderID: SnippetFolder.ID) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            labeledField("Name") {
                TextField(
                    localization.localized("Name"),
                    text: Binding(get: { snippet.title }, set: viewModel.setSnippetTitle)
                )
                .labelsHidden()
            }
            labeledField("Folder") {
                Picker(
                    localization.localized("Folder"),
                    selection: Binding(get: { folderID }, set: viewModel.moveSelectedSnippet)
                ) {
                    ForEach(viewModel.folders) { folder in
                        Text(folder.displayTitle).tag(folder.id)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            Toggle(
                localization.localized("Show in the popup"),
                isOn: Binding(get: { snippet.isEnabled }, set: viewModel.setSnippetEnabled)
            )
            .toggleStyle(.checkbox)

            Text(localization.localized("Content"))
                .font(.headline)
            TextEditor(text: Binding(get: { snippet.content }, set: viewModel.setSnippetContent))
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(4)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(nsColor: .separatorColor)))
            Text(localization.localized("The content is pasted as plain text. The name is shown in the popup."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .id(snippet.id)
    }

    private func labeledField<Content: View>(_ titleKey: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text(localization.localized(titleKey))
                .frame(width: 60, alignment: .trailing)
            content()
        }
    }
}

import AppKit
import SwiftUI

struct FileItemTile: View {
    let file: FileItem
    let isSelected: Bool
    let isRenaming: Bool
    let thumbnailHeight: CGFloat
    let thumbnailSize: CGSize
    let dragURLs: () -> [URL]
    let onSelect: (FileBrowserViewModel.SelectionMode) -> Void
    let onAction: (FileAction) -> Void
    let onRename: (String) -> Void
    let onCancelRename: () -> Void

    @State private var thumbnailState: ThumbnailState = .loading
    @State private var renameDraft: String
    @FocusState private var isRenameFieldFocused: Bool

    init(
        file: FileItem,
        isSelected: Bool,
        isRenaming: Bool,
        thumbnailHeight: CGFloat,
        thumbnailSize: CGSize,
        dragURLs: @escaping () -> [URL],
        onSelect: @escaping (FileBrowserViewModel.SelectionMode) -> Void,
        onAction: @escaping (FileAction) -> Void,
        onRename: @escaping (String) -> Void,
        onCancelRename: @escaping () -> Void
    ) {
        self.file = file
        self.isSelected = isSelected
        self.isRenaming = isRenaming
        self.thumbnailHeight = thumbnailHeight
        self.thumbnailSize = thumbnailSize
        self.dragURLs = dragURLs
        self.onSelect = onSelect
        self.onAction = onAction
        self.onRename = onRename
        self.onCancelRename = onCancelRename
        _renameDraft = State(initialValue: file.baseName)
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(.quaternary)

                if file.presentationKind == .fileIcon {
                    Image(
                        nsImage: ThumbnailProvider.shared.fileIcon(
                            forFileExtension: file.fileExtension
                        )
                    )
                    .resizable()
                    .scaledToFit()
                    .frame(width: 64, height: 64)
                } else {
                    thumbnailContent
                }
            }
            .frame(height: thumbnailHeight)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            fileNameContent
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(isSelected ? Color.accentColor.opacity(0.16) : Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
        )
        .contentShape(Rectangle())
        .overlay(
            FileDragInteractionView(
                isSelected: isSelected,
                canEditImage: file.isEditableImage,
                dragURLs: dragURLs,
                onSelect: onSelect,
                onAction: onAction
            )
            .allowsHitTesting(!isRenaming)
        )
        .task(id: thumbnailRequest) {
            guard file.presentationKind == .thumbnail else {
                return
            }

            // 表示サイズや更新日時が変わっただけなら、新しい画像ができるまで今の画像を残してちらつきを防ぐ
            if !thumbnailState.isLoaded {
                thumbnailState = .loading
            }

            if let loadedThumbnail = await ThumbnailProvider.shared.thumbnail(
                for: file,
                size: thumbnailSize
            ) {
                guard !Task.isCancelled else {
                    return
                }
                thumbnailState = .loaded(loadedThumbnail)
            } else {
                guard !Task.isCancelled else {
                    return
                }
                thumbnailState = .failed
            }
        }
        .onChange(of: isRenaming) { _, isRenaming in
            guard isRenaming else {
                return
            }

            renameDraft = file.baseName
        }
    }

    @ViewBuilder
    private var fileNameContent: some View {
        if isRenaming {
            HStack(spacing: 0) {
                TextField("", text: $renameDraft)
                    .textFieldStyle(.roundedBorder)
                    .focused($isRenameFieldFocused)
                    .onSubmit {
                        onRename(renameDraft)
                    }
                    .onExitCommand {
                        onCancelRename()
                    }

                if !file.fileExtension.isEmpty {
                    Text(".\(file.fileExtension)")
                }
            }
            .font(.caption)
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .top)
            .onAppear {
                focusRenameField()
            }
            .onChange(of: isRenameFieldFocused) { wasFocused, isFocused in
                if isFocused {
                    DispatchQueue.main.async {
                        NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                    }
                } else if wasFocused, isRenaming {
                    onRename(renameDraft)
                }
            }
        } else {
            Text(file.fileName)
                .font(.caption)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .top)
        }
    }

    private func focusRenameField() {
        DispatchQueue.main.async {
            isRenameFieldFocused = true
        }
    }

    @ViewBuilder
    private var thumbnailContent: some View {
        switch thumbnailState {
        case .loaded(let thumbnail):
            Image(nsImage: thumbnail)
                .resizable()
                .scaledToFit()
                .padding(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
        case .loading:
            VStack(spacing: 6) {
                Image(systemName: "photo")
                    .font(.system(size: 30))
                ProgressView()
                    .controlSize(.small)
            }
            .foregroundStyle(.secondary)
        case .failed:
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
        }
    }

    private var thumbnailRequest: ThumbnailRequest? {
        guard file.presentationKind == .thumbnail else {
            return nil
        }
        return ThumbnailRequest(file: file, size: thumbnailSize)
    }
}

private struct ThumbnailRequest: Hashable {
    let file: FileItem
    let size: CGSize
}

private enum ThumbnailState {
    case loading
    case loaded(NSImage)
    case failed

    var isLoaded: Bool {
        if case .loaded = self {
            return true
        }
        return false
    }
}

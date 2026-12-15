import SwiftUI

/// キャレット位置に出すクリップボード履歴。テキストと画像をタブで分ける
struct ClipboardHistoryView: View {
    static let size = CGSize(width: 360, height: 420)

    @EnvironmentObject private var localization: LocalizationManager
    @ObservedObject var viewModel: ClipboardHistoryViewModel
    @ObservedObject var store: ClipboardHistoryStore

    var body: some View {
        VStack(spacing: 0) {
            Picker(localization.localized("Clipboard History"), selection: $viewModel.kind) {
                ForEach(ClipboardHistoryKind.allCases) { kind in
                    Text(title(for: kind)).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(10)

            Divider()

            if viewModel.items.isEmpty {
                StateMessageView(
                    title: localization.localized(
                        viewModel.kind == .text ? "No copied text yet" : "No copied images yet"
                    ),
                    message: localization.localized("Items you copy will appear here.")
                )
            } else {
                list
            }

            Divider()

            Text(footerText)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(.regularMaterial)
        .overlay {
            if viewModel.isConfirmingClear {
                ClearHistoryConfirmation(viewModel: viewModel)
            }
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 2) {
                    ForEach(Array(viewModel.rows.enumerated()), id: \.element.id) { index, row in
                        rowView(for: row, isSelected: index == viewModel.selectedIndex)
                            .id(row.id)
                    }
                }
                .padding(6)
            }
            .onChange(of: viewModel.selectedIndex) { _, _ in
                if let selectedRow = viewModel.selectedRow {
                    proxy.scrollTo(selectedRow.id)
                }
            }
            .onChange(of: viewModel.kind) { _, _ in
                if let firstRow = viewModel.rows.first {
                    proxy.scrollTo(firstRow.id, anchor: .top)
                }
            }
        }
    }

    private func rowView(for row: ClipboardHistoryRow, isSelected: Bool) -> some View {
        let options = viewModel.options
        return HStack(spacing: 8) {
            switch row {
            case .item(let item, let index, let isInFolder):
                if isInFolder {
                    Spacer().frame(width: 12)
                }
                if let number = options.numberLabel(forIndex: index) {
                    Text(number)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 14, alignment: .trailing)
                }
                switch item {
                case .text(let clip):
                    TextClipRow(clip: clip, options: options)
                case .image(let clip):
                    ImageClipRow(clip: clip, url: store.imageURL(for: clip), options: options)
                }
            case .folder(let range, let isExpanded):
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                if options.showsIcons {
                    Image(systemName: "folder")
                        .foregroundStyle(.secondary)
                }
                Text(options.folderTitle(for: range))
                    .monospacedDigit()
            case .clearHistory:
                if options.showsIcons {
                    Image(systemName: "trash")
                        .foregroundStyle(.secondary)
                        .frame(width: 14)
                }
                Text(localization.localized("Clear History…"))
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 6)
                .fill(isSelected ? Color.accentColor.opacity(0.25) : Color.clear)
        }
        .contentShape(Rectangle())
        .help(toolTip(for: row) ?? "")
        .onHover { isHovering in
            if isHovering {
                viewModel.hover(row, mouseLocation: NSEvent.mouseLocation)
            }
        }
        .onTapGesture {
            viewModel.activate(row)
        }
    }

    private func toolTip(for row: ClipboardHistoryRow) -> String? {
        guard case .item(.text(let clip), _, _) = row else {
            return nil
        }
        return viewModel.options.toolTip(for: clip)
    }

    /// 操作の案内。設定に合わせて「貼り付け / コピー」と数字キーの範囲を変える
    private var footerText: String {
        let options = viewModel.options
        let chooseAction = localization.localized(options.pastesAfterChoosing ? "Paste" : "Copy")
        var parts = ["↩ \(chooseAction)"]
        if let numberRange = options.numberKeyRangeLabel {
            parts.append("\(numberRange) \(chooseAction)")
        }
        parts += [
            "⇥ \(localization.localized("Switch tab"))",
            "⌘⌫ \(localization.localized("Delete"))",
            "esc \(localization.localized("Close"))"
        ]
        return parts.joined(separator: "   ")
    }

    private func title(for kind: ClipboardHistoryKind) -> String {
        let count = kind == .text ? store.textClips.count : store.imageClips.count
        return "\(localization.localized(kind.titleKey)) (\(count))"
    }
}

/// 「履歴を消去」を選んだときの確認。パネルを閉じずにその場で確かめる
private struct ClearHistoryConfirmation: View {
    @EnvironmentObject private var localization: LocalizationManager
    @ObservedObject var viewModel: ClipboardHistoryViewModel

    var body: some View {
        ZStack {
            Color.black.opacity(0.2)

            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title)
                    .foregroundStyle(.orange)
                Text(localization.localized("Clear all clipboard history?"))
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text(localization.localized("Text and images are both cleared. This cannot be undone."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 8) {
                    Button(localization.localized("Cancel")) {
                        viewModel.cancelClear()
                    }
                    Button(localization.localized("Clear History"), role: .destructive) {
                        viewModel.clearHistory()
                    }
                    .buttonStyle(.borderedProminent)
                }
                Text(localization.localized("↩ Clear   esc Cancel"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(maxWidth: 280)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .shadow(radius: 8)
        }
    }
}

private struct TextClipRow: View {
    @EnvironmentObject private var localization: LocalizationManager
    let clip: TextClip
    let options: ClipboardHistoryOptions

    var body: some View {
        HStack(spacing: 8) {
            if options.showsColorCodePreviews, let color = ClipboardColorCode(text: clip.text) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha))
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.primary.opacity(0.2)))
                    .frame(width: 16, height: 16)
            } else if options.showsIcons {
                Image(systemName: "doc.plaintext")
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(options.title(for: clip))
                    .lineLimit(2)
                    .truncationMode(.tail)
                Text(clip.copiedAt, format: .relative(presentation: .named))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .environment(\.locale, localization.locale)
    }
}

private struct ImageClipRow: View {
    @EnvironmentObject private var localization: LocalizationManager
    let clip: ImageClip
    let url: URL
    let options: ClipboardHistoryOptions
    @State private var thumbnail: NSImage?

    private var thumbnailSize: CGSize {
        CGSize(width: options.imagePreviewWidth, height: options.imagePreviewHeight)
    }

    var body: some View {
        HStack(spacing: 10) {
            if options.showsImagePreviews {
                Group {
                    if let thumbnail {
                        Image(nsImage: thumbnail)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    } else {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                .frame(width: thumbnailSize.width, height: thumbnailSize.height)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 4))
            } else if options.showsIcons {
                Image(systemName: "photo")
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("\(clip.pixelWidth) × \(clip.pixelHeight)")
                    .font(.callout.monospacedDigit())
                Text(clip.copiedAt, format: .relative(presentation: .named))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .environment(\.locale, localization.locale)
        .task(id: "\(clip.id)-\(options.showsImagePreviews)-\(options.imagePreviewWidth)x\(options.imagePreviewHeight)") {
            guard options.showsImagePreviews else {
                return
            }
            thumbnail = await ThumbnailProvider.shared.thumbnail(
                for: FileItem(url: url, addedAt: nil, modifiedAt: nil),
                size: thumbnailSize
            )
        }
    }
}

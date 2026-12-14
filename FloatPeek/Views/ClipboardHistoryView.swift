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

            Text(localization.localized("↩ Paste   1–9 Paste item   ⇥ Switch tab   ⌘⌫ Delete   esc Close"))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(.regularMaterial)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 2) {
                    ForEach(Array(viewModel.items.enumerated()), id: \.element.id) { index, item in
                        row(for: item, index: index)
                            .id(item.id)
                    }
                }
                .padding(6)
            }
            .onChange(of: viewModel.selectedIndex) { _, _ in
                if let selectedItem = viewModel.selectedItem {
                    proxy.scrollTo(selectedItem.id)
                }
            }
            .onChange(of: viewModel.kind) { _, _ in
                if let firstItem = viewModel.items.first {
                    proxy.scrollTo(firstItem.id, anchor: .top)
                }
            }
        }
    }

    private func row(for item: ClipboardHistoryItem, index: Int) -> some View {
        let isSelected = index == viewModel.selectedIndex
        return HStack(spacing: 8) {
            Text(index < 9 ? "\(index + 1)" : "")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 12)

            switch item {
            case .text(let clip):
                TextClipRow(clip: clip)
            case .image(let clip):
                ImageClipRow(clip: clip, url: store.imageURL(for: clip))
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
        .onHover { isHovering in
            if isHovering {
                viewModel.select(item)
            }
        }
        .onTapGesture {
            viewModel.choose(item)
        }
    }

    private func title(for kind: ClipboardHistoryKind) -> String {
        let count = kind == .text ? store.textClips.count : store.imageClips.count
        return "\(localization.localized(kind.titleKey)) (\(count))"
    }
}

private struct TextClipRow: View {
    @EnvironmentObject private var localization: LocalizationManager
    let clip: TextClip

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(clip.preview)
                .lineLimit(2)
                .truncationMode(.tail)
            Text(clip.copiedAt, format: .relative(presentation: .named))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .environment(\.locale, localization.locale)
    }
}

private struct ImageClipRow: View {
    @EnvironmentObject private var localization: LocalizationManager
    let clip: ImageClip
    let url: URL
    @State private var thumbnail: NSImage?

    private static let thumbnailSize = CGSize(width: 96, height: 64)

    var body: some View {
        HStack(spacing: 10) {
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
            .frame(width: Self.thumbnailSize.width, height: Self.thumbnailSize.height)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 4))

            VStack(alignment: .leading, spacing: 2) {
                Text("\(clip.pixelWidth) × \(clip.pixelHeight)")
                    .font(.callout.monospacedDigit())
                Text(clip.copiedAt, format: .relative(presentation: .named))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .environment(\.locale, localization.locale)
        .task(id: clip.id) {
            thumbnail = await ThumbnailProvider.shared.thumbnail(
                for: FileItem(url: url, addedAt: nil, modifiedAt: nil),
                size: Self.thumbnailSize
            )
        }
    }
}

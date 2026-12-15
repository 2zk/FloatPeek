import AppKit
import SwiftUI

/// キャレット位置に出すクリップボード履歴。テキスト・画像・スニペットをタブで分ける。
/// 行の高さは ClipboardHistoryLayout で決め、パネルの高さは中身に合わせてコントローラが変える
struct ClipboardHistoryView: View {
    /// 選んだ行の位置を測る座標空間。パネルの左上が原点
    static let coordinateSpaceName = "ClipboardHistoryPanel"

    @EnvironmentObject private var localization: LocalizationManager
    @ObservedObject var viewModel: ClipboardHistoryViewModel
    @ObservedObject var store: ClipboardHistoryStore
    @ObservedObject var snippetStore: SnippetStore

    var body: some View {
        let rows = viewModel.rows
        VStack(spacing: 0) {
            Picker(localization.localized("Clipboard History"), selection: $viewModel.kind) {
                ForEach(ClipboardHistoryKind.allCases) { kind in
                    Text(title(for: kind)).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .frame(height: ClipboardHistoryLayout.tabBarHeight)
            // タブの周りの余白をつかんでパネルを動かせる。タブのボタンは今までどおりクリックで切り替わる
            .background(WindowDragArea())

            separator

            if rows.isEmpty {
                StateMessageView(
                    title: localization.localized(
                        viewModel.kind == .text ? "No copied text yet" : "No copied images yet"
                    ),
                    message: localization.localized("Items you copy will appear here.")
                )
                .frame(maxHeight: .infinity)
            } else {
                list(rows)
            }

            separator

            Text(footerText)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: ClipboardHistoryLayout.footerHeight)
        }
        .frame(width: ClipboardHistoryLayout.width)
        .frame(maxHeight: .infinity)
        .background(.regularMaterial)
        .overlay {
            if viewModel.isConfirmingClear {
                ClearHistoryConfirmation(viewModel: viewModel)
            }
        }
        .coordinateSpace(name: Self.coordinateSpaceName)
        .onPreferenceChange(SelectedRowFrameKey.self) { frame in
            MainActor.assumeIsolated {
                viewModel.selectedRowFrame = frame
            }
        }
        // パネルは .fullSizeContentView で透明なタイトルバーを持つ。その分（約 28pt）下へずらされると、
        // 中身に合わせた高さの計算と全文表示の位置が狂うので、パネルの上端から並べる
        .ignoresSafeArea()
    }

    private var separator: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(height: ClipboardHistoryLayout.separatorHeight)
    }

    private func list(_ rows: [ClipboardHistoryRow]) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        rowView(for: row, isSelected: index == viewModel.selectedIndex)
                            .id(row.id)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, ClipboardHistoryLayout.listVerticalPadding)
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
        return HStack(spacing: 6) {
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
                folderLabel(options.folderTitle(for: range), isExpanded: isExpanded, options: options)
                    .monospacedDigit()
            case .clearHistory:
                actionLabel(localization.localized("Clear History…"), systemImage: "trash", options: options)
            case .snippetFolder(_, let title, let isExpanded):
                folderLabel(title, isExpanded: isExpanded, options: options)
            case .snippet(let snippet, _):
                Spacer().frame(width: 12)
                if options.showsIcons {
                    Image(systemName: "text.quote")
                        .foregroundStyle(.secondary)
                        .frame(width: 14)
                }
                Text(snippet.displayTitle)
                    .lineLimit(1)
                    .truncationMode(.tail)
            case .editSnippets:
                actionLabel(localization.localized("Edit Snippets…"), systemImage: "square.and.pencil", options: options)
            }

            Spacer(minLength: 0)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: ClipboardHistoryLayout.rowHeight(of: row, options: options))
        .background {
            RoundedRectangle(cornerRadius: 4)
                .fill(isSelected ? Color.accentColor.opacity(0.25) : Color.clear)
        }
        .background {
            // 選んだ行の位置を知らせ、全文をその横に出せるようにする
            if isSelected {
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: SelectedRowFrameKey.self,
                        value: proxy.frame(in: .named(Self.coordinateSpaceName))
                    )
                }
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovering in
            if isHovering {
                viewModel.hover(row, mouseLocation: NSEvent.mouseLocation)
            }
        }
        .onTapGesture {
            viewModel.activate(row)
        }
    }

    private func folderLabel(_ title: String, isExpanded: Bool, options: ClipboardHistoryOptions) -> some View {
        HStack(spacing: 6) {
            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 14)
            if options.showsIcons {
                Image(systemName: "folder")
                    .foregroundStyle(.secondary)
            }
            Text(title)
                .lineLimit(1)
        }
    }

    private func actionLabel(_ title: String, systemImage: String, options: ClipboardHistoryOptions) -> some View {
        HStack(spacing: 6) {
            if options.showsIcons {
                Image(systemName: systemImage)
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
            }
            Text(title)
        }
    }

    /// 操作の案内。設定に合わせて「貼り付け / コピー」と数字キーの範囲を変える
    private var footerText: String {
        let options = viewModel.options
        let chooseAction = localization.localized(options.pastesAfterChoosing ? "Paste" : "Copy")
        var parts = ["↩ \(chooseAction)"]
        if viewModel.kind == .snippet {
            parts += [
                "→ \(localization.localized("Open folder"))",
                "⇥ \(localization.localized("Switch tab"))",
                "esc \(localization.localized("Close"))"
            ]
            return parts.joined(separator: "   ")
        }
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
        let count: Int
        switch kind {
        case .text:
            count = store.textClips.count
        case .image:
            count = store.imageClips.count
        case .snippet:
            count = snippetStore.enabledSnippetCount
        }
        return "\(localization.localized(kind.titleKey)) (\(count))"
    }
}

/// 選んでいる行の位置。選んでいる行がなければ nil
private struct SelectedRowFrameKey: PreferenceKey {
    static let defaultValue: CGRect? = nil

    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        value = nextValue() ?? value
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

/// テキストの1行。経過時間は出さず、全文表示（ClipboardHistoryDetailView）にだけ出す
private struct TextClipRow: View {
    let clip: TextClip
    let options: ClipboardHistoryOptions

    var body: some View {
        HStack(spacing: 6) {
            if options.showsColorCodePreviews, let color = ClipboardColorCode(text: clip.text) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha))
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.primary.opacity(0.2)))
                    .frame(width: 14, height: 14)
            } else if options.showsIcons {
                Image(systemName: "doc.plaintext")
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
            }

            Text(options.title(for: clip))
                .lineLimit(1)
                .truncationMode(.tail)
        }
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

/// つかんでウィンドウを動かせる場所。手前に重なるボタンなどは、そのままクリックできる
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowDragAreaView {
        WindowDragAreaView()
    }

    func updateNSView(_ nsView: WindowDragAreaView, context: Context) {}
}

final class WindowDragAreaView: NSView {
    override var mouseDownCanMoveWindow: Bool {
        true
    }

    /// FloatPeek はアクティブにならないので、最初のクリックからつかめるようにする
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

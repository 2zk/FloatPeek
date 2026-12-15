import Combine
import Foundation
@preconcurrency import Quartz

@MainActor
protocol FilePreviewing {
    @discardableResult
    func preview(fileURL: URL) -> Bool
}

@MainActor
final class QuickLookManager: NSObject,
    FilePreviewing,
    @preconcurrency QLPreviewPanelDataSource,
    QLPreviewPanelDelegate {
    static let shared = QuickLookManager()

    private final class PreviewItem: NSObject, QLPreviewItem {
        let previewItemURL: URL?
        let previewItemTitle: String?

        init(fileURL: URL, title: String) {
            previewItemURL = fileURL
            previewItemTitle = title
        }
    }

    private var previewItem: PreviewItem?
    private var backgroundColor: QuickLookBackgroundColor
    private var backgroundColorObservation: AnyCancellable?

    private init(preferences: AppPreferences = .shared) {
        backgroundColor = preferences.quickLookBackgroundColor
        super.init()
        backgroundColorObservation = preferences.$quickLookBackgroundColor
            .dropFirst()
            .sink { [weak self] color in
                MainActor.assumeIsolated {
                    self?.applyBackgroundColor(color)
                }
            }
    }

    var isPreviewing: Bool {
        visiblePreviewPanel != nil
    }

    /// 表示中の Quick Look パネル。表示していなければ nil
    var visiblePreviewPanel: QLPreviewPanel? {
        guard QLPreviewPanel.sharedPreviewPanelExists(),
              let panel = QLPreviewPanel.shared(),
              panel.isVisible else {
            return nil
        }

        return panel
    }

    @discardableResult
    func preview(fileURL: URL) -> Bool {
        previewItem = makePreviewItem(fileURL: fileURL)

        guard let panel = QLPreviewPanel.shared() else {
            return false
        }

        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        configureAppearance(of: panel)
        panel.makeKeyAndOrderFront(nil)
        return true
    }

    @discardableResult
    func togglePreview(fileURL: URL) -> Bool {
        if isPreviewing {
            closePreviewIfVisible()
            return true
        }

        return preview(fileURL: fileURL)
    }

    func updatePreviewIfVisible(fileURL: URL) {
        guard let panel = visiblePreviewPanel else {
            return
        }

        previewItem = makePreviewItem(fileURL: fileURL)
        panel.reloadData()
        configureAppearance(of: panel)
    }

    func closePreviewIfVisible() {
        previewItem = nil

        guard let panel = visiblePreviewPanel else {
            return
        }

        panel.reloadData()
        panel.orderOut(nil)
    }

    func applyBackgroundColor(_ color: QuickLookBackgroundColor) {
        backgroundColor = color.normalized()

        guard let panel = visiblePreviewPanel else {
            return
        }

        panel.backgroundColor = makeBackgroundColor()
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        previewItem == nil ? 0 : 1
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        previewItem
    }

    private func configureAppearance(of panel: QLPreviewPanel) {
        panel.titleVisibility = .visible
        panel.titlebarAppearsTransparent = true
        panel.backgroundColor = makeBackgroundColor()
    }

    private func makeBackgroundColor() -> NSColor {
        backgroundColor.nsColor
    }

    private func makePreviewItem(fileURL: URL) -> PreviewItem {
        PreviewItem(
            fileURL: fileURL,
            title: "\(localized("FloatPeek Quick Look")) — \(fileURL.lastPathComponent)"
        )
    }
}

extension QuickLookBackgroundColor {
    /// プレビューと画像エディタの枠に塗る色
    var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }
}

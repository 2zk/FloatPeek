import AppKit
import SwiftUI

@MainActor
protocol ImageEditing {
    /// 画像をエディタで開く。読み込めなかった場合は false を返す
    @discardableResult
    func openEditor(for fileURL: URL) -> Bool
}

/// 画像注釈エディタのウィンドウ。1枚のウィンドウを使い回す
@MainActor
final class ImageEditorWindowController: NSObject, NSWindowDelegate, ImageEditing {
    static let shared = ImageEditorWindowController()

    /// ツールバーや下部ボタンなど、画像以外に必要な高さ
    private static let chromeHeight: CGFloat = 130
    private static let minimumSize = CGSize(width: 640, height: 420)
    private static let maximumScreenFraction: CGFloat = 0.85

    private var window: NSWindow?
    private(set) var document: AnnotationDocument?

    @discardableResult
    func openEditor(for fileURL: URL) -> Bool {
        // 編集中の画像をもう一度開いた場合は、注釈を残したままウィンドウを前に出す
        if let window, window.isVisible,
           document?.sourceURL.standardizedFileURL == fileURL.standardizedFileURL {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return true
        }

        guard let document = AnnotationDocument(contentsOf: fileURL) else {
            return false
        }

        self.document = document
        let window = window ?? makeWindow()
        self.window = window

        let hostingView = NSHostingView(
            rootView: ImageEditorView(
                document: document,
                onCopy: { [weak self] in self?.copyToClipboard() },
                onSave: { [weak self] in self?.saveCopy() },
                onClose: { [weak self] in self?.close() }
            )
        )
        // SwiftUI の内容に合わせてウィンドウサイズが勝手に変わらないようにする
        hostingView.sizingOptions = []
        window.contentView = hostingView
        window.title = localizedFormat("Edit — %@", fileURL.lastPathComponent)
        window.setFrame(frame(for: document), display: true)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    func copyToClipboard() {
        guard let document else {
            return
        }

        guard let image = renderedImage(of: document),
              AnnotatedImageExporter.copyToPasteboard(image) else {
            document.showStatus(localized("Could not copy the image."))
            return
        }

        document.showStatus(localized("Copied to clipboard"))
    }

    func saveCopy() {
        guard let document else {
            return
        }

        do {
            guard let image = renderedImage(of: document) else {
                throw AnnotatedImageExportError.renderFailed
            }
            // 同じ編集中に保存し直したときは、この編集で作ったファイルを上書きして連番を増やさない
            let savedURL = try AnnotatedImageExporter.save(
                image,
                nextTo: document.sourceURL,
                replacing: document.savedCopyURL
            )
            document.savedCopyURL = savedURL
            document.showStatus(localizedFormat("Saved as %@", savedURL.lastPathComponent))
        } catch {
            document.showStatus(localized("Could not save the image."))
        }
    }

    func close() {
        window?.performClose(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // 閉じたら画像と注釈を手放す。未保存の注釈は PoC では確認せず破棄する
        document = nil
        window?.contentView = nil
    }

    private func renderedImage(of document: AnnotationDocument) -> CGImage? {
        AnnotatedImageExporter.render(
            image: document.image,
            annotations: document.annotations,
            metrics: document.metrics
        )
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: Self.minimumSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        // 一覧ウィンドウ（floating）の後ろに隠れないよう同じレベルにする
        window.level = .floating
        window.collectionBehavior.insert(.fullScreenAuxiliary)
        window.contentMinSize = Self.minimumSize
        window.delegate = self
        PoCBranding.apply(to: window)
        return window
    }

    /// 画像の等倍表示に近い大きさで、画面に収まる範囲の中央に置く
    private func frame(for document: AnnotationDocument) -> CGRect {
        let screen = targetScreen()
        let visibleFrame = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let backingScale = screen?.backingScaleFactor ?? 2
        let imageSize = document.metrics.imageSize
        let padding = AnnotationCanvasNSView.imagePadding * 2

        let desiredContentSize = CGSize(
            width: imageSize.width / backingScale + padding,
            height: imageSize.height / backingScale + padding + Self.chromeHeight
        )
        let maximumSize = CGSize(
            width: visibleFrame.width * Self.maximumScreenFraction,
            height: visibleFrame.height * Self.maximumScreenFraction
        )
        let contentSize = CGSize(
            width: min(max(desiredContentSize.width, Self.minimumSize.width), maximumSize.width),
            height: min(max(desiredContentSize.height, Self.minimumSize.height), maximumSize.height)
        )

        let contentRect = CGRect(
            x: visibleFrame.midX - contentSize.width / 2,
            y: visibleFrame.midY - contentSize.height / 2,
            width: contentSize.width,
            height: contentSize.height
        )
        return window?.frameRect(forContentRect: contentRect) ?? contentRect
    }

    private func targetScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouseLocation, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }
}

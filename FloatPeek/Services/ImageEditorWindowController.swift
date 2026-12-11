import AppKit
import SwiftUI

/// ⌘S の保存方法
enum ImageEditorSaveMode: Equatable {
    /// 既定。元画像の隣に「元名-edited.png」を作る
    case editedCopy
    /// 撮影した直後の画像用。元ファイルを同じ形式のまま上書きする
    case overwriteSource
}

@MainActor
protocol ImageEditing {
    /// 画像をエディタで開く。読み込めなかった場合は false を返す
    @discardableResult
    func openEditor(for fileURL: URL, saveMode: ImageEditorSaveMode) -> Bool
}

extension ImageEditing {
    @discardableResult
    func openEditor(for fileURL: URL) -> Bool {
        openEditor(for: fileURL, saveMode: .editedCopy)
    }
}

/// 画像注釈エディタのウィンドウ。1枚のウィンドウを使い回す
@MainActor
final class ImageEditorWindowController: NSObject, NSWindowDelegate, ImageEditing {
    static let shared = ImageEditorWindowController()

    /// ツールバーや下部ボタンなど、画像以外に必要な高さ
    private static let chromeHeight: CGFloat = 130
    /// ツールが 7 つ並んでも切れない幅
    private static let minimumSize = CGSize(width: 680, height: 420)
    private static let maximumScreenFraction: CGFloat = 0.85

    private let preferences: AppPreferences
    private var window: NSWindow?
    private(set) var document: AnnotationDocument?
    /// 撮影時にクリップボードへ入れた元画像の変更回数。保存時にまだ同じなら注釈入りへ差し替える。
    /// 塗りつぶしで隠して保存したのに、隠す前の画像を貼ってしまうのを防ぐ
    private var capturedClipboardChangeCount: Int?

    private init(preferences: AppPreferences = .shared) {
        self.preferences = preferences
        super.init()

        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(applicationActivityDidChange),
            name: NSApplication.didBecomeActiveNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(applicationActivityDidChange),
            name: NSApplication.didResignActiveNotification,
            object: nil
        )
    }

    /// FloatPeek が前面のときは一覧ウィンドウ（floating）の後ろに隠れないよう同じレベルにし、
    /// 他のアプリへ切り替えたら貼り付け先を覆わないよう通常のレベルへ下げる
    static func windowLevel(appIsActive: Bool) -> NSWindow.Level {
        appIsActive ? .floating : .normal
    }

    @discardableResult
    func openEditor(for fileURL: URL, saveMode: ImageEditorSaveMode) -> Bool {
        // 編集中の画像をもう一度開いた場合は、注釈を残したままウィンドウを前に出す（最小化中も含む）。
        // 撮影直後は同じ名前でも中身が新しい画像（{seq} の番号の再利用など）なので、使い回さず読み直す
        if saveMode != .overwriteSource,
           let window, window.isVisible || window.isMiniaturized,
           let document,
           document.sourceURL.standardizedFileURL == fileURL.standardizedFileURL {
            bringToFront(window)
            return true
        }

        // 別の画像に切り替えると、まだコピーも保存もしていない注釈は消える
        if let window, window.isVisible || window.isMiniaturized,
           let document, document.hasUnexportedChanges,
           !confirmReplacingDocument() {
            return true
        }

        guard let document = AnnotationDocument(
            contentsOf: fileURL,
            color: preferences.annotationColor,
            strokeWidth: preferences.annotationStrokeWidth,
            saveMode: saveMode
        ) else {
            return false
        }
        document.onStyleChange = { [weak self] color, strokeWidth in
            self?.preferences.setAnnotationColor(color)
            self?.preferences.setAnnotationStrokeWidth(strokeWidth)
        }
        document.saveFormat = preferences.annotationSaveFormat
        document.onSaveFormatChange = { [weak self] format in
            self?.preferences.setAnnotationSaveFormat(format)
        }

        self.document = document
        capturedClipboardChangeCount = nil
        let window = window ?? makeWindow()
        self.window = window

        let hostingView = NSHostingView(
            rootView: ImageEditorView(
                document: document,
                onCopy: { [weak self] in self?.copyToClipboard() },
                onCopyAndClose: { [weak self] in self?.copyAndClose() },
                onSave: { [weak self] in self?.saveCopy() },
                onClose: { [weak self] in self?.close() }
            )
        )
        // SwiftUI の内容に合わせてウィンドウサイズが勝手に変わらないようにする
        hostingView.sizingOptions = []
        window.contentView = hostingView
        window.title = localizedFormat("Edit — %@", fileURL.lastPathComponent)
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.setFrame(frame(for: document), display: true)
        bringToFront(window)
        return true
    }

    /// 撮影した画像を、上書き保存のモードで開く。撮影時にクリップボードへコピーしていれば、
    /// 保存したときにクリップボードも注釈入りへ差し替えられるよう覚えておく
    @discardableResult
    func openCapturedScreenshot(at fileURL: URL, copiedToClipboard: Bool) -> Bool {
        let clipboardChangeCount = NSPasteboard.general.changeCount
        guard openEditor(for: fileURL, saveMode: .overwriteSource) else {
            return false
        }
        if copiedToClipboard {
            capturedClipboardChangeCount = clipboardChangeCount
        }
        return true
    }

    /// 注釈入りの画像をクリップボードへコピーする。成功したら true
    @discardableResult
    func copyToClipboard() -> Bool {
        guard let document else {
            return false
        }

        commitTextInput()
        guard let image = renderedImage(of: document),
              AnnotatedImageExporter.copyToPasteboard(image, dpi: document.sourceDPI) else {
            document.showStatus(localized("Could not copy the image."))
            return false
        }

        document.markExported()
        // 以後の保存でも、クリップボードの画像を最新の注釈に合わせる
        if capturedClipboardChangeCount != nil {
            capturedClipboardChangeCount = NSPasteboard.general.changeCount
        }
        document.showStatus(localized("Copied to clipboard"))
        return true
    }

    /// コピーしてそのまま閉じる。コピーできなかったときは閉じない
    func copyAndClose() {
        guard copyToClipboard() else {
            return
        }
        close()
    }

    func saveCopy() {
        guard let document else {
            return
        }

        commitTextInput()
        let destinationFolder = document.sourceURL.deletingLastPathComponent()
        do {
            guard let image = renderedImage(of: document) else {
                throw AnnotatedImageExportError.renderFailed
            }

            let savedURL: URL
            if document.saveMode == .overwriteSource,
               AnnotatedImageExporter.fileFormat(forExtension: document.sourceURL.pathExtension) != nil {
                try AnnotatedImageExporter.overwrite(image, at: document.sourceURL, dpi: document.sourceDPI)
                savedURL = document.sourceURL
                // 撮影時にコピーした元画像がまだクリップボードにあれば、注釈入りに差し替える
                if let count = capturedClipboardChangeCount,
                   NSPasteboard.general.changeCount == count,
                   AnnotatedImageExporter.copyToPasteboard(image, dpi: document.sourceDPI) {
                    capturedClipboardChangeCount = NSPasteboard.general.changeCount
                }
            } else {
                // 同じ編集中に保存し直したときは、この編集で作ったファイルを上書きして連番を増やさない
                savedURL = try AnnotatedImageExporter.save(
                    image,
                    nextTo: document.sourceURL,
                    replacing: document.savedCopyURL,
                    format: document.saveFormat,
                    dpi: document.sourceDPI
                )
                document.savedCopyURL = savedURL
            }
            document.markExported()
            document.showStatus(localizedFormat("Saved as %@", savedURL.lastPathComponent))
        } catch {
            showSaveError(error, folderURL: destinationFolder)
        }
    }

    func close() {
        window?.performClose(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // 入力中の文字を確定してから、未コピーの注釈があるか確かめる
        commitTextInput()
        return document?.confirmDiscardIfNeeded() ?? true
    }

    func windowWillClose(_ notification: Notification) {
        // 閉じたら画像と注釈を手放す
        document = nil
        window?.contentView = nil
    }

    /// 文字入力中なら確定する。そのあとも 2 回目の Esc やツールのキーを受けられるよう、キャンバスへフォーカスを戻す
    private func commitTextInput() {
        guard let window,
              let textView = window.firstResponder as? NSTextView,
              textView.isFieldEditor else {
            return
        }

        window.makeFirstResponder(nil)
        if let canvas = window.contentView.flatMap(Self.canvasView(in:)) {
            window.makeFirstResponder(canvas)
        }
    }

    private static func canvasView(in view: NSView) -> AnnotationCanvasNSView? {
        if let canvas = view as? AnnotationCanvasNSView {
            return canvas
        }
        for subview in view.subviews {
            if let canvas = canvasView(in: subview) {
                return canvas
            }
        }
        return nil
    }

    @objc private func applicationActivityDidChange() {
        window?.level = Self.windowLevel(appIsActive: NSApp.isActive)
    }

    private func bringToFront(_ window: NSWindow) {
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.level = Self.windowLevel(appIsActive: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// 未コピーの注釈を捨てて別の画像を開いてよいか確かめる
    private func confirmReplacingDocument() -> Bool {
        // 撮影はほかのアプリが前面のまま進むので、前に出さないとダイアログが隠れて操作できない
        NSApp.activate(ignoringOtherApps: true)
        if let window {
            bringToFront(window)
        }
        let alert = NSAlert()
        alert.messageText = localized("Discard annotations and open another image?")
        alert.addButton(withTitle: localized("Discard and Open"))
        alert.addButton(withTitle: localized("Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func showSaveError(_ error: Error, folderURL: URL) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = localized("Could not save the image.")
        alert.informativeText = localizedFormat("The image could not be saved to %@.", folderURL.path)
            + "\n" + error.localizedDescription
        alert.addButton(withTitle: localized("OK"))
        if let window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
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
        window.level = Self.windowLevel(appIsActive: NSApp.isActive)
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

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

/// 開いた元ファイルが今も同じファイルかを見分ける印。
/// 名前を変えた・ゴミ箱へ移した・同じ名前の新しい撮影で置き換わった、などを ⌘S の上書きの前に見つける
struct SourceFileIdentity: Equatable {
    /// ファイルシステム上のファイルの番号。置き換え（別ファイルの書き込み）で変わる
    let resourceIdentifier: NSObject
    /// ほかのアプリがその場で書き換えたときに変わる
    let modificationDate: Date?

    /// ファイルがなければ nil
    static func current(of url: URL) -> SourceFileIdentity? {
        var url = url
        // URL は属性をキャッシュするので、毎回読み直す
        url.removeAllCachedResourceValues()
        guard let values = try? url.resourceValues(forKeys: [.fileResourceIdentifierKey, .contentModificationDateKey]),
              let identifier = values.fileResourceIdentifier as? NSObject else {
            return nil
        }
        return SourceFileIdentity(resourceIdentifier: identifier, modificationDate: values.contentModificationDate)
    }

    static func == (lhs: SourceFileIdentity, rhs: SourceFileIdentity) -> Bool {
        lhs.resourceIdentifier.isEqual(rhs.resourceIdentifier) && lhs.modificationDate == rhs.modificationDate
    }
}

/// 画像を開くときに、開いているエディタをどう扱うか
enum ImageEditorOpenDecision: Equatable {
    /// 新しいウィンドウで開く
    case openNew
    /// 同じ画像を開いているウィンドウ（番号）を前に出す
    case bringToFront(Int)
    /// 同じ名前の撮影ファイルを開いているウィンドウ（番号）を閉じて、新しく開き直す
    case replace(Int)
}

/// 画像注釈エディタのウィンドウ群。画像ごとに別のウィンドウで開く
@MainActor
final class ImageEditorWindowController: NSObject, ImageEditing {
    static let shared = ImageEditorWindowController()

    /// 新しいウィンドウを、前のウィンドウから右下へずらす量
    static let cascadeOffset = CGSize(width: 24, height: 24)

    private let preferences: AppPreferences
    /// 開いているエディタ。後ろほど新しい
    private(set) var sessions: [ImageEditorSession] = []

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

    /// 開いている画像（`openURLs`）に対して、`url` をどう開くかを決める
    static func openDecision(
        for url: URL,
        saveMode: ImageEditorSaveMode,
        openURLs: [URL]
    ) -> ImageEditorOpenDecision {
        // 保存先の設定とフォルダタブでパスの書き方（シンボリックリンク経由など）が違っても、同じ画像とみなす
        let target = url.standardizedFileURL.resolvingSymlinksInPath()
        guard let index = openURLs.lastIndex(where: {
            $0.standardizedFileURL.resolvingSymlinksInPath() == target
        }) else {
            return .openNew
        }
        // 編集中の画像をもう一度開いた場合は、注釈を残したまま前に出す。
        // 撮影直後は同じ名前でも中身が新しい画像（{seq} の番号の再利用など）なので読み直す。
        // 古いウィンドウを残すと、その ⌘S が新しい撮影ファイルを上書きしてしまう
        return saveMode == .overwriteSource ? .replace(index) : .bringToFront(index)
    }

    /// `openSession` の結果
    private enum OpenResult {
        case opened(ImageEditorSession)
        /// 開いているウィンドウを前に出した、または置き換えをキャンセルした
        case keptExisting
        /// 画像を読み込めなかった
        case failed
    }

    @discardableResult
    func openEditor(for fileURL: URL, saveMode: ImageEditorSaveMode) -> Bool {
        if case .failed = openSession(for: fileURL, saveMode: saveMode) {
            return false
        }
        return true
    }

    /// 撮影した画像を、上書き保存のモードで開く。撮影時にクリップボードへコピーしていれば、
    /// 保存したときにクリップボードも注釈入りへ差し替えられるよう覚えておく
    @discardableResult
    func openCapturedScreenshot(at fileURL: URL, copiedToClipboard: Bool) -> Bool {
        let clipboardChangeCount = NSPasteboard.general.changeCount
        switch openSession(for: fileURL, saveMode: .overwriteSource) {
        case let .opened(session):
            if copiedToClipboard {
                session.capturedClipboardChangeCount = clipboardChangeCount
            }
            return true
        case .keptExisting:
            return true
        case .failed:
            return false
        }
    }

    /// 終了してよければ true を返す。コピーも保存もしていない注釈があれば、破棄してよいか確かめる
    func confirmTermination() -> Bool {
        for session in sessions {
            session.commitTextInput()
        }
        guard let session = sessions.last(where: { $0.document.hasUnexportedChanges }) else {
            return true
        }

        session.bringToFront()
        let alert = NSAlert()
        alert.messageText = localized("Discard annotations and quit?")
        alert.informativeText = localized("Annotations that have not been copied or saved will be lost.")
        alert.addButton(withTitle: localized("Discard and Quit"))
        alert.addButton(withTitle: localized("Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func openSession(for fileURL: URL, saveMode: ImageEditorSaveMode) -> OpenResult {
        // 元ファイルが新しい撮影で置き換わったウィンドウは、中身が別の画像なので比べない
        let candidates = sessions.filter { !$0.document.isSourceReplaced }
        let decision = Self.openDecision(
            for: fileURL,
            saveMode: saveMode,
            openURLs: candidates.map(\.document.sourceURL)
        )
        var replacedSession: ImageEditorSession?
        switch decision {
        case .openNew:
            break
        case let .bringToFront(index):
            candidates[index].bringToFront()
            return .keptExisting
        case let .replace(index):
            let session = candidates[index]
            session.commitTextInput()
            if session.document.hasUnexportedChanges, !confirmReplacing(session) {
                // 残したウィンドウの ⌘S が新しい撮影ファイルを上書きしないようにし、新しい撮影は次から開けるようにする
                session.document.markSourceReplaced()
                return .keptExisting
            }
            replacedSession = session
        }

        // 読み込む前に印を取る。読み込みの途中で置き換わっても、上書きの前に気づける
        let sourceIdentity = SourceFileIdentity.current(of: fileURL)
        guard let document = AnnotationDocument(
            contentsOf: fileURL,
            color: preferences.annotationColor,
            strokeWidth: preferences.annotationStrokeWidth,
            saveMode: saveMode
        ) else {
            // 読み込めなくても元ファイルは置き換わっているので、古いウィンドウには上書きさせない
            replacedSession?.document.markSourceReplaced()
            return .failed
        }
        document.onStyleChange = { [weak self] color, strokeWidth in
            self?.preferences.setAnnotationColor(color)
            self?.preferences.setAnnotationStrokeWidth(strokeWidth)
        }
        document.saveFormat = preferences.annotationSaveFormat
        document.onSaveFormatChange = { [weak self] format in
            self?.preferences.setAnnotationSaveFormat(format)
        }

        // 置き換えるときは同じ位置に開き、それ以外は前のウィンドウから少しずらして重なりを見分けられるようにする
        let previousFrame = (replacedSession ?? sessions.last)?.window.frame
        replacedSession?.closeWithoutConfirmation()

        let session = ImageEditorSession(document: document, sourceIdentity: sourceIdentity) { [weak self] closedSession in
            self?.sessions.removeAll { $0 === closedSession }
        }
        session.place(previousFrame: previousFrame, isReplacing: replacedSession != nil)
        sessions.append(session)
        session.bringToFront()
        return .opened(session)
    }

    /// 未コピーの注釈を捨てて、同じ名前の新しい撮影ファイルを開いてよいか確かめる
    private func confirmReplacing(_ session: ImageEditorSession) -> Bool {
        // 撮影はほかのアプリが前面のまま進むので、前に出さないとダイアログが隠れて操作できない
        session.bringToFront()
        let alert = NSAlert()
        alert.messageText = localized("Discard annotations and open another image?")
        alert.addButton(withTitle: localized("Discard and Open"))
        alert.addButton(withTitle: localized("Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    @objc private func applicationActivityDidChange() {
        let level = Self.windowLevel(appIsActive: NSApp.isActive)
        for session in sessions {
            session.window.level = level
        }
    }
}

/// 1枚の画像を編集するエディタのウィンドウ
@MainActor
final class ImageEditorSession: NSObject, NSWindowDelegate {
    /// ツールバーや下部ボタンなど、画像以外に必要な高さ
    private static let chromeHeight: CGFloat = 130
    /// ツールが 7 つ並んでも切れない幅
    private static let minimumSize = CGSize(width: 680, height: 420)
    private static let maximumScreenFraction: CGFloat = 0.85

    let document: AnnotationDocument
    let window: NSWindow
    /// 撮影時にクリップボードへ入れた元画像の変更回数。保存時にまだ同じなら注釈入りへ差し替える。
    /// 塗りつぶしで隠して保存したのに、隠す前の画像を貼ってしまうのを防ぐ
    var capturedClipboardChangeCount: Int?
    /// 撮影時の元画像を、クリップボード履歴から外し済みか
    private var hasForgottenCapturedOriginal = false
    /// 開いたとき（と前回上書きしたとき）の元ファイルの印。上書きの前に今の印と比べる
    private var sourceIdentity: SourceFileIdentity?
    private let onClose: (ImageEditorSession) -> Void

    init(
        document: AnnotationDocument,
        sourceIdentity: SourceFileIdentity?,
        onClose: @escaping (ImageEditorSession) -> Void
    ) {
        self.document = document
        self.sourceIdentity = sourceIdentity
        self.onClose = onClose
        self.window = Self.makeWindow()
        super.init()

        window.delegate = self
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
        window.title = Self.windowTitle(for: document)
        // 元のファイルが置き換わったら、タイトルでもそれと分かるようにする
        document.onSourceReplaced = { [weak self] in
            guard let self else {
                return
            }
            self.window.title = Self.windowTitle(for: self.document)
        }
    }

    /// 元のファイルが置き換わった後は、同じ名前の別の画像を編集していると誤解しないよう印を付ける
    static func windowTitle(for document: AnnotationDocument) -> String {
        let fileName = document.sourceURL.lastPathComponent
        if document.isSourceReplaced {
            return localizedFormat("Edit — %@ (original file changed)", fileName)
        }
        return localizedFormat("Edit — %@", fileName)
    }

    /// 画像の等倍表示に近い大きさにして置く。置き換えなら `previousFrame` の左上にそろえ、
    /// それ以外は `previousFrame` から右下へずらす。`previousFrame` がなければ画面の中央に置く
    func place(previousFrame: CGRect?, isReplacing: Bool) {
        let screen = targetScreen()
        let visibleFrame = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let contentSize = Self.contentSize(
            imageSize: document.metrics.imageSize,
            backingScale: screen?.backingScaleFactor ?? 2,
            visibleFrame: visibleFrame
        )
        let size = window.frameRect(forContentRect: CGRect(origin: .zero, size: contentSize)).size
        let frame = Self.frame(
            size: size,
            previousFrame: previousFrame,
            isReplacing: isReplacing,
            visibleFrame: visibleFrame
        )
        window.setFrame(frame, display: true)
    }

    /// ウィンドウの位置。置き換えなら元の左上、ほかのエディタがあればその右下、なければ中央。
    /// 画面からはみ出す場合は中央に戻す
    static func frame(
        size: CGSize,
        previousFrame: CGRect?,
        isReplacing: Bool,
        visibleFrame: CGRect
    ) -> CGRect {
        let centered = CGRect(
            x: visibleFrame.midX - size.width / 2,
            y: visibleFrame.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
        guard let previousFrame else {
            return centered
        }

        let offset = isReplacing ? .zero : ImageEditorWindowController.cascadeOffset
        let topLeft = CGPoint(x: previousFrame.minX + offset.width, y: previousFrame.maxY - offset.height)

        let frame = CGRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height)
        return visibleFrame.contains(frame) ? frame : centered
    }

    private static func contentSize(imageSize: CGSize, backingScale: CGFloat, visibleFrame: CGRect) -> CGSize {
        let padding = AnnotationCanvasNSView.imagePadding * 2
        let desiredContentSize = CGSize(
            width: imageSize.width / backingScale + padding,
            height: imageSize.height / backingScale + padding + chromeHeight
        )
        let maximumSize = CGSize(
            width: visibleFrame.width * maximumScreenFraction,
            height: visibleFrame.height * maximumScreenFraction
        )
        return CGSize(
            width: min(max(desiredContentSize.width, minimumSize.width), maximumSize.width),
            height: min(max(desiredContentSize.height, minimumSize.height), maximumSize.height)
        )
    }

    func bringToFront() {
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.level = ImageEditorWindowController.windowLevel(appIsActive: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// 注釈入りの画像をクリップボードへコピーする。成功したら true
    @discardableResult
    func copyToClipboard() -> Bool {
        commitTextInput()
        let capturedOriginal = capturedOriginalOnClipboard()
        guard let image = renderedImage(),
              AnnotatedImageExporter.copyToPasteboard(image, dpi: document.sourceDPI) else {
            document.showStatus(localized("Could not copy the image."))
            return false
        }

        forgetFromClipboardHistory(capturedOriginal)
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
        commitTextInput()
        let destinationFolder = document.sourceURL.deletingLastPathComponent()
        do {
            guard let image = renderedImage() else {
                throw AnnotatedImageExportError.renderFailed
            }

            let savedURL: URL
            var sourceChanged = false
            if document.saveMode == .overwriteSource,
               !Self.canOverwriteSource(openedIdentity: sourceIdentity, currentIdentity: .current(of: document.sourceURL)) {
                // 開いたあとに元ファイルが名前の変更・削除・置き換えに遭っていたら、上書きせず別名で保存する
                document.markSourceReplaced()
                sourceChanged = true
            }

            if document.saveMode == .overwriteSource,
               AnnotatedImageExporter.fileFormat(forExtension: document.sourceURL.pathExtension) != nil {
                try AnnotatedImageExporter.overwrite(image, at: document.sourceURL, dpi: document.sourceDPI)
                savedURL = document.sourceURL
                // 上書きでファイルの番号が変わるので、次の上書きに備えて印を取り直す
                sourceIdentity = .current(of: document.sourceURL)
                // 撮影時にコピーした元画像がまだクリップボードにあれば、注釈入りに差し替え、履歴からも外す
                if let count = capturedClipboardChangeCount,
                   NSPasteboard.general.changeCount == count {
                    // 元画像は、まだ外していなければ差し替える前に取っておく（⌘C 済みなら nil）
                    let capturedOriginal = capturedOriginalOnClipboard()
                    if AnnotatedImageExporter.copyToPasteboard(image, dpi: document.sourceDPI) {
                        capturedClipboardChangeCount = NSPasteboard.general.changeCount
                        forgetFromClipboardHistory(capturedOriginal)
                    }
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
            document.showStatus(localizedFormat(
                sourceChanged ? "The original file was changed, so saved as %@" : "Saved as %@",
                savedURL.lastPathComponent
            ))
        } catch {
            showSaveError(error, folderURL: destinationFolder)
        }
    }

    func close() {
        window.performClose(nil)
    }

    /// 開いたときの元ファイルが、今もそのまま残っているときだけ上書きしてよい
    static func canOverwriteSource(
        openedIdentity: SourceFileIdentity?,
        currentIdentity: SourceFileIdentity?
    ) -> Bool {
        guard let openedIdentity, let currentIdentity else {
            return false
        }
        return openedIdentity == currentIdentity
    }

    /// 撮影時にクリップボードへ入れた元画像がまだ載っていれば、そのデータ。
    /// 注釈入りに差し替える前に取っておき、クリップボード履歴から同じ画像を外すのに使う
    private func capturedOriginalOnClipboard() -> Data? {
        let pasteboard = NSPasteboard.general
        guard !hasForgottenCapturedOriginal,
              let count = capturedClipboardChangeCount,
              pasteboard.changeCount == count else {
            return nil
        }
        return pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff)
    }

    /// 塗りつぶして隠したのに、隠す前の撮影画像を履歴から貼れてしまわないよう外す
    private func forgetFromClipboardHistory(_ capturedOriginal: Data?) {
        guard let capturedOriginal else {
            return
        }
        hasForgottenCapturedOriginal = true
        Task {
            await ClipboardHistoryStore.shared.forgetImage(matching: capturedOriginal)
        }
    }

    /// 未コピーの注釈があっても確かめずに閉じる。確認を済ませたあとの置き換えで使う
    func closeWithoutConfirmation() {
        window.close()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // 入力中の文字を確定してから、未コピーの注釈があるか確かめる
        commitTextInput()
        return document.confirmDiscardIfNeeded()
    }

    func windowWillClose(_ notification: Notification) {
        // 閉じたら画像と注釈を手放す
        window.contentView = nil
        window.delegate = nil
        onClose(self)
    }

    /// 文字入力中なら確定する。そのあとも 2 回目の Esc やツールのキーを受けられるよう、キャンバスへフォーカスを戻す
    func commitTextInput() {
        guard let textView = window.firstResponder as? NSTextView,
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

    private func showSaveError(_ error: Error, folderURL: URL) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = localized("Could not save the image.")
        alert.informativeText = localizedFormat("The image could not be saved to %@.", folderURL.path)
            + "\n" + error.localizedDescription
        alert.addButton(withTitle: localized("OK"))
        alert.beginSheetModal(for: window)
    }

    private func renderedImage() -> CGImage? {
        AnnotatedImageExporter.render(
            image: document.image,
            annotations: document.annotations,
            metrics: document.metrics
        )
    }

    private static func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: minimumSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.level = ImageEditorWindowController.windowLevel(appIsActive: NSApp.isActive)
        window.collectionBehavior.insert(.fullScreenAuxiliary)
        window.contentMinSize = minimumSize
        return window
    }

    private func targetScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouseLocation, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }
}

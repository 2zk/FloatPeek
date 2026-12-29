import Foundation

enum FileAction: CaseIterable {
    case open
    /// 一覧でのダブルクリック。編集できる画像は設定に応じてプレビューかエディタで開く
    case doubleClick
    case preview
    case edit
    case copy
    case copyPath
    case revealInFinder
    case moveToTrash
}

struct FileActionError: Equatable {
    let title: String
    let message: String
}

@MainActor
final class FileBrowserViewModel: ObservableObject {
    typealias SelectionDirection = FileSelection.Direction
    typealias SelectionMode = FileSelection.Mode

    enum DisplayState: Equatable {
        case loading
        case noFolderSelected
        case cannotAccessFolder
        case noFiles
        case loaded
    }

    @Published private(set) var folderURL: URL?
    @Published private(set) var files: [FileItem] = []
    @Published private(set) var displayState: DisplayState = .noFolderSelected
    @Published private(set) var sortOption: FileSortOption = .addedAt
    @Published private(set) var isReloading = false
    @Published private(set) var isMovingToTrash = false
    @Published private(set) var fileActionError: FileActionError?
    @Published private var selection = FileSelection()
    /// 保存直後に選択したファイル。一覧をそこまでスクロールさせたら nil に戻す
    @Published private(set) var revealedFileID: FileItem.ID?
    /// 読み込みが終わったら選択するファイル
    private var pendingRevealURL: URL?

    private var fileLoader: FileItemLoader
    private let fileOpener: FileOpening
    private let fileActionManager: FileActionHandling
    private let filePreviewer: FilePreviewing
    private let imageEditor: ImageEditing
    private let imageDoubleClickAction: @MainActor () -> ImageDoubleClickAction
    private let folderMonitor: FolderMonitoring
    private var shouldMonitorFolder = false
    private var isRenamingFile = false
    private var monitoringTask: Task<Void, Never>?
    private var monitoringRevision = 0
    private var reloadTask: Task<Void, Never>?
    private var reloadGeneration = 0
    private var selectionRevision = 0

    init(
        initialFolderURL: URL? = nil,
        fileLoader: FileItemLoader = FileItemLoader(
            displayedFileExtensions: AppPreferences.shared.displayedFileExtensions
        ),
        fileOpener: FileOpening = FileOpener(),
        fileActionManager: FileActionHandling = FileActionManager(),
        filePreviewer: FilePreviewing = QuickLookManager.shared,
        imageEditor: ImageEditing = ImageEditorWindowController.shared,
        imageDoubleClickAction: @escaping @MainActor () -> ImageDoubleClickAction = {
            AppPreferences.shared.imageDoubleClickAction
        },
        folderMonitor: FolderMonitoring = FolderMonitor()
    ) {
        self.fileLoader = fileLoader
        self.fileOpener = fileOpener
        self.fileActionManager = fileActionManager
        self.filePreviewer = filePreviewer
        self.imageEditor = imageEditor
        self.imageDoubleClickAction = imageDoubleClickAction
        self.folderMonitor = folderMonitor
        self.folderURL = initialFolderURL
        reload()
    }

    var selectedFileName: String {
        switch selectedFileIDs.count {
        case 0:
            return localized("None")
        case 1:
            return selectedFile?.fileName ?? selectedFiles.first?.fileName ?? localized("None")
        default:
            return localizedFormat("%d files", selectedFileIDs.count)
        }
    }

    var selectedFile: FileItem? {
        guard let focusedID = selection.focusedID else {
            return nil
        }
        return files.first { $0.id == focusedID }
    }

    var selectedFileIDs: Set<FileItem.ID> {
        selection.selectedIDs
    }

    var selectedFiles: [FileItem] {
        files.filter { selectedFileIDs.contains($0.id) }
    }

    var selectedFileForRenaming: FileItem? {
        guard selectedFileIDs.count == 1 else {
            return nil
        }
        return selectedFile
    }

    var isShowingFileActionError: Bool {
        get { fileActionError != nil }
        set {
            if !newValue {
                fileActionError = nil
            }
        }
    }

    func setFolderURL(_ folderURL: URL?) {
        guard self.folderURL != folderURL else {
            return
        }

        pendingRevealURL = nil
        self.folderURL = folderURL
        reload()

        if shouldMonitorFolder {
            updateMonitoring()
        }
    }

    func startMonitoring() {
        shouldMonitorFolder = true
        updateMonitoring()
    }

    func setDisplayedFileExtensions(_ displayedFileExtensions: Set<String>) {
        guard fileLoader.displayedFileExtensions != displayedFileExtensions else {
            return
        }

        fileLoader.displayedFileExtensions = displayedFileExtensions
        reload()

        if shouldMonitorFolder {
            updateMonitoring()
        }
    }

    func stopMonitoring() {
        shouldMonitorFolder = false
        updateMonitoring()
    }

    func reload() {
        reloadTask?.cancel()
        reloadGeneration += 1
        let generation = reloadGeneration

        guard let folderURL else {
            isReloading = false
            files = []
            selection.clear()
            displayState = .noFolderSelected
            return
        }

        isReloading = true
        if files.isEmpty {
            displayState = .loading
        }

        let fileLoader = fileLoader
        let requestedSortOption = sortOption
        reloadTask = Task { [weak self] in
            do {
                var loadedFiles = try await fileLoader.loadFilesAsync(
                    in: folderURL,
                    sortedBy: requestedSortOption
                )

                guard let self,
                      !Task.isCancelled,
                      generation == self.reloadGeneration,
                      self.folderURL == folderURL else {
                    return
                }

                if self.sortOption != requestedSortOption {
                    loadedFiles.sort(by: self.sortOption)
                }
                self.files = loadedFiles
                self.reconcileSelection()
                self.applyPendingReveal()
                self.displayState = loadedFiles.isEmpty ? .noFiles : .loaded
                self.isReloading = false
            } catch is CancellationError {
                guard let self, generation == self.reloadGeneration else {
                    return
                }
                self.isReloading = false
            } catch {
                guard let self,
                      generation == self.reloadGeneration,
                      self.folderURL == folderURL else {
                    return
                }
                self.clearFilesForLoadFailure()
            }
        }
    }

    func selectFile(_ file: FileItem, mode: SelectionMode = .replace) {
        changeSelection { selection, orderedIDs in
            selection.select(file.id, mode: mode, orderedIDs: orderedIDs)
            return true
        }
    }

    @discardableResult
    func selectAllFiles() -> Bool {
        changeSelection { selection, orderedIDs in
            selection.selectAll(orderedIDs: orderedIDs)
        }
    }

    func setSortOption(_ sortOption: FileSortOption) {
        guard self.sortOption != sortOption else {
            return
        }

        self.sortOption = sortOption
        files.sort(by: sortOption)
        reconcileSelection()
    }

    @discardableResult
    func moveSelection(
        _ direction: SelectionDirection,
        columnCount: Int,
        extendingSelection: Bool = false
    ) -> Bool {
        changeSelection { selection, orderedIDs in
            selection.move(
                direction,
                columnCount: columnCount,
                orderedIDs: orderedIDs,
                extendingSelection: extendingSelection
            )
        }
    }

    /// 右クリックメニューなどから、指定したファイルを起点に操作を実行する
    func performFileAction(_ action: FileAction, for file: FileItem) {
        switch action {
        case .open:
            openFile(file)
        case .doubleClick:
            openByDoubleClick(file)
        case .preview:
            previewFile(file)
        case .edit:
            editImage(file)
        case .copy:
            copyFiles(for: file)
        case .copyPath:
            copyPaths(for: file)
        case .revealInFinder:
            revealInFinder(file)
        case .moveToTrash:
            moveFilesToTrash(for: file)
        }
    }

    func openFile(_ file: FileItem) {
        selectFile(file)
        fileOpener.open(file.url)
    }

    /// 編集できる画像は設定に応じてプレビューかエディタで開き、それ以外は既定のアプリで開く
    func openByDoubleClick(_ file: FileItem) {
        guard file.isEditableImage else {
            openFile(file)
            return
        }

        switch imageDoubleClickAction() {
        case .openInPreview:
            selectFile(file)
            fileOpener.open(file.url, withApplicationBundleIdentifier: FileOpener.previewBundleIdentifier)
        case .editInFloatPeek:
            editImage(file)
        }
    }

    @discardableResult
    func previewFile(_ file: FileItem) -> Bool {
        if !selectedFileIDs.contains(file.id) {
            selectFile(file)
        }
        return filePreviewer.preview(fileURL: file.url)
    }

    /// 指定した画像を注釈エディタで開く
    @discardableResult
    func editImage(_ file: FileItem) -> Bool {
        guard file.isEditableImage else {
            return false
        }

        if !selectedFileIDs.contains(file.id) {
            selectFile(file)
        }

        guard imageEditor.openEditor(for: file.url) else {
            fileActionError = FileActionError(
                title: localized("Could not open the image."),
                message: file.fileName
            )
            return false
        }
        return true
    }

    /// 選択中の1枚の画像を注釈エディタで開く
    @discardableResult
    func editSelectedImage() -> Bool {
        guard selectedFileIDs.count == 1, let selectedFile else {
            return false
        }
        return editImage(selectedFile)
    }

    /// 選択中のファイルなら選択中の全ファイル、そうでなければ指定したファイルだけを対象にする
    func actionURLs(for file: FileItem) -> [URL] {
        actionFiles(for: file).map(\.url)
    }

    @discardableResult
    func copySelectedFiles() -> Bool {
        fileActionManager.copyFiles(selectedFiles.map(\.url))
    }

    @discardableResult
    func copyFiles(for file: FileItem) -> Bool {
        fileActionManager.copyFiles(actionURLs(for: file))
    }

    @discardableResult
    func copyPaths(for file: FileItem) -> Bool {
        fileActionManager.copyPaths(actionURLs(for: file))
    }

    @discardableResult
    func revealInFinder(_ file: FileItem) -> Bool {
        fileActionManager.revealInFinder(actionURLs(for: file))
    }

    @discardableResult
    func moveSelectedFilesToTrash() -> Bool {
        moveToTrash(selectedFiles)
    }

    @discardableResult
    func moveFilesToTrash(for file: FileItem) -> Bool {
        moveToTrash(actionFiles(for: file))
    }

    @discardableResult
    func renameFile(_ file: FileItem, toBaseName baseName: String) async -> Bool {
        guard !isRenamingFile,
              files.contains(where: { $0.id == file.id }) else {
            return false
        }

        let newFileName = file.fileName(withBaseName: baseName)
        let requestedFolderURL = folderURL
        let fileActionManager = fileActionManager

        isRenamingFile = true
        fileActionError = nil

        do {
            let renamedURL = try await fileActionManager.renameFile(
                file.url,
                toFileName: newFileName
            )
            isRenamingFile = false

            guard folderURL == requestedFolderURL,
                  let fileIndex = files.firstIndex(where: { $0.id == file.id }) else {
                return true
            }

            files[fileIndex] = FileItem(
                url: renamedURL,
                addedAt: file.addedAt,
                modifiedAt: file.modifiedAt
            )
            files.sort(by: sortOption)
            // 名前変更の完了を待つ間に利用者が選び直した選択を上書きしない
            selection.replaceID(file.id, with: renamedURL)
            reconcileSelection()
            displayState = .loaded
            reload()
            return true
        } catch {
            isRenamingFile = false
            fileActionError = FileActionError(
                title: localized("Could not Rename File"),
                message: localizedFormat(
                    "%@ could not be renamed.\n%@",
                    file.fileName,
                    renameErrorDescription(error)
                )
            )
            return false
        }
    }

    private func moveToTrash(_ targetFiles: [FileItem]) -> Bool {
        guard !isMovingToTrash else {
            return true
        }

        guard !targetFiles.isEmpty else {
            return false
        }

        let targetIDs = Set(targetFiles.map(\.id))
        let requestedFolderURL = folderURL
        let focusedIDAtRequest = selection.focusedID
        let originalFocusedIndex = focusedIDAtRequest
            .flatMap { focusedID in files.firstIndex(where: { $0.id == focusedID }) }
            ?? files.firstIndex(where: { targetIDs.contains($0.id) })
            ?? 0
        let selectionRevisionAtRequest = selectionRevision
        let fileActionManager = fileActionManager

        isMovingToTrash = true
        fileActionError = nil

        Task { [weak self] in
            do {
                try await fileActionManager.moveToTrash(targetFiles.map(\.url))

                guard let self else {
                    return
                }

                self.isMovingToTrash = false
                guard self.folderURL == requestedFolderURL else {
                    return
                }

                self.removeRecycledFiles(
                    withIDs: targetIDs,
                    originalFocusedIndex: originalFocusedIndex,
                    shouldAdvanceSelection: focusedIDAtRequest.map(targetIDs.contains) == true
                        && self.selectionRevision == selectionRevisionAtRequest
                )
                self.reload()
            } catch {
                guard let self else {
                    return
                }

                self.isMovingToTrash = false
                self.fileActionError = Self.moveToTrashError(
                    for: targetFiles,
                    error: error
                )

                if self.folderURL == requestedFolderURL {
                    self.reload()
                }
            }
        }

        return true
    }

    func dismissFileActionError() {
        fileActionError = nil
    }

    private static func moveToTrashError(
        for targetFiles: [FileItem],
        error: Error
    ) -> FileActionError {
        let message: String
        if targetFiles.count == 1, let targetFile = targetFiles.first {
            message = localizedFormat(
                "%@ could not be moved to the Trash.\n%@",
                targetFile.fileName,
                error.localizedDescription
            )
        } else {
            message = localizedFormat(
                "%d files could not be moved to the Trash.\n%@",
                targetFiles.count,
                error.localizedDescription
            )
        }
        return FileActionError(title: localized("Could not Move to Trash"), message: message)
    }

    private func renameErrorDescription(_ error: Error) -> String {
        switch error as? FileRenameError {
        case .emptyName:
            return localized("A file name is required.")
        case .invalidName:
            return localized("The file name is not valid.")
        case .destinationExists:
            return localized("A file with that name already exists.")
        case nil:
            return error.localizedDescription
        }
    }

    /// 表示中のフォルダに保存したファイルを、読み込み直してから選択する。ほかのフォルダなら何もしない
    func revealFile(at url: URL) {
        // /var と /private/var のような別名の違いで外れないよう、実体のパスで比べる
        guard let folderURL,
              url.deletingLastPathComponent().resolvingSymlinksInPath()
                == folderURL.resolvingSymlinksInPath() else {
            return
        }

        pendingRevealURL = url.resolvingSymlinksInPath()
        reload()
    }

    func clearRevealedFile() {
        revealedFileID = nil
    }

    private func applyPendingReveal() {
        guard let url = pendingRevealURL else {
            return
        }

        // 見つからなくても、次の読み込みで勝手に選ばないよう依頼は消す
        pendingRevealURL = nil
        guard let file = files.first(where: { $0.url.resolvingSymlinksInPath() == url }) else {
            return
        }

        changeSelection { selection, orderedIDs in
            selection.select(file.id, mode: .replace, orderedIDs: orderedIDs)
            return true
        }
        revealedFileID = file.id
    }

    private func reconcileSelection() {
        selection.reconcile(orderedIDs: files.map(\.id))
    }

    /// 利用者の操作による選択変更を反映し、変更があれば選択の世代を進める。
    /// ゴミ箱移動後に選択を自動で進めてよいかの判定に世代を使う。
    @discardableResult
    private func changeSelection(
        _ change: (inout FileSelection, _ orderedIDs: [FileItem.ID]) -> Bool
    ) -> Bool {
        let didChange = change(&selection, files.map(\.id))
        if didChange {
            selectionRevision += 1
        }
        return didChange
    }

    private func clearFilesForLoadFailure() {
        files = []
        selection.clear()
        displayState = .cannotAccessFolder
        isReloading = false
    }

    /// 監視の開始・停止を要求した順に1つずつ適用する。
    /// 並行して実行すると、古い停止が新しい開始を追い越し、表示中なのに監視が止まることがある
    private func updateMonitoring() {
        monitoringRevision += 1
        let revision = monitoringRevision
        let previousTask = monitoringTask

        monitoringTask = Task { [weak self] in
            await previousTask?.value
            await self?.applyMonitoringState(revision: revision)
        }
    }

    /// 実行時点の最新の状態に監視を合わせる。より新しい要求があれば、その適用に任せる
    private func applyMonitoringState(revision: Int) async {
        guard revision == monitoringRevision else {
            return
        }

        let folderMonitor = folderMonitor
        await folderMonitor.stopMonitoring()

        guard revision == monitoringRevision,
              shouldMonitorFolder,
              let folderURL else {
            return
        }

        let didStartMonitoring = await folderMonitor.startMonitoring(
            folderURL: folderURL,
            displayedFileExtensions: fileLoader.displayedFileExtensions
        ) { [weak self] in
            Task { @MainActor [weak self] in
                self?.reload()
            }
        }

        // 一覧の読込から監視開始までの間に起きた変更を取りこぼさないよう、開始後に読み直す
        if didStartMonitoring, revision == monitoringRevision {
            reload()
        }
    }

    private func actionFiles(for file: FileItem) -> [FileItem] {
        guard selectedFileIDs.contains(file.id) else {
            return [file]
        }

        return selectedFiles
    }

    private func removeRecycledFiles(
        withIDs recycledIDs: Set<FileItem.ID>,
        originalFocusedIndex: Int,
        shouldAdvanceSelection: Bool
    ) {
        files.removeAll { recycledIDs.contains($0.id) }

        changeSelection { selection, orderedIDs in
            if !shouldAdvanceSelection {
                selection.reconcile(orderedIDs: orderedIDs)
            } else if orderedIDs.isEmpty {
                selection.clear()
            } else {
                let nextIndex = min(originalFocusedIndex, orderedIDs.count - 1)
                selection.select(orderedIDs[nextIndex], mode: .replace, orderedIDs: orderedIDs)
            }
            return true
        }
        displayState = files.isEmpty ? .noFiles : .loaded
    }

}

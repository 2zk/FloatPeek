import Combine
import Foundation

/// スニペットの編集ウィンドウの選択と操作。変更はすぐ SnippetStore へ保存する
@MainActor
final class SnippetEditorViewModel: ObservableObject {
    @Published var selection: SnippetSelection?
    /// 読み込み・書き出しの結果やエラー
    @Published private(set) var message: String?
    @Published private(set) var isErrorMessage = false

    let store: SnippetStore
    private var cancellables: Set<AnyCancellable> = []

    init(store: SnippetStore = .shared) {
        self.store = store
        // 編集ウィンドウの中身はストアの内容なので、ストアが変わったら描き直す
        store.objectWillChange
            .sink { [weak self] in
                MainActor.assumeIsolated {
                    self?.objectWillChange.send()
                }
            }
            .store(in: &cancellables)
    }

    var folders: [SnippetFolder] {
        store.folders
    }

    var selectedFolder: SnippetFolder? {
        guard case .folder(let id) = selection else {
            return nil
        }
        return store.folder(id: id)
    }

    var selectedSnippet: Snippet? {
        guard case .snippet(let id, let folderID) = selection else {
            return nil
        }
        return store.snippet(id: id, folderID: folderID)
    }

    var canMoveUp: Bool {
        canMove(by: -1)
    }

    var canMoveDown: Bool {
        canMove(by: 1)
    }

    // MARK: - 追加・削除・並べ替え

    func addFolder() {
        let folder = store.addFolder(title: localized("New Folder"))
        selection = .folder(folder.id)
    }

    /// 選んでいるフォルダ（スニペットを選んでいればそのフォルダ）の最後に足す。フォルダがなければ作る
    func addSnippet() {
        let folderID = selection?.folderID ?? store.folders.last?.id ?? store.addFolder(title: localized("New Folder")).id
        guard let snippet = store.addSnippet(title: localized("New Snippet"), to: folderID) else {
            return
        }
        selection = .snippet(snippet.id, folderID: folderID)
    }

    /// 選んでいるものを消し、同じ階層の隣を選ぶ
    func deleteSelection() {
        guard let selection else {
            return
        }
        let next = neighbor(of: selection)
        store.remove(selection)
        self.selection = next
    }

    func moveSelection(by offset: Int) {
        guard let selection else {
            return
        }
        store.move(selection, by: offset)
    }

    /// 選んでいるスニペットを別のフォルダの最後へ移す
    func moveSelectedSnippet(to folderID: SnippetFolder.ID) {
        guard case .snippet(let id, let currentFolderID) = selection, folderID != currentFolderID else {
            return
        }
        store.moveSnippet(id, from: currentFolderID, to: folderID)
        selection = .snippet(id, folderID: folderID)
    }

    // MARK: - 編集

    func setFolderTitle(_ title: String) {
        guard case .folder(let id) = selection else {
            return
        }
        store.updateFolder(id) { $0.title = title }
    }

    func setFolderEnabled(_ isEnabled: Bool) {
        guard case .folder(let id) = selection else {
            return
        }
        store.updateFolder(id) { $0.isEnabled = isEnabled }
    }

    func setSnippetTitle(_ title: String) {
        guard case .snippet(let id, let folderID) = selection else {
            return
        }
        store.updateSnippet(id, in: folderID) { $0.title = title }
    }

    func setSnippetContent(_ content: String) {
        guard case .snippet(let id, let folderID) = selection else {
            return
        }
        store.updateSnippet(id, in: folderID) { $0.content = content }
    }

    func setSnippetEnabled(_ isEnabled: Bool) {
        guard case .snippet(let id, let folderID) = selection else {
            return
        }
        store.updateSnippet(id, in: folderID) { $0.isEnabled = isEnabled }
    }

    // MARK: - 読み込み・書き出し

    func importClipyXML(from data: Data) {
        do {
            let count = try store.importClipyXML(data)
            showMessage(localizedFormat("Imported %d folders.", count), isError: false)
        } catch {
            showMessage(
                localized("This file is not a snippet file exported from Clipy or FloatPeek."),
                isError: true
            )
        }
    }

    func importFailedToRead() {
        showMessage(localized("Could not read the file."), isError: true)
    }

    func exportedData() -> Data {
        store.exportClipyXML()
    }

    func exportFinished(succeeded: Bool) {
        showMessage(
            succeeded ? localized("Exported the snippets.") : localized("Could not save the file."),
            isError: !succeeded
        )
    }

    func clearMessage() {
        message = nil
    }

    // MARK: - Private

    private func showMessage(_ message: String, isError: Bool) {
        self.message = message
        isErrorMessage = isError
    }

    private func canMove(by offset: Int) -> Bool {
        switch selection {
        case .folder(let id):
            guard let index = store.folders.firstIndex(where: { $0.id == id }) else {
                return false
            }
            return store.folders.indices.contains(index + offset)
        case .snippet(let id, let folderID):
            guard let snippets = store.folder(id: folderID)?.snippets,
                  let index = snippets.firstIndex(where: { $0.id == id }) else {
                return false
            }
            return snippets.indices.contains(index + offset)
        case nil:
            return false
        }
    }

    /// 消したあとに選ぶもの。同じ階層の次、なければ前。スニペットが最後の1つならフォルダ
    private func neighbor(of selection: SnippetSelection) -> SnippetSelection? {
        switch selection {
        case .folder(let id):
            let folders = store.folders
            guard let index = folders.firstIndex(where: { $0.id == id }) else {
                return nil
            }
            let remaining = folders.filter { $0.id != id }
            guard !remaining.isEmpty else {
                return nil
            }
            return .folder(remaining[min(index, remaining.count - 1)].id)
        case .snippet(let id, let folderID):
            guard let snippets = store.folder(id: folderID)?.snippets,
                  let index = snippets.firstIndex(where: { $0.id == id }) else {
                return nil
            }
            let remaining = snippets.filter { $0.id != id }
            guard !remaining.isEmpty else {
                return .folder(folderID)
            }
            return .snippet(remaining[min(index, remaining.count - 1)].id, folderID: folderID)
        }
    }
}

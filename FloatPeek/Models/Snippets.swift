import Foundation

/// 定型文。履歴のポップアップの「スニペット」タブから貼り付ける
struct Snippet: Codable, Equatable, Identifiable {
    var id = UUID()
    var title: String
    var content: String
    /// オフならポップアップに出さない
    var isEnabled = true

    /// 一覧に出す名前。名前が空なら本文の先頭を使う
    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        return TextClip(id: id, text: content, copiedAt: Date()).preview(maximumLength: 80)
    }
}

/// スニペットをまとめるフォルダ。フォルダの中にフォルダは作らない（Clipy と同じ）
struct SnippetFolder: Codable, Equatable, Identifiable {
    var id = UUID()
    var title: String
    var isEnabled = true
    var snippets: [Snippet] = []

    @MainActor
    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? localized("Untitled Folder") : trimmed
    }

    /// ポップアップに出すスニペット
    var enabledSnippets: [Snippet] {
        snippets.filter(\.isEnabled)
    }
}

/// 編集ウィンドウで選んでいるもの
enum SnippetSelection: Hashable {
    case folder(SnippetFolder.ID)
    case snippet(Snippet.ID, folderID: SnippetFolder.ID)

    var folderID: SnippetFolder.ID {
        switch self {
        case .folder(let id):
            return id
        case .snippet(_, let folderID):
            return folderID
        }
    }
}

/// スニペットの保存先。`snippets.json` に全体を保存する
@MainActor
final class SnippetStore: ObservableObject {
    static let shared = SnippetStore(fileURL: SnippetStore.defaultFileURL)

    nonisolated static var defaultFileURL: URL {
        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
        // Debug 構成はバンドル ID を分けているので、配布版と混ざらないよう分ける
        let isDebugBuild = Bundle.main.bundleIdentifier?.hasSuffix(".debug") == true
        return applicationSupport
            .appendingPathComponent(isDebugBuild ? "FloatPeek Debug" : "FloatPeek", isDirectory: true)
            .appendingPathComponent("Snippets", isDirectory: true)
            .appendingPathComponent("snippets.json")
    }

    @Published private(set) var folders: [SnippetFolder] = []

    private let fileURL: URL

    init(fileURL: URL) {
        self.fileURL = fileURL
        load()
    }

    /// ポップアップに出すフォルダ（オフのフォルダと、有効なスニペットがないフォルダは除く）
    var enabledFolders: [SnippetFolder] {
        folders.filter { $0.isEnabled && !$0.enabledSnippets.isEmpty }
    }

    /// ポップアップに出すスニペットの数
    var enabledSnippetCount: Int {
        enabledFolders.reduce(0) { $0 + $1.enabledSnippets.count }
    }

    func folder(id: SnippetFolder.ID) -> SnippetFolder? {
        folders.first { $0.id == id }
    }

    func snippet(id: Snippet.ID, folderID: SnippetFolder.ID) -> Snippet? {
        folder(id: folderID)?.snippets.first { $0.id == id }
    }

    // MARK: - 編集

    @discardableResult
    func addFolder(title: String) -> SnippetFolder {
        let folder = SnippetFolder(title: title)
        folders.append(folder)
        save()
        return folder
    }

    /// フォルダの最後に足す。フォルダがなければ nil
    @discardableResult
    func addSnippet(title: String, content: String = "", to folderID: SnippetFolder.ID) -> Snippet? {
        guard let index = folderIndex(folderID) else {
            return nil
        }
        let snippet = Snippet(title: title, content: content)
        folders[index].snippets.append(snippet)
        save()
        return snippet
    }

    func updateFolder(_ id: SnippetFolder.ID, _ change: (inout SnippetFolder) -> Void) {
        guard let index = folderIndex(id) else {
            return
        }
        var folder = folders[index]
        change(&folder)
        // ID と中身は、この操作では変えない
        folder.id = id
        folder.snippets = folders[index].snippets
        guard folder != folders[index] else {
            return
        }
        folders[index] = folder
        save()
    }

    func updateSnippet(_ id: Snippet.ID, in folderID: SnippetFolder.ID, _ change: (inout Snippet) -> Void) {
        guard let folderIndex = folderIndex(folderID),
              let index = folders[folderIndex].snippets.firstIndex(where: { $0.id == id }) else {
            return
        }
        var snippet = folders[folderIndex].snippets[index]
        change(&snippet)
        snippet.id = id
        guard snippet != folders[folderIndex].snippets[index] else {
            return
        }
        folders[folderIndex].snippets[index] = snippet
        save()
    }

    func remove(_ selection: SnippetSelection) {
        switch selection {
        case .folder(let id):
            folders.removeAll { $0.id == id }
        case .snippet(let id, let folderID):
            guard let index = folderIndex(folderID) else {
                return
            }
            folders[index].snippets.removeAll { $0.id == id }
        }
        save()
    }

    /// 同じ階層の中で1つ上（offset -1）か下（+1）へ動かす。動かせたら true
    @discardableResult
    func move(_ selection: SnippetSelection, by offset: Int) -> Bool {
        switch selection {
        case .folder(let id):
            guard let index = folderIndex(id),
                  folders.indices.contains(index + offset) else {
                return false
            }
            folders.swapAt(index, index + offset)
        case .snippet(let id, let folderID):
            guard let folderIndex = folderIndex(folderID),
                  let index = folders[folderIndex].snippets.firstIndex(where: { $0.id == id }),
                  folders[folderIndex].snippets.indices.contains(index + offset) else {
                return false
            }
            folders[folderIndex].snippets.swapAt(index, index + offset)
        }
        save()
        return true
    }

    /// スニペットを別のフォルダの最後へ移す
    func moveSnippet(_ id: Snippet.ID, from folderID: SnippetFolder.ID, to targetFolderID: SnippetFolder.ID) {
        guard folderID != targetFolderID,
              let sourceIndex = folderIndex(folderID),
              let targetIndex = folderIndex(targetFolderID),
              let index = folders[sourceIndex].snippets.firstIndex(where: { $0.id == id }) else {
            return
        }
        let snippet = folders[sourceIndex].snippets.remove(at: index)
        folders[targetIndex].snippets.append(snippet)
        save()
    }

    // MARK: - Clipy 形式の読み込みと書き出し

    /// Clipy の XML を読み、フォルダを最後に足す。足したフォルダの数を返す
    @discardableResult
    func importClipyXML(_ data: Data) throws -> Int {
        let imported = try ClipySnippetXML.folders(from: data)
        folders += imported
        save()
        return imported.count
    }

    /// すべてのフォルダを Clipy の XML で書き出す。オン・オフは Clipy の形式にないので書き出さない
    func exportClipyXML() -> Data {
        ClipySnippetXML.data(for: folders)
    }

    // MARK: - 保存・読み込み

    private func folderIndex(_ id: SnippetFolder.ID) -> Int? {
        folders.firstIndex { $0.id == id }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else {
            return
        }
        do {
            folders = try JSONDecoder().decode([SnippetFolder].self, from: data)
        } catch {
            // 壊れたファイルを空の一覧で上書きしないよう、別名で残す
            NSLog("FloatPeek: failed to read snippets. %@", error.localizedDescription)
            let backupURL = fileURL.deletingPathExtension().appendingPathExtension("broken.json")
            try? FileManager.default.removeItem(at: backupURL)
            try? FileManager.default.moveItem(at: fileURL, to: backupURL)
        }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            try encoder.encode(folders).write(to: fileURL, options: .atomic)
        } catch {
            NSLog("FloatPeek: failed to save snippets. %@", error.localizedDescription)
        }
    }
}

/// Clipy の「スニペットを書き出す」と同じ XML。
/// `<folders><folder><title/><snippets><snippet><title/><content/></snippet></snippets></folder></folders>`
enum ClipySnippetXML {
    /// 知らせる文言は、呼び出し側が表示中の言語で出す
    enum ImportError: Error, Equatable {
        case notClipySnippets
    }

    static func folders(from data: Data) throws -> [SnippetFolder] {
        let document: XMLDocument
        do {
            // 外部の DTD や実体は読まない
            document = try XMLDocument(data: data, options: [.nodePreserveWhitespace, .nodeLoadExternalEntitiesNever])
        } catch {
            throw ImportError.notClipySnippets
        }
        guard let root = document.rootElement(), root.name == "folders" else {
            throw ImportError.notClipySnippets
        }

        return root.elements(forName: "folder").map { folderElement in
            let snippets = folderElement.elements(forName: "snippets")
                .flatMap { $0.elements(forName: "snippet") }
                .map { snippetElement in
                    Snippet(
                        title: text(of: "title", in: snippetElement),
                        content: text(of: "content", in: snippetElement)
                    )
                }
            return SnippetFolder(title: text(of: "title", in: folderElement), snippets: snippets)
        }
    }

    static func data(for folders: [SnippetFolder]) -> Data {
        let root = XMLElement(name: "folders")
        for folder in folders {
            let folderElement = XMLElement(name: "folder")
            folderElement.addChild(XMLElement(name: "title", stringValue: folder.title))
            let snippetsElement = XMLElement(name: "snippets")
            for snippet in folder.snippets {
                let snippetElement = XMLElement(name: "snippet")
                snippetElement.addChild(XMLElement(name: "title", stringValue: snippet.title))
                snippetElement.addChild(XMLElement(name: "content", stringValue: snippet.content))
                snippetsElement.addChild(snippetElement)
            }
            folderElement.addChild(snippetsElement)
            root.addChild(folderElement)
        }
        let document = XMLDocument(rootElement: root)
        document.version = "1.0"
        document.characterEncoding = "UTF-8"
        return document.xmlData(options: [.nodePrettyPrint])
    }

    private static func text(of name: String, in element: XMLElement) -> String {
        element.elements(forName: name).first?.stringValue ?? ""
    }
}

import AppKit
import Carbon
import Combine

/// 履歴ポップアップで扱うキー
enum ClipboardHistoryKey: Equatable {
    case up
    case down
    /// ← 。フォルダを閉じる。閉じるものがなければ前のタブへ
    case left
    /// → 。フォルダを開く。開くものがなければ次のタブへ
    case right
    /// テキストと画像のタブを切り替える
    case switchKind(forward: Bool)
    case choose
    /// 押した数字（0〜9）。どの項目に当たるかは設定で決まる
    case number(Int)
    case delete
    case close
    /// 押し続けたときの 2 回目以降の決定・削除・閉じる。パネルの中で止めて何もしない
    case ignoredRepeat

    /// 押し続けて繰り返すと危ないキー。Return の長押しで「履歴を消去」の確認を素通りしないようにする
    var ignoresRepeat: Bool {
        switch self {
        case .choose, .number, .delete, .close:
            return true
        case .up, .down, .left, .right, .switchKind, .ignoredRepeat:
            return false
        }
    }

    /// 文字入力は扱わない（将来の検索用に空けておく）
    static func key(for event: NSEvent) -> ClipboardHistoryKey? {
        guard let key = key(keyCode: Int(event.keyCode), modifierFlags: event.modifierFlags) else {
            return nil
        }
        return event.isARepeat && key.ignoresRepeat ? .ignoredRepeat : key
    }

    private static func key(keyCode: Int, modifierFlags: NSEvent.ModifierFlags) -> ClipboardHistoryKey? {
        let modifiers = modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])

        switch keyCode {
        case kVK_UpArrow where modifiers.isEmpty:
            return .up
        case kVK_DownArrow where modifiers.isEmpty:
            return .down
        case kVK_LeftArrow where modifiers.isEmpty:
            return .left
        case kVK_RightArrow where modifiers.isEmpty:
            return .right
        case kVK_Tab where modifiers.isEmpty:
            return .switchKind(forward: true)
        case kVK_Tab where modifiers == .shift:
            return .switchKind(forward: false)
        case kVK_Return where modifiers.isEmpty, kVK_ANSI_KeypadEnter where modifiers.isEmpty:
            return .choose
        case kVK_Escape:
            return .close
        case kVK_ANSI_W where modifiers == .command:
            return .close
        case kVK_Delete where modifiers == .command, kVK_ForwardDelete where modifiers.isEmpty:
            return .delete
        default:
            break
        }

        guard modifiers.isEmpty,
              let number = numberKeyCodes.firstIndex(of: keyCode) else {
            return nil
        }
        return .number(number)
    }

    /// 添字がその数字になるよう 0 から並べる
    private static let numberKeyCodes = [
        kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4,
        kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9
    ]
}

/// 一覧の1行。最上位の項目、フォルダ、フォルダの中の項目、「履歴を消去」がある
enum ClipboardHistoryRow: Equatable, Identifiable {
    /// index は履歴全体での位置（0 始まり）。番号と数字キーはこれで決まる
    case item(ClipboardHistoryItem, index: Int, isInFolder: Bool)
    /// range は中に入る履歴の位置
    case folder(range: Range<Int>, isExpanded: Bool)
    case clearHistory

    var id: String {
        switch self {
        case .item(let item, _, _):
            return item.id.uuidString
        case .folder(let range, _):
            return "folder-\(range.lowerBound)"
        case .clearHistory:
            return "clear-history"
        }
    }

    /// 最上位の項目のあとに、残りを folderSize 件ずつのフォルダにまとめて並べる。開いたフォルダは中身も並べる
    static func rows(
        for items: [ClipboardHistoryItem],
        inlineCount: Int,
        folderSize: Int,
        expandedFolderStarts: Set<Int>,
        includesClearHistory: Bool
    ) -> [ClipboardHistoryRow] {
        let inlineCount = min(max(inlineCount, 0), items.count)
        let folderSize = max(folderSize, 1)
        var rows = items.prefix(inlineCount).enumerated().map { index, item in
            ClipboardHistoryRow.item(item, index: index, isInFolder: false)
        }

        for start in stride(from: inlineCount, to: items.count, by: folderSize) {
            let range = start..<min(start + folderSize, items.count)
            let isExpanded = expandedFolderStarts.contains(start)
            rows.append(.folder(range: range, isExpanded: isExpanded))
            if isExpanded {
                rows += range.map { .item(items[$0], index: $0, isInFolder: true) }
            }
        }

        if includesClearHistory, !items.isEmpty {
            rows.append(.clearHistory)
        }
        return rows
    }
}

/// 履歴ポップアップの表示中のタブ、行、選択
@MainActor
final class ClipboardHistoryViewModel: ObservableObject {
    @Published var kind: ClipboardHistoryKind {
        didSet {
            guard kind != oldValue else {
                return
            }
            expandedFolderStarts = []
            isConfirmingClear = false
            selectedIndex = rows.isEmpty ? nil : 0
            AppSettings.saveClipboardHistoryLastKind(kind, to: userDefaults)
        }
    }
    /// 選んでいる行。開いたときに何も選ばない設定なら nil
    @Published var selectedIndex: Int?
    /// 開いているフォルダ（中の最初の項目の位置）
    @Published private(set) var expandedFolderStarts: Set<Int> = []
    /// 「履歴を消去」の確認を出しているか
    @Published private(set) var isConfirmingClear = false
    /// 表示の設定。開くたびに保存済みの値を入れ直す
    @Published var options: ClipboardHistoryOptions {
        didSet {
            clampSelection()
        }
    }

    let store: ClipboardHistoryStore
    /// 選んだ項目を貼り付ける。閉じる処理も呼び出し側で行う
    var onChoose: @MainActor (ClipboardHistoryItem) -> Void = { _ in }
    var onClose: @MainActor () -> Void = {}

    private let userDefaults: PreferencesStoring
    private var cancellables: Set<AnyCancellable> = []
    /// 履歴が変わる直前に選んでいた行。変わったあとで同じ行を選び直すのに使う
    private var selectionIDBeforeStoreChange: String?
    /// 開いたときやキーで選んだときのマウスの位置。ここから動くまではホバーで選択を移さない
    private var mouseLocationAtKeyboardSelection: CGPoint?
    private let currentMouseLocation: @MainActor () -> CGPoint

    init(
        store: ClipboardHistoryStore = .shared,
        userDefaults: PreferencesStoring = AppEnvironment.preferences,
        options: ClipboardHistoryOptions = ClipboardHistoryOptions(),
        currentMouseLocation: @escaping @MainActor () -> CGPoint = { NSEvent.mouseLocation }
    ) {
        self.store = store
        self.currentMouseLocation = currentMouseLocation
        self.userDefaults = userDefaults
        self.options = options
        kind = AppSettings.loadClipboardHistoryLastKind(from: userDefaults)

        // 表示中に遅れて届いたコピーなどで並びが変わっても、選んでいた項目を選び続ける。
        // objectWillChange は変わる前に届くので、ここで覚えておき、変わったあとで探し直す
        store.objectWillChange
            .sink { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.selectionIDBeforeStoreChange == nil else {
                        return
                    }
                    self.selectionIDBeforeStoreChange = self.selectedRow?.id
                }
            }
            .store(in: &cancellables)
        store.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] in
                MainActor.assumeIsolated {
                    self?.restoreSelectionAfterStoreChange()
                }
            }
            .store(in: &cancellables)
    }

    var items: [ClipboardHistoryItem] {
        switch kind {
        case .text:
            return store.textClips.map(ClipboardHistoryItem.text)
        case .image:
            return store.imageClips.map(ClipboardHistoryItem.image)
        }
    }

    var rows: [ClipboardHistoryRow] {
        ClipboardHistoryRow.rows(
            for: items,
            inlineCount: options.inlineItemCount,
            folderSize: options.folderItemCount,
            expandedFolderStarts: expandedFolderStarts,
            includesClearHistory: options.showsClearHistoryItem
        )
    }

    var selectedRow: ClipboardHistoryRow? {
        let rows = rows
        guard let selectedIndex, rows.indices.contains(selectedIndex) else {
            return nil
        }
        return rows[selectedIndex]
    }

    var selectedItem: ClipboardHistoryItem? {
        if case .item(let item, _, _) = selectedRow {
            return item
        }
        return nil
    }

    /// 開くたびにフォルダを閉じ、設定に合わせて先頭を選ぶか何も選ばないかにする
    func prepareForDisplay() {
        // パネルがカーソルの下に開いても、マウスを動かすまでは選択を移さない
        mouseLocationAtKeyboardSelection = currentMouseLocation()
        expandedFolderStarts = []
        isConfirmingClear = false
        selectedIndex = options.selectsFirstItemOnOpen && !rows.isEmpty ? 0 : nil
    }

    func select(_ row: ClipboardHistoryRow) {
        if let index = rows.firstIndex(of: row) {
            selectedIndex = index
        }
    }

    /// クリックした行を実行する
    func activate(_ row: ClipboardHistoryRow) {
        select(row)
        switch row {
        case .item(let item, _, _):
            onChoose(item)
        case .folder(let range, _):
            toggleFolder(startingAt: range.lowerBound)
        case .clearHistory:
            requestClear()
        }
    }

    func toggleFolder(startingAt start: Int) {
        setFolder(startingAt: start, isExpanded: !expandedFolderStarts.contains(start))
    }

    /// 確認を出す設定なら確認を出し、そうでなければすぐ消して閉じる
    func requestClear() {
        if options.confirmsBeforeClearing {
            isConfirmingClear = true
        } else {
            clearHistory()
        }
    }

    func cancelClear() {
        isConfirmingClear = false
    }

    /// テキストと画像の両方を消して閉じる
    func clearHistory() {
        isConfirmingClear = false
        store.removeAll()
        expandedFolderStarts = []
        selectedIndex = nil
        onClose()
    }

    @discardableResult
    func handle(_ key: ClipboardHistoryKey) -> Bool {
        // キーで選んだ後は、マウスが動くまでホバーで選択を移さない
        mouseLocationAtKeyboardSelection = currentMouseLocation()
        if isConfirmingClear {
            handleWhileConfirmingClear(key)
            return true
        }

        let rows = rows
        switch key {
        case .up:
            guard !rows.isEmpty else {
                break
            }
            // 何も選んでいなければ一番下の項目へ（Clipy のメニューと同じ）。
            // 「履歴を消去」は選ばず、↑ と Return だけで全消去にならないようにする
            selectedIndex = selectedIndex.map { max($0 - 1, 0) } ?? Self.lastIndexAvoidingClearHistory(in: rows)
        case .down:
            guard !rows.isEmpty else {
                break
            }
            selectedIndex = selectedIndex.map { min($0 + 1, rows.count - 1) } ?? 0
        case .left:
            handleLeft()
        case .right:
            if case .folder(let range, false) = selectedRow {
                setFolder(startingAt: range.lowerBound, isExpanded: true)
            } else {
                switchKind(forward: true)
            }
        case .switchKind(let forward):
            switchKind(forward: forward)
        case .choose:
            if let selectedRow {
                activate(selectedRow)
            }
        case .number(let digit):
            let items = items
            guard let index = options.itemIndex(forNumberKey: digit),
                  items.indices.contains(index) else {
                // 数字キーを使わない設定でも、パネルの外へは渡さない
                return true
            }
            onChoose(items[index])
        case .delete:
            guard let selectedItem else {
                return true
            }
            store.remove(selectedItem)
            clampSelection()
            // 最後の項目を消して選択が「履歴を消去」へずれたら、1つ上の項目を選ぶ
            avoidSelectingClearHistoryWhenItemsRemain()
        case .close:
            onClose()
        case .ignoredRepeat:
            break
        }
        return true
    }

    /// マウスが動いてカーソルの下に来た行を選ぶ。キー操作でスクロールして行がカーソルの下へ来ただけなら選ばない
    func hover(_ row: ClipboardHistoryRow, mouseLocation: CGPoint) {
        if let mouseLocationAtKeyboardSelection {
            guard mouseLocation != mouseLocationAtKeyboardSelection else {
                return
            }
            self.mouseLocationAtKeyboardSelection = nil
        }
        select(row)
    }

    // MARK: - Private

    /// 一番下の行。最後が「履歴を消去」で、その上に行があれば 1 つ上を選ぶ
    private static func lastIndexAvoidingClearHistory(in rows: [ClipboardHistoryRow]) -> Int {
        let lastIndex = rows.count - 1
        if case .clearHistory = rows[lastIndex], lastIndex > 0 {
            return lastIndex - 1
        }
        return lastIndex
    }

    private func handleWhileConfirmingClear(_ key: ClipboardHistoryKey) {
        switch key {
        case .choose:
            clearHistory()
        case .close:
            cancelClear()
        default:
            break
        }
    }

    /// 開いたフォルダかその中の項目を選んでいればフォルダを閉じ、そうでなければ前のタブへ
    private func handleLeft() {
        switch selectedRow {
        case .folder(let range, true):
            setFolder(startingAt: range.lowerBound, isExpanded: false)
        case .item(_, let index, true):
            let start = folderStart(containing: index)
            setFolder(startingAt: start, isExpanded: false)
        default:
            switchKind(forward: false)
        }
    }

    private func switchKind(forward: Bool) {
        let kinds = ClipboardHistoryKind.allCases
        let index = kinds.firstIndex(of: kind) ?? 0
        kind = kinds[(index + (forward ? 1 : kinds.count - 1)) % kinds.count]
    }

    /// フォルダを開閉する。閉じたときに中の項目を選んでいたら、フォルダの行を選び直す
    private func setFolder(startingAt start: Int, isExpanded: Bool) {
        if isExpanded {
            expandedFolderStarts.insert(start)
        } else {
            expandedFolderStarts.remove(start)
        }
        if let index = rows.firstIndex(where: {
            if case .folder(let range, _) = $0 {
                return range.lowerBound == start
            }
            return false
        }) {
            selectedIndex = index
        }
    }

    private func folderStart(containing index: Int) -> Int {
        let inlineCount = max(options.inlineItemCount, 0)
        let folderSize = max(options.folderItemCount, 1)
        return inlineCount + (index - inlineCount) / folderSize * folderSize
    }

    /// 覚えておいた行がまだあればそれを選ぶ。なければ（削除やフォルダへの移動）位置を範囲内に収める
    private func restoreSelectionAfterStoreChange() {
        let previousID = selectionIDBeforeStoreChange
        selectionIDBeforeStoreChange = nil
        if let previousID, let index = rows.firstIndex(where: { $0.id == previousID }) {
            selectedIndex = index
            return
        }
        clampSelection()
        avoidSelectingClearHistoryWhenItemsRemain()
    }

    /// 項目が残っているのに、選択が末尾の「履歴を消去」へずれたら、1つ上の行を選ぶ
    private func avoidSelectingClearHistoryWhenItemsRemain() {
        if case .clearHistory = selectedRow, let selectedIndex {
            self.selectedIndex = selectedIndex > 0 ? selectedIndex - 1 : nil
        }
    }

    private func clampSelection() {
        let count = rows.count
        guard let selectedIndex else {
            return
        }
        self.selectedIndex = count == 0 ? nil : min(selectedIndex, count - 1)
    }
}

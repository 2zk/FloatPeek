import AppKit
import Carbon
import Combine

/// 履歴ポップアップで扱うキー
enum ClipboardHistoryKey: Equatable {
    case up
    case down
    /// テキストと画像のタブを切り替える
    case switchKind(forward: Bool)
    case choose
    /// 1〜9 の番号の項目を貼り付ける
    case number(Int)
    case delete
    case close

    /// 文字入力は扱わない（将来の検索用に空けておく）
    static func key(for event: NSEvent) -> ClipboardHistoryKey? {
        let modifiers = event.modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])

        switch Int(event.keyCode) {
        case kVK_UpArrow where modifiers.isEmpty:
            return .up
        case kVK_DownArrow where modifiers.isEmpty:
            return .down
        case kVK_LeftArrow where modifiers.isEmpty:
            return .switchKind(forward: false)
        case kVK_RightArrow where modifiers.isEmpty:
            return .switchKind(forward: true)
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
              let number = numberKeyCodes.firstIndex(of: Int(event.keyCode)) else {
            return nil
        }
        return .number(number + 1)
    }

    private static let numberKeyCodes = [
        kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
        kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9
    ]
}

/// 履歴ポップアップの表示中のタブと選択
@MainActor
final class ClipboardHistoryViewModel: ObservableObject {
    @Published var kind: ClipboardHistoryKind {
        didSet {
            guard kind != oldValue else {
                return
            }
            selectedIndex = 0
            AppSettings.saveClipboardHistoryLastKind(kind, to: userDefaults)
        }
    }
    @Published var selectedIndex = 0

    let store: ClipboardHistoryStore
    /// 選んだ項目を貼り付ける。閉じる処理も呼び出し側で行う
    var onChoose: @MainActor (ClipboardHistoryItem) -> Void = { _ in }
    var onClose: @MainActor () -> Void = {}

    private let userDefaults: PreferencesStoring
    private var cancellables: Set<AnyCancellable> = []

    init(store: ClipboardHistoryStore = .shared, userDefaults: PreferencesStoring = AppEnvironment.preferences) {
        self.store = store
        self.userDefaults = userDefaults
        kind = AppSettings.loadClipboardHistoryLastKind(from: userDefaults)

        // 削除などで項目が減ったら、選択を範囲内に戻す
        store.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] in
                MainActor.assumeIsolated {
                    self?.clampSelection()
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

    var selectedItem: ClipboardHistoryItem? {
        let items = items
        return items.indices.contains(selectedIndex) ? items[selectedIndex] : nil
    }

    /// 開くたびに先頭を選び直す
    func prepareForDisplay() {
        selectedIndex = 0
    }

    func select(_ item: ClipboardHistoryItem) {
        if let index = items.firstIndex(of: item) {
            selectedIndex = index
        }
    }

    func choose(_ item: ClipboardHistoryItem) {
        onChoose(item)
    }

    @discardableResult
    func handle(_ key: ClipboardHistoryKey) -> Bool {
        let items = items
        switch key {
        case .up:
            selectedIndex = max(selectedIndex - 1, 0)
        case .down:
            selectedIndex = min(selectedIndex + 1, max(items.count - 1, 0))
        case .switchKind(let forward):
            let kinds = ClipboardHistoryKind.allCases
            let index = kinds.firstIndex(of: kind) ?? 0
            kind = kinds[(index + (forward ? 1 : kinds.count - 1)) % kinds.count]
        case .choose:
            guard let selectedItem else {
                return true
            }
            onChoose(selectedItem)
        case .number(let number):
            guard items.indices.contains(number - 1) else {
                return true
            }
            onChoose(items[number - 1])
        case .delete:
            guard let selectedItem else {
                return true
            }
            store.remove(selectedItem)
            clampSelection()
        case .close:
            onClose()
        }
        return true
    }

    private func clampSelection() {
        let count = items.count
        selectedIndex = count == 0 ? 0 : min(selectedIndex, count - 1)
    }
}

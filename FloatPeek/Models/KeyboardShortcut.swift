import AppKit
import Carbon
import Foundation

struct KeyboardShortcut: Equatable {
    let keyCode: UInt32
    let carbonModifiers: UInt32

    @MainActor
    var displayName: String {
        "\(modifierDisplayName)\(keyDisplayName ?? localized("Unknown"))"
    }

    /// 名前の分かるキーで、⌘・⌃・⌥ のいずれかを含む
    @MainActor
    var isValid: Bool {
        keyDisplayName != nil && hasRequiredModifier
    }

    /// Shift だけの組み合わせは、ほかのアプリで大文字が打てなくなるため使わない
    var hasRequiredModifier: Bool {
        carbonModifiers & Self.requiredModifierMask != 0
    }

    private var modifierDisplayName: String {
        Self.modifierSymbols
            .filter { carbonModifiers & $0.modifier != 0 }
            .map(\.symbol)
            .joined()
    }

    @MainActor
    private var keyDisplayName: String? {
        let keyCode = Int(keyCode)
        if let keyName = Self.keyNames[keyCode] {
            return keyName
        }
        return Self.localizedKeyNameKeys[keyCode].map(localized)
    }

    private static let modifierSymbols: [(modifier: UInt32, symbol: String)] = [
        (UInt32(cmdKey), "⌘"),
        (UInt32(optionKey), "⌥"),
        (UInt32(controlKey), "⌃"),
        (UInt32(shiftKey), "⇧")
    ]

    private static let keyNames: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D",
        kVK_ANSI_E: "E", kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H",
        kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
        kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P",
        kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
        kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
        kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
        kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7",
        kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4",
        kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
        kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"
    ]

    /// 表示言語に合わせて翻訳するキー名
    private static let localizedKeyNameKeys: [Int: String] = [
        kVK_Space: "Space",
        kVK_Return: "Return",
        kVK_Tab: "Tab",
        kVK_Escape: "Escape"
    ]

    init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    /// ⌘・⌃・⌥ のいずれかが必要。Shift だけだと、ほかのアプリで大文字が打てなくなるため
    static let requiredModifierMask = UInt32(cmdKey | optionKey | controlKey)

    init?(event: NSEvent) {
        let carbonModifiers = Self.carbonModifiers(from: event.modifierFlags)

        guard carbonModifiers & Self.requiredModifierMask != 0 else {
            return nil
        }

        self.init(keyCode: UInt32(event.keyCode), carbonModifiers: carbonModifiers)
    }

    static func load(
        from userDefaults: PreferencesStoring = AppEnvironment.preferences
    ) -> KeyboardShortcut {
        loadOptional(
            keyCodeKey: AppSettings.shortcutKeyCodeKey,
            modifiersKey: AppSettings.shortcutModifiersKey,
            from: userDefaults
        ) ?? AppSettings.defaultShortcut
    }

    func save(to userDefaults: PreferencesStoring = AppEnvironment.preferences) {
        save(
            keyCodeKey: AppSettings.shortcutKeyCodeKey,
            modifiersKey: AppSettings.shortcutModifiersKey,
            to: userDefaults
        )
    }

    /// 保存されていなければ nil を返す。⌘・⌃・⌥ を含まない古い保存値（以前は Shift だけでも記録できた）も
    /// 使わずに nil を返し、既定値か未設定に戻す
    static func loadOptional(
        keyCodeKey: String,
        modifiersKey: String,
        from userDefaults: PreferencesStoring
    ) -> KeyboardShortcut? {
        guard userDefaults.object(forKey: keyCodeKey) != nil,
              userDefaults.object(forKey: modifiersKey) != nil else {
            return nil
        }

        let shortcut = KeyboardShortcut(
            keyCode: UInt32(userDefaults.integer(forKey: keyCodeKey)),
            carbonModifiers: UInt32(userDefaults.integer(forKey: modifiersKey))
        )
        return shortcut.hasRequiredModifier ? shortcut : nil
    }

    func save(keyCodeKey: String, modifiersKey: String, to userDefaults: PreferencesStoring) {
        userDefaults.set(Int(keyCode), forKey: keyCodeKey)
        userDefaults.set(Int(carbonModifiers), forKey: modifiersKey)
    }

    static func clear(keyCodeKey: String, modifiersKey: String, in userDefaults: PreferencesStoring) {
        userDefaults.set(nil, forKey: keyCodeKey)
        userDefaults.set(nil, forKey: modifiersKey)
    }

    private static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        let flagModifiers: [(flag: NSEvent.ModifierFlags, modifier: UInt32)] = [
            (.command, UInt32(cmdKey)),
            (.option, UInt32(optionKey)),
            (.control, UInt32(controlKey)),
            (.shift, UInt32(shiftKey))
        ]
        return flagModifiers
            .filter { flags.contains($0.flag) }
            .reduce(0) { $0 | $1.modifier }
    }
}

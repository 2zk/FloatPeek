import AppKit
import Carbon
import SwiftUI

/// 画像編集 PoC ブランチのビルドを main 版と見分けるための設定。
/// main へ取り込むときは、このファイルと参照箇所を削除する
enum PoCBranding {
    /// main 版では無効。PoC 版として見分けたいビルドだけ true にする
    static let isEnabled = false
    static let appName = "FloatPeek PoC"
    static let badgeText = "PoC"
    static let tintColor = NSColor.systemOrange
    /// main 版（⌘⇧1）と同時に起動しても両方のウィンドウが切り替わらないよう、既定を ⌘⇧2 にする
    static let defaultShortcutKeyCode = kVK_ANSI_2

    static var tint: Color {
        Color(nsColor: tintColor)
    }

    /// ウィンドウ背景に重ねる薄い着色
    static var windowBackgroundColor: NSColor {
        NSColor.windowBackgroundColor.blended(withFraction: 0.18, of: tintColor)
            ?? NSColor.windowBackgroundColor
    }

    static func apply(to window: NSWindow) {
        guard isEnabled else {
            return
        }

        window.backgroundColor = windowBackgroundColor
    }
}

/// ヘッダー上部に表示する PoC 識別帯
struct PoCBadgeBar: View {
    var body: some View {
        if PoCBranding.isEnabled {
            HStack(spacing: 4) {
                Image(systemName: "flask.fill")
                Text(PoCBranding.badgeText)
                    .fontWeight(.bold)
                Spacer(minLength: 0)
            }
            .font(.caption2)
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(PoCBranding.tint)
        }
    }
}

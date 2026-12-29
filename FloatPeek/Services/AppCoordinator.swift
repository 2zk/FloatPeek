import Foundation

/// 保存したファイルを一覧で選択する依頼。同じファイルが続いても届くよう、毎回別の値にする
struct FileRevealRequest: Equatable {
    let id = UUID()
    let url: URL
}

@MainActor
final class AppCoordinator: ObservableObject {
    static let shared = AppCoordinator()

    /// 設定ウィンドウを開いているか。開閉は SettingsWindowController が行い、
    /// dismissSettings() で閉じる依頼を出せる
    @Published private(set) var isShowingSettings = false
    @Published private(set) var fileRevealRequest: FileRevealRequest?
    /// メインウィンドウが画面に表示されているか。起動時は SwiftUI が表示する
    @Published private(set) var isWindowVisible = true

    func requestSettings() {
        isShowingSettings = true
    }

    func dismissSettings() {
        isShowingSettings = false
    }

    /// 撮影して保存したファイルを、一覧で選択状態にする
    func requestReveal(of url: URL) {
        fileRevealRequest = FileRevealRequest(url: url)
    }

    func windowBecameVisible() {
        setWindowVisible(true)
    }

    func windowBecameHidden() {
        setWindowVisible(false)
    }

    /// 同じ状態の通知が重なっても、不要な再描画を起こさない
    private func setWindowVisible(_ isVisible: Bool) {
        guard isWindowVisible != isVisible else {
            return
        }

        isWindowVisible = isVisible
    }
}

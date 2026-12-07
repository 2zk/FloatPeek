import Foundation

@MainActor
final class AppCoordinator: ObservableObject {
    static let shared = AppCoordinator()

    @Published var isShowingSettings = false
    /// メインウィンドウが画面に表示されているか。起動時は SwiftUI が表示する
    @Published private(set) var isWindowVisible = true

    func requestSettings() {
        isShowingSettings = true
    }

    func dismissSettings() {
        isShowingSettings = false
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

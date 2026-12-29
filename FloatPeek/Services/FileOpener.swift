import AppKit
import Foundation

@MainActor
protocol FileOpening {
    @discardableResult
    func open(_ fileURL: URL) -> Bool

    /// 指定したアプリで開く。アプリが見つからなければ既定のアプリで開く
    @discardableResult
    func open(_ fileURL: URL, withApplicationBundleIdentifier bundleIdentifier: String) -> Bool
}

struct FileOpener: FileOpening {
    static let previewBundleIdentifier = "com.apple.Preview"

    func open(_ fileURL: URL) -> Bool {
        NSWorkspace.shared.open(fileURL)
    }

    func open(_ fileURL: URL, withApplicationBundleIdentifier bundleIdentifier: String) -> Bool {
        guard let applicationURL = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: bundleIdentifier
        ) else {
            return open(fileURL)
        }

        NSWorkspace.shared.open(
            [fileURL],
            withApplicationAt: applicationURL,
            configuration: NSWorkspace.OpenConfiguration()
        )
        return true
    }
}

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// スニペットの編集ウィンドウ。ポップアップの「スニペットを編集…」と設定画面から開く
@MainActor
final class SnippetEditorWindowController: NSObject, NSWindowDelegate {
    static let shared = SnippetEditorWindowController()

    private static let frameAutosaveName = "SnippetEditorWindow"

    private var window: NSWindow?
    private lazy var viewModel = SnippetEditorViewModel()

    func show() {
        let window = window ?? makeWindow()
        self.window = window
        // 表示言語を変えたあとでも、開くときの言語にする
        window.title = localized("Edit Snippets")
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: - 読み込み・書き出し

    private func importSnippets() {
        guard let window else {
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.xml]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = localized("Choose a snippet file exported from Clipy or FloatPeek.")
        panel.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                guard response == .OK, let url = panel.url, let self else {
                    return
                }
                guard let data = try? Data(contentsOf: url) else {
                    self.viewModel.importFailedToRead()
                    return
                }
                self.viewModel.importClipyXML(from: data)
            }
        }
    }

    private func exportSnippets() {
        guard let window else {
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.xml]
        panel.nameFieldStringValue = "snippets.xml"
        panel.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                guard response == .OK, let url = panel.url, let self else {
                    return
                }
                do {
                    try self.viewModel.exportedData().write(to: url, options: .atomic)
                    self.viewModel.exportFinished(succeeded: true)
                } catch {
                    self.viewModel.exportFinished(succeeded: false)
                }
            }
        }
    }

    // MARK: - ウィンドウ

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 720, height: 460),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        // 設定画面と同じく通常のレベルにする
        window.level = .normal
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.collectionBehavior.insert(.fullScreenAuxiliary)
        window.contentMinSize = CGSize(width: 620, height: 380)
        window.delegate = self

        let rootView = SnippetEditorView(
            viewModel: viewModel,
            onImport: { [weak self] in self?.importSnippets() },
            onExport: { [weak self] in self?.exportSnippets() }
        )
        .environmentObject(LocalizationManager.shared)
        .environment(\.locale, LocalizationManager.shared.locale)
        window.contentView = NSHostingView(rootView: rootView)

        if !window.setFrameUsingName(Self.frameAutosaveName) {
            window.center()
        }
        window.setFrameAutosaveName(Self.frameAutosaveName)
        return window
    }
}

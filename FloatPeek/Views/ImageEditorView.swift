import SwiftUI

struct ImageEditorView: View {
    @ObservedObject var document: AnnotationDocument
    let onCopy: () -> Void
    let onCopyAndClose: () -> Void
    let onSave: () -> Void
    let onClose: () -> Void

    @State private var isQRSheetPresented = false
    /// nil は未読み取り。結果を覚えて2回目は読み直さない（回転すると並び順が変わるので読み直す）
    @State private var qrScanState: QRScanState?
    /// 最後に始めた読み取り。回したあとに古い読み取りの結果が届いても使わない
    @State private var qrScanID = UUID()

    var body: some View {
        VStack(spacing: 0) {
            toolbar
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

            Divider()

            AnnotationCanvasView(
                document: document,
                onCopy: onCopy,
                onCopyAndClose: onCopyAndClose,
                onSave: onSave,
                onClose: onClose
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) {
                if let statusMessage = document.statusMessage {
                    Text(statusMessage)
                        .font(.callout.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.top, 12)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: document.statusMessage)
            .onChange(of: document.statusMessage) { _, message in
                // 画面の上部に一時的に出す案内は、VoiceOver でも読み上げる
                if let message {
                    AccessibilityNotification.Announcement(message).post()
                }
            }

            Divider()

            bottomBar
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
        .onChange(of: document.quarterTurns) { _, _ in
            // 読み取り中の結果は回す前の画像のものなので、届いても使わない
            qrScanState = nil
            qrScanID = UUID()
        }
        .sheet(isPresented: $isQRSheetPresented) {
            QRCodeResultSheet(state: qrScanState ?? .scanning) {
                isQRSheetPresented = false
            }
        }
    }

    /// ダイアログを開き、まだ読んでいなければ元画像（注釈なし）から QR コードを読み取る
    private func readQRCode() {
        // ほかの操作と同じく、「もう一度 Esc で破棄」の待ち状態を解除する
        document.disarmDiscard()
        isQRSheetPresented = true
        guard qrScanState == nil || qrScanState == .failed else {
            return
        }

        qrScanState = .scanning
        let image = document.image
        let scanID = UUID()
        qrScanID = scanID
        Task {
            let state = await Task.detached(priority: .userInitiated) { () -> QRScanState in
                do {
                    let payloads = try QRCodeReader.decode(image)
                    return payloads.isEmpty ? .notFound : .found(payloads.joined(separator: "\n\n"))
                } catch {
                    NSLog("FloatPeek: failed to read QR codes. %@", String(describing: error))
                    return .failed
                }
            }.value
            // 読み取り中に画像を回していたら、古い結果で上書きしない
            guard qrScanID == scanID else {
                return
            }
            qrScanState = state
        }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 2) {
                ForEach(AnnotationTool.allCases) { tool in
                    toolButton(tool)
                }
            }

            Divider()
                .frame(height: 20)

            HStack(spacing: 6) {
                ForEach(AnnotationColor.allCases) { color in
                    colorButton(color)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(localized("Color"))

            Divider()
                .frame(height: 20)

            Picker(
                localized("Line Width"),
                selection: Binding(
                    get: { document.strokeWidth },
                    set: { document.setStrokeWidth($0) }
                )
            ) {
                ForEach(AnnotationStrokeWidth.allCases) { strokeWidth in
                    Text(localized(strokeWidth.titleKey)).tag(strokeWidth)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help(localized("Line Width"))

            Spacer(minLength: 0)

            ForEach(ImageRotationDirection.allCases, id: \.self) { direction in
                Button {
                    document.rotate(direction)
                } label: {
                    Image(systemName: direction.symbolName)
                }
                .help("\(localized(direction.titleKey)) (\(direction.shortcutLabel))")
                .accessibilityLabel(localized(direction.titleKey))
            }

            Divider()
                .frame(height: 20)

            Button {
                readQRCode()
            } label: {
                Image(systemName: "qrcode.viewfinder")
            }
            .help(localized("Read QR Code"))
            .accessibilityLabel(localized("Read QR Code"))

            Divider()
                .frame(height: 20)

            Button {
                document.undo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .disabled(!document.canUndo)
            .help("\(localized("Undo")) (⌘Z)")
            .accessibilityLabel(localized("Undo"))

            Button {
                document.redo()
            } label: {
                Image(systemName: "arrow.uturn.forward")
            }
            .disabled(!document.canRedo)
            .help("\(localized("Redo")) (⇧⌘Z)")
            .accessibilityLabel(localized("Redo"))
        }
        .controlSize(.regular)
    }

    private func toolButton(_ tool: AnnotationTool) -> some View {
        let isSelected = document.tool == tool
        return Button {
            document.tool = tool
        } label: {
            VStack(spacing: 1) {
                Image(systemName: tool.symbolName)
                    .font(.system(size: 14, weight: .medium))
                Text(tool.shortcutKey)
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 34, height: 32)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSelected ? Color.accentColor.opacity(0.25) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(localized(tool.titleKey)) (\(tool.shortcutKey))")
        .accessibilityLabel(localized(tool.titleKey))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func colorButton(_ color: AnnotationColor) -> some View {
        let isSelected = document.color == color
        return Button {
            document.setColor(color)
        } label: {
            Circle()
                .fill(Color(cgColor: color.cgColor))
                .frame(width: 18, height: 18)
                .overlay(
                    Circle()
                        .stroke(Color.primary.opacity(isSelected ? 0.9 : 0.2), lineWidth: isSelected ? 2.5 : 1)
                        .padding(isSelected ? -3 : 0)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("\(localized(color.titleKey)) (\(color.shortcutKey))")
        .accessibilityLabel(localized(color.titleKey))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Text(localized(document.hintKey))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 8)

            // 撮影直後の画像は元ファイルと同じ形式で上書きするので、形式は選ばせない
            if document.saveMode != .overwriteSource {
                Picker(localized("File Format"), selection: $document.saveFormat) {
                    ForEach(ScreenshotFileFormat.allCases) { format in
                        Text(format.displayName).tag(format)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help(localized("File format for Save Copy"))
            }

            Button(action: onSave) {
                // 撮影直後の画像は元ファイルへ上書きするので「保存」にする
                Text("\(localized(document.saveMode == .overwriteSource ? "Save" : "Save Copy"))  ⌘S")
            }
            // 幅が足りないときはボタンを削らず、左のヒントだけを省略する
            .fixedSize()

            Button(action: onCopy) {
                Text("\(localized("Copy Image"))  ⌘C")
            }
            .fixedSize()

            Button(action: onCopyAndClose) {
                Text("\(localized("Copy & Close"))  ⌘↩")
            }
            .buttonStyle(.borderedProminent)
            .tint(.accentColor)
            .fixedSize()
        }
    }
}

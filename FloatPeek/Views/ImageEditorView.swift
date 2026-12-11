import SwiftUI

struct ImageEditorView: View {
    @ObservedObject var document: AnnotationDocument
    let onCopy: () -> Void
    let onSave: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            PoCBadgeBar()

            toolbar
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

            Divider()

            AnnotationCanvasView(
                document: document,
                onCopy: onCopy,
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

            Divider()

            bottomBar
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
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

            Button {
                document.undo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .disabled(!document.canUndo)
            .help("\(localized("Undo")) (⌘Z)")

            Button {
                document.redo()
            } label: {
                Image(systemName: "arrow.uturn.forward")
            }
            .disabled(!document.canRedo)
            .help("\(localized("Redo")) (⇧⌘Z)")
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
        .help("\(localized("Color")) (\(color.shortcutKey))")
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Text(localized("Drag to draw. Drag an annotation to move it. Delete removes it."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 8)

            Button(action: onSave) {
                Text("\(localized("Save Copy"))  ⌘S")
            }

            Button(action: onCopy) {
                Text("\(localized("Copy Image"))  ⌘C")
            }
            .buttonStyle(.borderedProminent)
            .tint(PoCBranding.isEnabled ? PoCBranding.tint : .accentColor)
        }
    }
}

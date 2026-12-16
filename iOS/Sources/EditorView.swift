import SwiftUI

/// iPhone: one drawing, with the view switcher and the tools along the bottom.
struct EditorView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let item = model.selectedItem {
            PhoneEditor(item: item)
        } else {
            Color(.systemGroupedBackground)
        }
    }
}

enum EditTool: String, CaseIterable, Identifiable {
    case framing, color, print
    var id: String { rawValue }
}

private struct PhoneEditor: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var item: PhotoItem
    @State private var tool: EditTool = .framing
    @State private var renaming = false
    @State private var newName = ""

    var body: some View {
        VStack(spacing: 0) {
            PreviewArea()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if model.viewMode == .print && !model.printShortLabel.isEmpty {
                Text(model.printShortLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 4)
            }
            Picker("View", selection: $model.viewMode) {
                ForEach(ViewMode.allCases) { Text($0.shortTitle).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.bottom, 10)

            Group {
                switch tool {
                case .framing: FramingControls(item: item)
                case .color: ColorControls(item: item)
                case .print: PrintControls(item: item)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, 12)

            HStack(spacing: 0) {
                toolButton("Framing", "square.dashed.inset.filled", selected: tool == .framing) { tool = .framing }
                toolButton("Color", "slider.horizontal.3", selected: tool == .color) { tool = .color }
                toolButton("Print Size", "printer", selected: tool == .print) { tool = .print }
                toolButton("Corners", "perspective", selected: false) { model.showCorners = true }
                toolButton("Rotate", "rotate.right", selected: false) { model.rotateSelected() }
            }
            .padding(.horizontal, 6)
            .padding(.top, 6)
        }
        .background(Color(.systemGroupedBackground))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Menu {
                    Button { newName = item.name; renaming = true } label: { Label("Rename…", systemImage: "pencil") }
                    Button { model.resetSettings() } label: { Label("Reset Adjustments", systemImage: "arrow.counterclockwise") }
                    if model.items.count > 1 {
                        Button { model.applyToAll() } label: { Label("Use These Settings for All Drawings", systemImage: "square.on.square") }
                    }
                    Button(role: .destructive) { model.requestRemove([item.id]) } label: { Label("Remove Drawing…", systemImage: "trash") }
                } label: {
                    HStack(spacing: 4) {
                        Text(item.name).font(.headline).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.primary)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { model.showShare = true } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Save and share")
                .disabled(!model.hasSession)
            }
        }
        .sheet(isPresented: $model.showShare) {
            ShareView().environmentObject(model)
        }
        .fullScreenCover(isPresented: $model.showCorners) {
            CornersView().environmentObject(model)
        }
        .alert("Rename", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") { model.rename(item, to: newName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This name is used for the pictures you save and share.")
        }
    }

    private func toolButton(_ title: String, _ symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 20))
                Text(title).font(.caption2.weight(selected ? .semibold : .regular))
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(selected ? Theme.accent : Color.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!model.hasSession && (title == "Corners" || title == "Rotate"))
    }
}

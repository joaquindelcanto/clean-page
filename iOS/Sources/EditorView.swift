import SwiftUI

/// iPhone: one page, with the view switcher and the tools along the bottom.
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
    @State private var tool: EditTool?             // the open panel; none, so the picture gets the most room
    @State private var viewBeforePrint: ViewMode = .cleaned
    @State private var showDetails = false

    var body: some View {
        VStack(spacing: 0) {
            PreviewArea()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            // With a panel open, a close button sits at the left of this row and the view switcher shares the
            // row with it. The Print Size panel shows the print version itself, so no view switcher there.
            HStack(spacing: 10) {
                if tool != nil {
                    // room for the panel's close button, which belongs to the panel (below) so it rises and
                    // falls with it
                    Color.clear.frame(width: 34, height: 32)
                }
                if tool != .print {
                    Picker("View", selection: $model.viewMode) {
                        ForEach([ViewMode.cleaned, .instagram, .transparent, .original]) { Text($0.shortTitle).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                } else {
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            if let tool = tool {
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
                .overlay(alignment: .topLeading) {
                    // sits in the row above, at the left of the view switcher (8 pt row padding + 32 pt button)
                    Button { toggle(tool) } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 34, height: 32)
                            .background(Color(.secondarySystemGroupedBackground), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Close panel")
                    .offset(x: 4, y: -40)
                }
                .padding(.horizontal, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            HStack(spacing: 0) {
                toolButton("Framing", "square.dashed.inset.filled", selected: tool == .framing) { toggle(.framing) }
                toolButton("Color", "slider.horizontal.3", selected: tool == .color) { toggle(.color) }
                toolButton("Print Size", "printer", selected: tool == .print) { toggle(.print) }
                toolButton("Corners", "perspective", selected: false) { model.showCorners = true }
                toolButton("Rotate", "rotate.left", selected: false) { model.rotateSelected() }
            }
            .padding(.horizontal, 6)
            .padding(.top, 6)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
        .animation(.easeInOut(duration: 0.2), value: tool)
        .onAppear {
            if model.viewMode == .print { model.viewMode = .cleaned }
            if let t = model.requestedTool { model.requestedTool = nil; toggle(t) }
        }
        .background(Color(.systemGroupedBackground))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { model.closePage() } label: {
                    Image(systemName: "chevron.left").fontWeight(.semibold)
                }
                .accessibilityLabel("Pages")
            }
            ToolbarItem(placement: .principal) {
                Menu {
                    Button { showDetails = true } label: { Label("Name and Details…", systemImage: "pencil") }
                    Button { model.resetSettings() } label: { Label("Reset Adjustments", systemImage: "arrow.counterclockwise") }
                    if model.items.count > 1 {
                        Button { model.applyToAll() } label: { Label("Use These Settings for All Pages", systemImage: "square.on.square") }
                    }
                    Button(role: .destructive) { model.requestRemove([item.id]) } label: { Label("Remove Page…", systemImage: "trash") }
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
        .sheet(isPresented: $showDetails) {
            PageDetailsView(item: item).environmentObject(model)
        }
    }

    /// Opens a panel, or closes it when it is already open. Print Size shows the print version while open.
    private func toggle(_ t: EditTool) {
        let next: EditTool? = tool == t ? nil : t
        if next == .print, tool != .print {
            viewBeforePrint = model.viewMode == .print ? .cleaned : model.viewMode
            model.viewMode = .print
        } else if tool == .print, next != .print {
            model.viewMode = viewBeforePrint
        }
        tool = next
    }

    private func toolButton(_ title: String, _ symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 20))
                Text(title).font(.caption2.weight(selected ? .semibold : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(selected ? Theme.accent : Color.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!model.hasSession && (title == "Corners" || title == "Rotate"))
    }
}

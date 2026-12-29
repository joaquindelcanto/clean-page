import SwiftUI

// iPhone: a page opened from the grid, like a photo in Photos (user, Dec 17). First a viewer with the page's
// cleaned picture: swipe left and right for the other pages, pull down to go back to the grid, and Share, Name and
// Details, and Remove along the bottom. Edit brings up the view switcher and the tools; Done puts them away again.

struct PhonePageView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let item = model.selectedItem {
            PhonePage(item: item)
        } else {
            Color(.systemGroupedBackground)
        }
    }
}

enum EditTool: String, CaseIterable, Identifiable {
    case framing, color, print
    var id: String { rawValue }
}

private struct PhonePage: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var item: PhotoItem
    @State private var tool: EditTool?             // the open panel; none, so the picture gets the most room
    @State private var viewBeforePrint: ViewMode = .cleaned
    @State private var showDetails = false
    @State private var showBooks = false
    @State private var pageWidth: CGFloat = 390
    // room each side of the title for the bar's buttons (Edit or Done on one side), growing with the text size
    @ScaledMetric(relativeTo: .body) private var buttonRoom: CGFloat = 84

    /// The widest the title can be: it sits in the middle of the bar, so it gets the width less the buttons' room on
    /// both sides. A long name ends in "…" instead of running under the buttons (user, Dec 18).
    private var titleWidth: CGFloat { max(80, pageWidth - 2 * buttonRoom) }

    var body: some View {
        VStack(spacing: 0) {
            PageStrip(editing: model.editing, start: model.selection)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if model.editing {
                editTools
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: tool)
        .onAppear {
            if model.viewMode == .print { model.viewMode = .cleaned }
            if let t = model.requestedTool { model.requestedTool = nil; model.editing = true; toggle(t) }
        }
        .onChange(of: model.editing) { _, editing in
            if !editing { closeTools() }
        }
        .background(Color(.systemGroupedBackground))
        .background(GeometryReader { g in
            Color.clear
                .onAppear { pageWidth = g.size.width }
                .onChange(of: g.size.width) { _, w in pageWidth = w }
        })
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if model.editing {
                ToolbarItem(placement: .principal) { titleMenu }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { finishEditing() }
                        .fontWeight(.semibold)
                }
            } else {
                ToolbarItem(placement: .topBarLeading) {
                    Button { model.closePage() } label: {
                        Image(systemName: "chevron.left").fontWeight(.semibold)
                    }
                    .accessibilityLabel("All Pages")
                }
                ToolbarItem(placement: .principal) { title }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Edit") { startEditing() }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { model.showShare = true } label: { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("Save and share")
                    Spacer()
                    Button { showBooks = true } label: { Image(systemName: "book.closed") }
                        .accessibilityLabel("Add to book")
                    Spacer()
                    Button { showDetails = true } label: { Image(systemName: "info.circle") }
                        .accessibilityLabel("Name and details")
                    Spacer()
                    Button { model.feedbackFor = FeedbackTarget(page: item.id) } label: { Image(systemName: "exclamationmark.bubble") }
                        .accessibilityLabel("Report a problem with this page")
                    Spacer()
                    Button { model.requestRemove([item.id]) } label: { Image(systemName: "trash") }
                        .accessibilityLabel("Remove page")
                }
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
        .sheet(isPresented: $showBooks) {
            AddToBookSheet(pageIDs: [item.id]).environmentObject(model)
        }
    }

    /// The page's name, with when it was made and in what underneath, if they have been entered.
    private var title: some View {
        let about = [item.details.media, item.details.dateMade]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: ", ")
        return VStack(spacing: 0) {
            Text(item.name).font(.headline).lineLimit(1).truncationMode(.tail)
            if !about.isEmpty {
                Text(about).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            }
        }
        .frame(maxWidth: titleWidth)
        .accessibilityElement(children: .combine)
    }

    /// While editing: the page's name, with a menu of what can be done to the whole page.
    private var titleMenu: some View {
        Menu {
            Button { showDetails = true } label: { Label("Name and Details…", systemImage: "pencil") }
            Button { model.resetSettings() } label: { Label("Reset Adjustments", systemImage: "arrow.counterclockwise") }
            Button { model.feedbackFor = FeedbackTarget(page: item.id) } label: {
                Label("Report a Problem with This Page…", systemImage: "exclamationmark.bubble")
            }
            if item.hidden {
                Button { model.setHidden([item.id], false) } label: { Label("Unhide", systemImage: "eye") }
            } else {
                Button { model.setHidden([item.id], true) } label: { Label("Hide", systemImage: "eye.slash") }
            }
            if model.items.count > 1 {
                Button { model.applyToAll() } label: { Label("Use These Settings for All Pages", systemImage: "square.on.square") }
            }
            Button(role: .destructive) { model.requestRemove([item.id]) } label: { Label("Remove Page…", systemImage: "trash") }
        } label: {
            HStack(spacing: 4) {
                Text(item.name).font(.headline).lineLimit(1).truncationMode(.tail)
                Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .fixedSize()
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: titleWidth)
        }
    }

    /// The view switcher, the open panel and the row of tools.
    private var editTools: some View {
        VStack(spacing: 0) {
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
            .frame(minHeight: 32)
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
    }

    private func startEditing() {
        model.viewMode = .cleaned
        withAnimation(.easeInOut(duration: 0.3)) { model.editing = true }
    }

    /// Done: put the tools away and show the cleaned picture again.
    private func finishEditing() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        withAnimation(.easeInOut(duration: 0.3)) {
            closeTools()
            model.editing = false
        }
    }

    private func closeTools() {
        if tool == .print { model.viewMode = viewBeforePrint }
        tool = nil
        if model.viewMode != .cleaned { model.viewMode = .cleaned }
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

/// The pictures of every page side by side, a screen wide each, to swipe through. The page on screen is the
/// live picture, which can be zoomed; the others show their last cleaned picture until they are swiped to.
/// While editing, or zoomed in, the picture stays put.
private struct PageStrip: View {
    @EnvironmentObject var model: AppModel
    let editing: Bool
    @State private var position: UUID?

    init(editing: Bool, start: UUID?) {
        self.editing = editing
        _position = State(initialValue: start)
    }
    @State private var dragKind: Pull?             // decided as each drag starts
    @GestureState private var dragging = false
    private enum Pull { case down, sideways }

    var body: some View {
        ScrollViewReader { scroller in
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(model.shownItems) { item in
                    Group {
                        if item.id == model.selection { PreviewArea() } else { StillPage(item: item) }
                    }
                    .containerRelativeFrame([.horizontal, .vertical])
                    .id(item.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .scrollPosition(id: $position)
        .scrollDisabled(editing || model.magnified || model.pullImage != nil)
        .simultaneousGesture(pullDown, including: editing || model.magnified ? .subviews : .all)
        .onAppear {
            // straight to the page that was opened, before anything is drawn
            if let id = model.selection { scroller.scrollTo(id); position = id }
        }
        .onChange(of: position) { _, id in
            if let id, id != model.selection, model.flight == nil, !model.pageClosing { model.showPage(id) }
        }
        .onChange(of: model.selection) { _, id in
            if let id, id != position { withAnimation(.easeInOut(duration: 0.3)) { position = id } }
        }
        .onChange(of: dragging) { _, now in
            // a drag that was taken over (by the swipe to the next page, say): put the page back
            if !now, dragKind != nil {
                dragKind = nil
                model.cancelPull()
            }
        }
        }
    }

    /// Pulling the picture down takes the page back to the grid, as in Photos. Sideways drags are left to turn the page.
    private var pullDown: some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { v in
                if dragKind == nil {
                    dragKind = v.translation.height > 0 && v.translation.height > abs(v.translation.width) * 1.2 ? .down : .sideways
                }
                guard dragKind == .down, model.flight == nil, !model.pageClosing else { return }
                model.beginPull()
                model.pull = v.translation
            }
            .onEnded { v in
                let p = dragKind
                dragKind = nil
                guard p == .down, model.flight == nil, !model.pageClosing else { return }
                if v.translation.height > 110 || v.predictedEndTranslation.height > 280 {
                    model.closePage(velocity: v.velocity)
                } else {
                    model.cancelPull()
                }
            }
    }
}

/// A page beside the open one: its last cleaned picture, placed exactly where the live picture will be.
private struct StillPage: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var item: PhotoItem

    var body: some View {
        ZStack {
            if let image = model.stills[item.id] ?? item.thumbnail {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                    .padding(6)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { model.loadStill(item) }
    }
}

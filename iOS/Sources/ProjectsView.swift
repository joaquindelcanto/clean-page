import SwiftUI

/// iPhone: every saved page in a grid, with Take Photo and Library at the bottom.
struct ProjectsView: View {
    @EnvironmentObject var model: AppModel
    @State private var selecting = false
    @State private var picked = Set<UUID>()
    @State private var detailsFor: PhotoItem?
    @State private var addingToBook: [UUID]?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3)

    var body: some View {
        ScrollViewReader { scroller in
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Books first, then every page (user, Dec 19)
                if !selecting {
                    BooksSection()
                        .padding(.bottom, 10)
                }
                // "All Pages" with the count on the same line, in place of the system's large title
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("All Pages").font(selecting ? .largeTitle.bold() : .title.bold())
                    Text(String(model.items.count)).font(.title2).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(model.items.count == 1 ? "All Pages, 1 page" : "All Pages, \(model.items.count) pages")
                .accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(model.items) { item in
                        ProjectCell(item: item, selecting: selecting, picked: picked.contains(item.id),
                                    travelling: model.flight?.id == item.id,
                                    onFrame: { model.cellFrames[item.id] = $0 })
                            .id(item.id)
                            .onTapGesture { tap(item) }
                            .contextMenu {
                                Button { detailsFor = item } label: { Label("Name and Details…", systemImage: "pencil") }
                                Button {
                                    model.selection = item.id
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { model.showShare = true }
                                } label: { Label("Share…", systemImage: "square.and.arrow.up") }
                                Button { addingToBook = [item.id] } label: { Label("Add to Book…", systemImage: "book.closed") }
                                Button { model.feedbackFor = FeedbackTarget(page: item.id) } label: {
                                    Label("Report a Problem…", systemImage: "exclamationmark.bubble")
                                }
                                Button(role: .destructive) { model.requestRemove([item.id]) } label: {
                                    Label("Remove", systemImage: "trash")
                                }
                            }
                    }
                }
                if !selecting {
                    Text("Touch and hold a page to rename it, share it again or remove it.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .onChange(of: model.revealInGrid) { _, id in
            // a page closing that was swiped to: bring its square into view to shrink back into
            if let id, let frame = model.cellFrames[id], let screen = Presenter.top()?.view.window?.bounds,
               screen.insetBy(dx: 0, dy: 100).contains(frame) { return }
            if let id { scroller.scrollTo(id, anchor: .center) }
        }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(selecting ? "Done" : "Select") {
                    selecting.toggle()
                    picked.removeAll()
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                ArtistProfileButton()
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { model.showGuide = true } label: { Image(systemName: "questionmark.circle") }
                    .accessibilityLabel("How to use Clean Page")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selecting {
                HStack(spacing: 10) {
                    Button {
                        addingToBook = model.items.map(\.id).filter { picked.contains($0) }
                    } label: {
                        Text(picked.isEmpty ? "Add to Book" : "Add \(picked.count) to Book")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                    Button(role: .destructive) {
                        model.requestRemove(Array(picked))
                    } label: {
                        Text(picked.isEmpty ? "Remove" : "Remove \(picked.count)")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                }
                .disabled(picked.isEmpty)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            } else {
                AddPhotoBar()
            }
        }
        .onChange(of: model.items.count) { _, _ in
            picked = picked.filter { id in model.items.contains { $0.id == id } }
            if model.items.isEmpty { selecting = false }
        }
        .sheet(isPresented: $model.showArtistProfile) { ArtistProfileView() }
        .sheet(item: $detailsFor) { item in
            PageDetailsView(item: item).environmentObject(model)
        }
        .sheet(isPresented: Binding(get: { addingToBook != nil }, set: { if !$0 { addingToBook = nil } })) {
            AddToBookSheet(pageIDs: addingToBook ?? []).environmentObject(model)
        }
        .fullScreenCover(isPresented: Binding(get: { model.openBook != nil }, set: { if !$0 { model.openBook = nil } })) {
            BookScreen().environmentObject(model)
        }
    }

    private func tap(_ item: PhotoItem) {
        if selecting {
            if picked.contains(item.id) { picked.remove(item.id) } else { picked.insert(item.id) }
        } else {
            model.viewMode = .cleaned
            model.openPage(item.id)
        }
    }

}

struct ProjectCell: View {
    @ObservedObject var item: PhotoItem
    let selecting: Bool
    let picked: Bool
    var travelling = false                 // its picture is flying to or from the page: hide it here meanwhile
    var onFrame: (CGRect) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .bottomTrailing) {
                Color.white
                    .aspectRatio(3 / 4, contentMode: .fit)
                    .overlay {
                        if let t = item.thumbnail {
                            Image(uiImage: t).resizable().scaledToFit()
                        } else {
                            ProgressView()
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                    .opacity(travelling ? 0 : 1)
                    .background {
                        GeometryReader { g in
                            Color.clear
                                .onAppear { onFrame(g.frame(in: .global)) }
                                .onChange(of: g.frame(in: .global)) { _, f in onFrame(f) }
                        }
                    }
                if selecting {
                    Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(picked ? Theme.accent : .white)
                        .background(Circle().fill(picked ? .white : .black.opacity(0.25)))
                        .padding(6)
                }
            }
            Text(item.name)
                .font(.footnote.weight(.semibold))
                .lineLimit(2)
            Text(item.dateLabel)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// Take Photo and Library, floating at the bottom of the screen.
struct AddPhotoBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            Button { model.showCamera = true } label: {
                Label("Take Photo", systemImage: "camera")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Capsule().fill(Theme.accent))
            }
            Button { model.showLibrary = true } label: {
                Label("Library", systemImage: "photo")
                    .font(.headline)
                    .foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Capsule().fill(Theme.lightAccent))
            }
        }
        .buttonStyle(.plain)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(maxWidth: .infinity)
        .padding(8)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }
}

/// The guide: shown when there are no pages yet, and from the ? button.
struct WelcomeView: View {
    @EnvironmentObject var model: AppModel
    let inSheet: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                HStack(spacing: 12) {
                    Image("Logo")
                        .resizable()
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .accessibilityHidden(true)
                    Text("Clean Page").font(.largeTitle.bold())
                }
                Text("Turns phone photos of your pages into clean, bright pictures, ready to share or print.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                HStack(alignment: .center, spacing: 10) {
                    picture("welcome-before", caption: "Your photo", fill: true)
                    Image(systemName: "arrow.right")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                    picture("welcome-after", caption: "After Clean Page", fill: false)
                }

                VStack(alignment: .leading, spacing: 12) {
                    step(1, "Take a photo.", "A yellow outline shows the page. It turns green when the phone is held just right.")
                    step(2, "Check it.", "It's straightened, whitened and framed for you. Fine-tune anything.")
                    step(3, "Share or save.", "Instagram, Messages, Photos, Files or a print shop.")
                }

                if inSheet {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("For the best results").font(.headline)
                        tip("sun.max", "Shoot in soft, even daylight, without flash.")
                        tip("camera", "Hold the phone straight above the page. The level in the camera helps.")
                        tip("viewfinder", "Fit the whole page in the frame.")
                        tip("doc", "Lay the page flat on a darker surface.")
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                }

                VStack(spacing: 10) {
                    Button {
                        if inSheet { model.showGuide = false }
                        model.showCamera = true
                    } label: {
                        Label("Take Photo", systemImage: "camera")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    Button {
                        if inSheet { model.showGuide = false }
                        model.showLibrary = true
                    } label: {
                        Label("Choose from Library", systemImage: "photo")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    Text("Works offline. Your photos never leave this device.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if inSheet {
                        Button {
                            model.showGuide = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { model.feedbackFor = FeedbackTarget(page: nil) }
                        } label: {
                            Label("Send Feedback…", systemImage: "envelope")
                        }
                        .padding(.top, 8)
                        Text("Found a problem, have an idea or a question? Tell the maker of Clean Page.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .buttonBorderShape(.roundedRectangle(radius: 14))
                .padding(.top, 4)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
    }

    private func picture(_ name: String, caption: String, fill: Bool) -> some View {
        VStack(spacing: 6) {
            Group {
                if let url = Bundle.main.url(forResource: name, withExtension: "jpg"), let image = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
                } else {
                    Color.secondary.opacity(0.2)
                }
            }
            .frame(width: 132, height: 176)
            .clipShape(RoundedRectangle(cornerRadius: fill ? 8 : 4))
            .shadow(color: .black.opacity(fill ? 0 : 0.16), radius: 4, y: 2)
            Text(caption).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func step(_ n: Int, _ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(n)")
                .font(.subheadline.bold())
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Theme.accent))
            (Text(title).bold() + Text(" " + text))
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func tip(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(Theme.accent).frame(width: 22)
            Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }
    }
}

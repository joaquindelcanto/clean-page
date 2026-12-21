import SwiftUI

/// Choose which pictures to share, with each one's size. Save to Photos and Files are in the share menu.
struct ShareView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var sharing = false        // Apple's share menu is open over this screen
    @State private var leftApp = false        // ...and the person went to another app from it (Instagram, say)
    @State private var profile = ArtistProfile.current
    @State private var showProfile = false
    @State private var yearlyCheck = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row("Cleaned picture", mainSubtitle, model.shareFiles?.main, $model.shareMain)
                    row("Instagram 3:4", "1080 × 1440, fits the feed", model.shareFiles?.instagram, $model.shareInstagram)
                    row("Transparent background", "PNG with the paper removed", model.shareFiles?.png, $model.sharePNG)
                    row("Print size", printSubtitle, model.shareFiles?.print, $model.sharePrint)
                    if model.sharePrint {
                        row("Also as PDF", "For a printer or print shop", model.shareFiles?.pdf, $model.sharePDF)
                    }
                    row("Original photo", "Exactly as it was taken, named “[ORIGINAL] …”", model.shareFiles?.original, $model.shareOriginal)
                } footer: {
                    Text(totalText)
                        .monospacedDigit()
                }

                inTheFiles

                Section {
                    Button {
                        sharing = true
                        Presenter.share(model.chosenShareFiles.map(\.url)) { completed in
                            sharing = false
                            if completed { closeAfterSharing() }       // sent or saved: back to the page
                        }
                    } label: {
                        Group {
                            if model.shareFiles == nil {
                                HStack(spacing: 8) { ProgressView(); Text("Making the pictures…") }
                            } else {
                                Label(shareTitle, systemImage: "square.and.arrow.up")
                            }
                        }
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.roundedRectangle(radius: 14))
                    .disabled(model.shareFiles == nil || model.chosenShareFiles.isEmpty)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }
            .onAppear {
                model.signShare = true
                model.prepareShareFiles()
                if !profile.isSet && !ArtistProfile.asked {        // the first share: offer to sign pictures
                    ArtistProfile.asked = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showProfile = true }
                } else if ArtistProfile.dueForCheck {                 // once a year: is it still right?
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { yearlyCheck = true }
                }
            }
            .onChange(of: model.signShare) { _, _ in model.prepareShareFiles() }
            .alert("Is your artist profile still right?", isPresented: $yearlyCheck) {
                Button("Still Right") { ArtistProfile.confirm() }
                Button("Update…") { showProfile = true }
            } message: {
                Text(profile.summary + "\n\nIt goes into every picture you share.")
            }
            .sheet(isPresented: $showProfile, onDismiss: {
                profile = ArtistProfile.current
                model.prepareShareFiles()
            }) {
                ArtistProfileView()
            }
            // Sharing that continues in another app (Instagram opens itself to post) may leave its own screen and
            // Apple's share menu behind. Coming back to Clean Page from there closes all of them.
            .onChange(of: phase) { _, now in
                if sharing && now == .background { leftApp = true }
                if now == .active && leftApp {
                    leftApp = false
                    sharing = false
                    closeAfterSharing()
                }
            }
            .navigationTitle("Share " + (model.selectedItem?.name ?? ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                }
            }
        }
        .presentationDetents([.large])
    }

    /// What other apps will see in the pictures: the name and details, and the signature (user, Dec 19).
    private var inTheFiles: some View {
        let item = model.selectedItem
        let signature: Signature? = Signature.make(profile: profile, details: item?.details)
        let caption: String = item?.details.caption() ?? ""
        return Section {
            if signature != nil {
                Toggle("Sign these pictures", isOn: $model.signShare).tint(.green)
            }
            infoRow("Title", item?.name ?? "")
            if !caption.isEmpty { infoRow("Description", caption) }
            if let signature, model.signShare {
                ForEach(signature.lines, id: \.label) { infoRow($0.label, $0.value) }
            }
            Button(profile.isSet ? "Edit Artist Profile…" : "Add Your Name to Shared Pictures…") { showProfile = true }
        } header: {
            Text("In the files")
        } footer: {
            Text("Photo apps, galleries and print shops can read these. Instagram and most messaging apps remove them when you post.")
        }
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        LabeledContent {
            Text(value).lineLimit(3).multilineTextAlignment(.trailing)
        } label: {
            Text(label)
        }
        .font(.subheadline)
    }

    private var printSubtitle: String {
        guard let info = model.printInfo else { return "Set the size in Print Size" }
        return PrintSpec.label(info.width, info.height, times: "×") + " at \(min(Int(info.nativeDPI.rounded()), Int(PrintSpec.maxDPI))) dpi, \(info.quality)"
    }

    private var shareTitle: String {
        let n = model.shareCount
        let hasPDF = model.sharePrint && model.sharePDF
        if n == 0 { return "Choose something to share" }
        let noun = hasPDF ? (n == 1 ? "File" : "Files") : (n == 1 ? "Picture" : "Pictures")
        return "Share \(n) \(noun)…"
    }

    /// A choice, with what it is and, once made, how much room the file takes.
    private func row(_ title: String, _ subtitle: String, _ file: ShareFile?, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
                if let file {
                    Text(file.sizeText).font(.caption.weight(.medium)).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
        .tint(.green)
    }

    private var mainSubtitle: String {
        guard let f = model.shareFiles?.main, f.width > 0 else { return "Full size JPEG" }
        return "Full size JPEG, \(f.width) × \(f.height) pixels"
    }

    private var totalText: String {
        guard model.shareFiles != nil else { return "Working out the file sizes…" }
        let chosen = model.chosenShareFiles
        if chosen.isEmpty { return "Nothing chosen" }
        return "Total: " + ShareFile.text(chosen.reduce(0) { $0 + $1.bytes })
    }

    /// Closes this screen, and with it anything still open on top of it (Apple's share menu, another app's
    /// share screen), so the person is back on the page.
    private func closeAfterSharing() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { model.showShare = false }
    }
}

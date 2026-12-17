import SwiftUI

/// Choose which pictures to share, with each one's size. Save to Photos and Files are in the share menu.
struct ShareView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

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
                } footer: {
                    Text(totalText)
                        .monospacedDigit()
                }

                Section {
                    Button { Presenter.share(model.chosenShareFiles.map(\.url)) } label: {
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
            .onAppear { model.prepareShareFiles() }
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
}

import SwiftUI

/// Choose which pictures to make, then share them or save them to Photos or Files.
struct ShareView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var working = false
    @State private var status = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row("Cleaned picture", "Full size JPEG", $model.shareMain)
                    row("Instagram 3:4", "1080 × 1440, fits the feed", $model.shareInstagram)
                    row("Transparent background", "PNG with the paper removed", $model.sharePNG)
                    row("Print size", printSubtitle, $model.sharePrint)
                    if model.sharePrint {
                        row("Also as PDF", "For a printer or print shop", $model.sharePDF)
                    }
                }

                Section {
                    VStack(spacing: 10) {
                        Button { run { Presenter.share($0) } } label: {
                            Label(shareTitle, systemImage: "square.and.arrow.up")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        HStack(spacing: 10) {
                            Button {
                                run { files in model.saveToPhotos(files) { status = $0 } }
                            } label: {
                                Label("Save to Photos", systemImage: "photo")
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1).minimumScaleFactor(0.8)
                                    .frame(maxWidth: .infinity, minHeight: 40)
                            }
                            Button { run { Presenter.saveToFiles($0) } } label: {
                                Label("Save to Files", systemImage: "folder")
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1).minimumScaleFactor(0.8)
                                    .frame(maxWidth: .infinity, minHeight: 40)
                            }
                        }
                        .buttonStyle(.bordered)
                        if working {
                            ProgressView("Making the pictures…").padding(.top, 4)
                        } else if !status.isEmpty {
                            Text(status).font(.footnote).multilineTextAlignment(.center)
                        }
                    }
                    .buttonBorderShape(.roundedRectangle(radius: 14))
                    .disabled(working || model.shareCount == 0)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } footer: {
                    Text("Share opens Instagram, Messages, AirDrop and more. Your original photo stays in the project.")
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                        .padding(.top, 8)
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

    private func row(_ title: String, _ subtitle: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
        .tint(.green)
    }

    /// Makes the pictures, then does `then` with them.
    private func run(_ then: @escaping ([URL]) -> Void) {
        working = true
        status = ""
        model.makeShareFiles { files in
            working = false
            if files.isEmpty {
                status = "The pictures couldn't be made."
            } else {
                then(files)
            }
        }
    }
}

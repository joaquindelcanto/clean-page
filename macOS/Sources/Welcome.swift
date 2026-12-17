import SwiftUI
import AppKit

/// The guide shown when the photo list is empty, and from Help > How to Use Clean Page.
struct WelcomeView: View {
    @EnvironmentObject var model: AppModel
    var inSheet = false

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                content
                    .frame(maxWidth: 660)
                    .padding(.horizontal, 32)
                    .padding(.vertical, 28)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
        }
    }

    private var content: some View {
        VStack(spacing: 26) {
            header
            BeforeAfter()
            steps
            actions
            tips
            Label("Works offline. Your photos never leave this Mac.", systemImage: "lock")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var header: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 52, height: 52)
                Text("Clean Page")
                    .font(.system(size: 30, weight: .semibold))
            }
            Text("Turns phone photos of your drawings into clean, bright images, ready to share or print.")
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var steps: some View {
        HStack(alignment: .top, spacing: 22) {
            Step(number: 1, title: "Add photos",
                 text: "Drop photos or a whole folder here, or click Choose Photos.")
            Step(number: 2, title: "Check each one",
                 text: "The page is straightened, whitened and framed for you. Fine-tune anything on the right.")
            Step(number: 3, title: "Share / Export",
                 text: "Share the clean copies, or export them to Pictures › Clean Page or another folder. Your own photo files are never changed.")
        }
    }

    private var actions: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Button {
                    choosePhotos()
                } label: {
                    Text("Choose Photos…").padding(.horizontal, 10)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                if inSheet {
                    Button("Done") { model.showGuide = false }
                        .controlSize(.large)
                        .keyboardShortcut(.cancelAction)
                }
            }
            if !inSheet {
                Text("or drop them anywhere in this window")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var tips: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("For the best results")
                .font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                GridRow {
                    Tip(symbol: "sun.max", text: "Shoot in soft, even daylight, without flash.")
                    Tip(symbol: "camera", text: "Hold the phone straight above the page.")
                }
                GridRow {
                    Tip(symbol: "viewfinder", text: "Fit the whole page in the frame.")
                    Tip(symbol: "rectangle.portrait", text: "Lay the page flat on a darker surface.")
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
    }

    private func choosePhotos() {
        if inSheet {
            model.showGuide = false
            DispatchQueue.main.async { model.showOpenPanel() }
        } else {
            model.showOpenPanel()
        }
    }
}

/// One of the artist's own pieces, as photographed and as Clean Page saves it.
private struct BeforeAfter: View {
    private static let before = WelcomeImage.load("welcome-before")
    private static let after = WelcomeImage.load("welcome-after")

    var body: some View {
        if let b = Self.before, let a = Self.after {
            HStack(spacing: 18) {
                picture(b, caption: "Your photo")
                Image(systemName: "arrow.right")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                picture(a, caption: "After Clean Page")
            }
        }
    }

    private func picture(_ image: NSImage, caption: String) -> some View {
        VStack(spacing: 8) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(height: 210)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
            Text(caption)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

enum WelcomeImage {
    static func load(_ name: String) -> NSImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "jpg") else { return nil }
        return NSImage(contentsOf: url)
    }
}

private struct Step: View {
    let number: Int
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(verbatim: String(number))
                    .font(.callout.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.accentColor))
                Text(title)
                    .font(.headline)
            }
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Tip: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(Color.accentColor)
                .frame(width: 18)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

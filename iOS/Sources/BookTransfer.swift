import SwiftUI
import UniformTypeIdentifiers

// Books on iPhone and iPad (Dec 20–21): sending a book file through the share menu, the questions and results
// when one is opened, and the build check's test. The rules themselves are shared with the Mac app:
// Shared/BookLibrary.swift and Shared/BookFile.swift.

extension PhotoItem: BookPageItem {}

extension AppModel: BookLibrary {
    var deviceName: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }

    func makePage(_ record: ProjectRecord) -> PhotoItem { PhotoItem(record: record) }

    func makeReceived(_ record: ProjectRecord, info: ReceivedStore.Info) -> PhotoItem {
        PhotoItem(record: record, receivedFolder: ReceivedStore.shared.folder(for: record.id), receivedInfo: info)
    }

    func pageArrived(_ page: PhotoItem) {
        watch(page)
        loadThumbnail(page)
    }

    func pictureArrived(_ page: PhotoItem) {
        bookPictures.forget(page.id)
        page.thumbnail = nil
        loadThumbnail(page)
    }
}

extension AppModel {

    /// Opens the share menu with a book file; sent to your own devices, the book remembers the version sent.
    func sendBook(_ bookID: UUID, forOthers: Bool) {
        makeBookFile(bookID, forOthers: forOthers) { url, version in
            guard let url else {
                self.message = "The book file couldn't be made. Is the iPhone full?"
                ProblemLog.note("Couldn't make a book file")
                return
            }
            Presenter.share([url]) { completed in
                if completed && !forOthers { self.updateBook(bookID) { $0.exchanged = version } }
            }
        }
    }

}

/// The questions and results of opening a book file, and the "working on it" card. Attached to the home screen
/// and to the open book; only the one on top (`active`) shows them.
struct BookTransferAlerts: ViewModifier {
    @EnvironmentObject var model: AppModel
    let active: Bool

    func body(content: Content) -> some View {
        content
            .alert(alertTitle, isPresented: Binding(get: { active && model.bookAlert != nil }, set: { if !$0 { model.bookAlert = nil } }),
                   presenting: model.bookAlert) { alert in
                switch alert {
                case .isThisYou(let imp):
                    Button("Yes, It's Mine") { model.answerIsThisYou(imp, yes: true) }
                    Button("No, Someone Else") { model.answerIsThisYou(imp, yes: false) }
                case .conflict(let imp):
                    Button("Replace with This Version") { model.resolveConflict(imp, replace: true) }
                    Button("Keep Both") { model.resolveConflict(imp, replace: false) }
                    Button("Cancel", role: .cancel) { try? FileManager.default.removeItem(at: imp.url) }
                case .done(_, _, let undo):
                    Button("OK", role: .cancel) {}
                    if let undo { Button("Undo") { model.undoImport(undo) } }
                }
            } message: { alert in
                Text(messageText(alert))
            }
            .overlay {
                if active, let busy = model.bookBusy {
                    ProgressView(busy)
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
    }

    private func messageText(_ alert: BookAlert) -> String {
        switch alert {
        case .isThisYou(let imp):
            let name: String = imp.manifest.from.name
            let who: String = name.isEmpty ? "another Clean Page" : name + "'s Clean Page"
            let device: String = imp.manifest.device ?? "device"
            var t: String = "“" + imp.title + "” came from " + who
            t += ", with the original photos. Is it you, on another " + device + "? "
            t += "Your own books stay editable; someone else's go to Books Shared With You."
            return t
        case .conflict(let imp):
            let here: String = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
            let device: String = imp.manifest.device ?? "device"
            let there: String = device == here ? "other " + device : device
            var t: String = "“" + imp.title + "” was changed on this " + here
            t += " and on the " + there + " since it was last sent."
            return t
        case .done(_, let message, _):
            return message
        }
    }

    private var alertTitle: String {
        switch model.bookAlert {
        case .isThisYou: return "Is This Your Book?"
        case .conflict: return "Changed on Both Devices"
        case .done(let title, _, _): return title
        case nil: return ""
        }
    }
}

// MARK: the build check's test of book files (screenshots only)

extension AppModel {
    /// `-CPBooks shared|sharedbook|again|conflict|askyou`: sends a sample book and opens the file again, as if it had
    /// arrived, so the build check can photograph each case. Returns false for the other screens.
    func bookFileTest(_ screen: String, a: BookRecord, b: BookRecord) -> Bool {
        let d = UserDefaults.standard
        func asSomeoneElse(_ make: () -> Void) {
            // made-up sender (never the owner's details: the build logs are public)
            let realID = Library.id, realProfile = ArtistProfile.current
            d.set(UUID().uuidString, forKey: "libraryID")
            ArtistProfile.current = ArtistProfile(name: "Sam Rivera", link: "instagram.com/samdraws", email: "")
            make()                                   // the sender is read straight away
            d.set(realID.uuidString, forKey: "libraryID")
            ArtistProfile.current = realProfile
        }
        switch screen {
        case "shared", "sharedbook":
            asSomeoneElse {
                makeBookFile(b.id, forOthers: true) { url, _ in
                    guard let url else { return }
                    self.books.removeAll { $0.id == b.id }          // this device never had Sam's book
                    self.openBookFile(url)
                    if screen == "sharedbook" {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.bookAlert = nil; self.openBook = b.id }
                    }
                }
            }
        case "again":
            makeBookFile(a.id, forOthers: false) { url, _ in if let url { self.openBookFile(url) } }
        case "conflict":
            makeBookFile(a.id, forOthers: false) { url, _ in
                guard let url else { return }
                self.updateBook(a.id) { $0.title = "Spring Studies, Revised"; $0.exchanged = "older" }
                self.openBookFile(url)
            }
        case "askyou":
            asSomeoneElse {
                makeBookFile(a.id, forOthers: false) { url, _ in
                    guard let url else { return }
                    self.books.removeAll { $0.id == a.id }
                    self.openBookFile(url)
                }
            }
        default:
            return false
        }
        return true
    }
}

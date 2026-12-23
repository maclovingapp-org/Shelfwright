import AppKit
import ShelfwrightCore
import SwiftUI

/// The book context menu, used on the shelf, the list and the card.
struct BookContextMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let ids: [BookID]

    var body: some View {
        let books = ids.compactMap { model.books[$0] }
        if let book = books.first {
            if books.count == 1 {
                Button("Read") { ReaderOpener.open(book.id, model: model) }
                Button("Show in Finder") { model.revealInFinder(book) }
                Divider()
                Button("Edit Details…") { model.selection = [book.id]; model.showCard = true; model.isEditingCard = true }
                Button("Look Up on Open Library…") { model.lookupBook = book.id }
            } else {
                Button("Edit \(books.count) Books…") { model.selection = Set(ids); model.showCard = true; model.batchEditing = true }
            }
            if books.contains(where: { $0.file(.epub) != nil }) {
                Button(books.count == 1 ? "Write Details into File" : "Write Details into Files") { model.writeDetails(ids) }
            }
            if books.count == 1 {
                ConvertMenu(book: book)
            }
            if !model.devices.readers.isEmpty {
                Menu("Send to") {
                    ForEach(model.devices.readers) { d in Button(d.name) { model.send(ids, to: d) } }
                }
            }
            Menu("Add to Collection") {
                ForEach(model.collections) { c in Button(c.name) { model.addToCollection(c.id, ids) } }
                if !model.collections.isEmpty { Divider() }
                Button("New Collection…") {
                    TextPrompt.ask(title: "New Collection", message: "", placeholder: "Name", action: "Create") { model.createCollection(named: $0, with: ids) }
                }
            }
            if case .collection(let cid) = model.place {
                Button("Remove from Collection") { model.removeFromCollection(cid, ids) }
            }
            Divider()
            Button(books.count == 1 ? "Remove from Library…" : "Remove \(books.count) Books from Library…") {
                BookActions.confirmRemove(ids, model: model)
            }
        }
    }
}

struct ConvertMenu: View {
    @Environment(AppModel.self) private var model
    let book: Book

    var body: some View {
        Menu("Convert") {
            Button("To EPUB") { model.convert(book.id, to: .epub) }
                .disabled(book.file(.mobi) == nil && book.file(.azw3) == nil)
            Button("To PDF") { model.convert(book.id, to: .pdf) }
                .disabled(book.file(.epub) == nil && book.file(.cbz) == nil)
            Button("To MOBI (for Kindle)") { model.convert(book.id, to: .mobi) }
                .disabled(book.file(.epub) == nil)
            Divider()
            Button("Tidy This EPUB") { model.tidy(book.id) }
                .disabled(book.file(.epub) == nil)
        }
        .disabled(book.isProtected)
    }
}

@MainActor
enum BookActions {
    static func confirmRemove(_ ids: [BookID], model: AppModel) {
        guard !ids.isEmpty else { return }
        let books = ids.compactMap { model.books[$0] }
        let managed = books.contains { $0.files.contains(where: \.isManaged) }
        let title = books.count == 1 ? "Remove “\(books[0].title)” from your library?" : "Remove \(books.count) books from your library?"
        let message = managed
            ? "Files in Shelfwright's library folder go to the Trash, where you can still get them back. Files you left in their own folders aren't touched."
            : "Their files stay where they are."
        TextPrompt.confirm(title: title, message: message, action: "Remove") { model.removeBooks(ids) }
    }
}

/// Opens a book in a reader window, or explains why it can't.
@MainActor
enum ReaderOpener {
    static var openWindow: OpenWindowAction?

    static func open(_ id: BookID, model: AppModel) {
        guard let book = model.books[id] else { return }
        if book.isProtected {
            model.explainProtection(book)
            return
        }
        openWindow?(id: "reader", value: id)
    }
}

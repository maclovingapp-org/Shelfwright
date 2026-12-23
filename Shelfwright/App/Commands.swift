import ShelfwrightCore
import SwiftUI

/// The menu bar: every command with its shortcut.
struct LibraryCommands: Commands {
    let model: AppModel
    @FocusedValue(\.reader) private var reader

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add Books…") { NSApp.sendAction(#selector(AppDelegate.addBooks(_:)), to: nil, from: nil) }
                .keyboardShortcut("o")
            Button("Import calibre Library…") { NSApp.sendAction(#selector(AppDelegate.importCalibre(_:)), to: nil, from: nil) }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            Button("Watch a Folder…") { NSApp.sendAction(#selector(AppDelegate.chooseWatchFolder(_:)), to: nil, from: nil) }
            Divider()
            Button("New Collection…") {
                TextPrompt.ask(title: "New Collection", message: "", placeholder: "Name", action: "Create") {
                    model.createCollection(named: $0, with: Array(model.selection))
                }
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Add E-reader…") { NSApp.sendAction(#selector(AppDelegate.addReader(_:)), to: nil, from: nil) }
        }

        CommandGroup(after: .textEditing) {
            Button("Find") {
                if let reader { reader.sidebar = .search } else { model.searchFocusRequest += 1 }
            }
            .keyboardShortcut("f")
        }

        CommandGroup(replacing: .sidebar) {
            Button(model.showSidebar ? "Hide Sidebar" : "Show Sidebar") { model.showSidebar.toggle() }
                .keyboardShortcut("s", modifiers: [.command, .control])
            Button(model.showCard ? "Hide Catalogue Card" : "Show Catalogue Card") { model.showCard.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
            Divider()
            Button("as Shelf") { model.viewMode = .shelf }.keyboardShortcut("1")
            Button("as List") { model.viewMode = .list }.keyboardShortcut("2")
            Picker("Shelf Shows", selection: Binding(get: { model.shelfStyle }, set: { model.shelfStyle = $0 })) {
                Text("Spines").tag(ShelfStyle.spines)
                Text("Covers").tag(ShelfStyle.covers)
            }
            Picker("Shelve By", selection: Binding(get: { model.grouping }, set: { model.grouping = $0 })) {
                ForEach(Grouping.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Sort By", selection: Binding(get: { model.sort }, set: { model.sort = $0 })) {
                ForEach(SortKey.allCases) { Text($0.title).tag($0) }
            }
            Divider()
            Menu("Text Size") {
                Button("Bigger") { model.textSize = TextSize(rawValue: min(2, model.textSize.rawValue + 1)) ?? .larger }
                    .keyboardShortcut("+")
                Button("Smaller") { model.textSize = TextSize(rawValue: max(-1, model.textSize.rawValue - 1)) ?? .small }
                    .keyboardShortcut("-")
                Button("Standard Size") { model.textSize = .standard }
                    .keyboardShortcut("0")
            }
            Divider()
        }

        CommandMenu("Go") {
            Button("All Books") { model.place = .all }.keyboardShortcut("1", modifiers: [.command, .option])
            Button("Reading Now") { model.place = .reading }.keyboardShortcut("2", modifiers: [.command, .option])
            Button("Recently Added") { model.place = .recent }.keyboardShortcut("3", modifiers: [.command, .option])
            Button("Authors") { model.place = .authors }.keyboardShortcut("4", modifiers: [.command, .option])
            Button("Series") { model.place = .series }.keyboardShortcut("5", modifiers: [.command, .option])
            Button("Tags") { model.place = .tags }.keyboardShortcut("6", modifiers: [.command, .option])
            Divider()
            Button("Possible Duplicates") { model.place = .duplicates }
            Button("Missing Covers") { model.place = .missingCovers }
            Button("Missing Details") { model.place = .missingDetails }
        }

        CommandMenu("Book") {
            let ids = Array(model.selection)
            let one = ids.count == 1 ? model.books[ids[0]] : nil
            Button("Read") { if let one { ReaderOpener.open(one.id, model: model) } }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(one == nil || one?.isProtected == true)
            Button("Edit Details…") { model.showCard = true; model.isEditingCard = one != nil }
                .keyboardShortcut("e")
                .disabled(ids.isEmpty)
            Button("Look Up on Open Library…") { if let one { model.lookupBook = one.id } }
                .keyboardShortcut("l")
                .disabled(one == nil)
            Button(ids.count > 1 ? "Write Details into Files" : "Write Details into File") { model.writeDetails(ids) }
                .keyboardShortcut("w", modifiers: [.command, .option])
                .disabled(ids.isEmpty)
            Divider()
            Button("Convert to EPUB") { if let one { model.convert(one.id, to: .epub) } }
                .disabled(one == nil || (one?.file(.mobi) == nil && one?.file(.azw3) == nil) || one?.isProtected == true)
            Button("Convert to PDF") { if let one { model.convert(one.id, to: .pdf) } }
                .disabled(one == nil || (one?.file(.epub) == nil && one?.file(.cbz) == nil) || one?.isProtected == true)
            Button("Tidy EPUB") { if let one { model.tidy(one.id) } }
                .disabled(one?.file(.epub) == nil || one?.isProtected == true)
            Menu("Send to") {
                ForEach(model.devices.readers) { d in
                    Button(d.name) { model.send(ids, to: d) }
                }
            }
            .disabled(ids.isEmpty || model.devices.readers.isEmpty)
            Divider()
            Button("Show in Finder") { if let one { model.revealInFinder(one) } }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(one == nil)
            Button("Remove from Library…") { BookActions.confirmRemove(ids, model: model) }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(ids.isEmpty)
        }

        CommandMenu("Reader") {
            Button("Next Page") { reader?.next() }
                .disabled(reader == nil)
            Button("Previous Page") { reader?.previous() }
                .disabled(reader == nil)
            Button("Next Chapter") { reader?.nextChapter() }.keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(reader == nil)
            Button("Previous Chapter") { reader?.previousChapter() }.keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(reader == nil)
            Divider()
            Button("Bookmark Page") { reader?.toggleBookmark() }.keyboardShortcut("d")
                .disabled(reader == nil)
            Button("Highlight Selection") { reader?.highlightSelection() }.keyboardShortcut("h", modifiers: [.command, .control])
                .disabled(reader?.selection == nil)
            Button("Add Note to Selection") { reader?.addNoteToSelection() }.keyboardShortcut("n", modifiers: [.command, .control])
                .disabled(reader?.selection == nil)
            Divider()
            Button("Show Contents") { reader?.sidebar = .contents }.keyboardShortcut("t", modifiers: [.command, .option])
                .disabled(reader == nil)
            Button("Bigger Text") { if let r = reader { r.settings.fontSize = min(220, r.settings.fontSize + 10) } }
                .keyboardShortcut("+", modifiers: [.command, .shift])
                .disabled(reader == nil)
            Button("Smaller Text") { if let r = reader { r.settings.fontSize = max(70, r.settings.fontSize - 10) } }
                .keyboardShortcut("-", modifiers: [.command, .shift])
                .disabled(reader == nil)
        }
    }
}

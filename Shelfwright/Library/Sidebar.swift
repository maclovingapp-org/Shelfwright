import ShelfwrightCore
import SwiftUI

/// The index on the left: places, browsing, collections, saved searches, checks and e-readers.
struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                section("Library") {
                    row(.all, "All Books", .shelf)
                    row(.reading, "Reading Now", .read)
                    row(.recent, "Recently Added", .clock)
                }
                section("Browse") {
                    row(.authors, "Authors", .author)
                    row(.series, "Series", .series)
                    row(.tags, "Tags", .tag)
                }
                section("Collections", add: {
                    TextPrompt.ask(title: "New Collection", message: "Collections hold any books you choose. Drag books onto one to add them.", placeholder: "Name", action: "Create") {
                        model.createCollection(named: $0, with: Array(model.selection))
                    }
                }, addLabel: "New Collection") {
                    if model.collections.isEmpty {
                        hint("Group books your own way. Click + to start.")
                    }
                    ForEach(model.collections) { c in
                        row(.collection(c.id), c.name, .collection)
                            .dropDestination(for: String.self) { items, _ in
                                let ids = items.flatMap(BookDrag.ids)
                                guard !ids.isEmpty else { return false }
                                model.addToCollection(c.id, ids)
                                return true
                            }
                            .contextMenu {
                                Button("Rename…") {
                                    TextPrompt.ask(title: "Rename Collection", message: "", placeholder: "Name", initial: c.name, action: "Rename") {
                                        model.renameCollection(c.id, to: $0)
                                    }
                                }
                                if !model.selection.isEmpty {
                                    Button("Add Selected Books") { model.addToCollection(c.id, Array(model.selection)) }
                                }
                                Divider()
                                Button("Delete Collection…") {
                                    TextPrompt.confirm(title: "Delete “\(c.name)”?", message: "The books stay in your library.", action: "Delete") {
                                        model.deleteCollection(c.id)
                                    }
                                }
                            }
                    }
                }
                if !model.savedSearches.isEmpty {
                    section("Saved Searches") {
                        ForEach(model.savedSearches) { s in
                            row(.saved(s.id), s.name, .savedSearch)
                                .help(s.query)
                                .contextMenu {
                                    Button("Delete Saved Search") { model.deleteSavedSearch(s.id) }
                                }
                        }
                    }
                }
                section("Checks") {
                    row(.duplicates, "Possible Duplicates", .duplicates)
                    row(.missingCovers, "Missing Covers", .missingCover)
                    row(.missingDetails, "Missing Details", .missingDetails)
                    if (model.count(for: .protected) ?? 0) > 0 {
                        row(.protected, "Protected", .lock)
                    }
                }
                section("E-readers") {
                    ForEach(model.devices.readers) { device in
                        row(.device(device.id), device.name, .device, trailing: {
                            Button {
                                try? model.devices.eject(device)
                                if model.place == .device(device.id) { model.place = .all }
                            } label: { GlyphView(.eject, size: 13) }
                                .buttonStyle(SWIconButtonStyle(size: 22))
                                .accessibilityLabel("Eject \(device.name)")
                                .help("Eject")
                        })
                        .dropDestination(for: String.self) { items, _ in
                            let ids = items.flatMap(BookDrag.ids)
                            guard !ids.isEmpty else { return false }
                            model.send(ids, to: device)
                            return true
                        }
                    }
                    ForEach(model.devices.waiting, id: \.url) { candidate in
                        VStack(alignment: .leading, spacing: Space.xs) {
                            HStack(spacing: Space.s) {
                                GlyphView(.device, size: 15, color: Palette.ink3)
                                Text(candidate.name).swFont(.sidebar).foregroundStyle(Palette.ink2)
                            }
                            Button("Allow Access…") { DevicePicker.allow(candidate.url, model: model) }
                                .buttonStyle(SWButtonStyle(kind: .secondary, compact: true))
                                .padding(.leading, 23)
                                .help("Shelfwright needs your permission once to read and write books on this disk.")
                        }
                        .padding(.horizontal, Space.s)
                        .padding(.vertical, Space.xs)
                    }
                    if model.devices.readers.isEmpty && model.devices.waiting.isEmpty {
                        hint("Connect a Kobo, Kindle or PocketBook with a cable.")
                    }
                }
            }
            .padding(.top, 46)   // the window buttons sit above
            .padding(.horizontal, Space.s + 2)
            .padding(.bottom, Space.xl)
        }
        .scrollIndicators(.automatic)
        .background(Palette.sidebar.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Library index")
    }

    private func section<Content: View>(_ title: String, add: (() -> Void)? = nil, addLabel: String = "", @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                Text(title)
                    .swFont(.section)
                    .foregroundStyle(Palette.ink3)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let add {
                    Button(action: add) { GlyphView(.add, size: 12) }
                        .buttonStyle(SWIconButtonStyle(size: 20))
                        .accessibilityLabel(addLabel)
                        .help(addLabel)
                }
            }
            .padding(.horizontal, Space.s)
            .padding(.bottom, Space.xs)
            content()
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .swFont(.caption)
            .foregroundStyle(Palette.ink3)
            .padding(.horizontal, Space.s)
            .padding(.vertical, Space.xxs)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ place: Place, _ title: String, _ glyph: Glyph) -> some View {
        row(place, title, glyph, trailing: { EmptyView() })
    }

    private func row<Trailing: View>(_ place: Place, _ title: String, _ glyph: Glyph, @ViewBuilder trailing: () -> Trailing) -> some View {
        SidebarRow(place: place, title: title, glyph: glyph, count: model.count(for: place), trailing: AnyView(trailing()))
    }
}

struct SidebarRow: View {
    @Environment(AppModel.self) private var model
    let place: Place
    let title: String
    let glyph: Glyph
    let count: Int?
    let trailing: AnyView
    @State private var hovering = false

    var body: some View {
        let selected = model.place == place
        Button {
            model.place = place
        } label: {
            HStack(spacing: Space.s) {
                GlyphView(glyph, size: 15, color: selected ? Palette.accentText : Palette.ink2)
                Text(title)
                    .swFont(.sidebar)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Spacer(minLength: Space.xs)
                if let count, count > 0 {
                    Text(count.formatted())
                        .swFont(.micro)
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink3)
                }
                trailing
            }
            .padding(.horizontal, Space.s)
            .frame(minHeight: 28)
            .background {
                RoundedRectangle(cornerRadius: Radius.control)
                    .fill(selected ? Palette.selectedRow : (hovering ? Palette.hover.opacity(0.7) : .clear))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityValue(count.map { "\($0) books" } ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Books dragged inside Shelfwright travel as "shelfwright-books:1,2,3".
enum BookDrag {
    static func string(_ ids: [BookID]) -> String { "shelfwright-books:" + ids.map(String.init).joined(separator: ",") }
    static func ids(_ string: String) -> [BookID] {
        guard string.hasPrefix("shelfwright-books:") else { return [] }
        return string.dropFirst("shelfwright-books:".count).split(separator: ",").compactMap { BookID($0) }
    }
}

/// Asks once for access to a reader's disk (the sandbox needs the person to pick it).
@MainActor
enum DevicePicker {
    static func allow(_ volume: URL?, model: AppModel) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Allow"
        panel.message = "Choose the e-reader's disk so Shelfwright can send books to it."
        panel.directoryURL = volume
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            if let device = model.devices.allow(url) {
                model.place = .device(device.id)
                model.banner = Banner(text: "Shelfwright can now send books to \(device.name).", tone: .success)
            } else {
                model.alert = AlertContent(title: "That doesn't look like an e-reader",
                                           message: "Shelfwright recognises Kobo, Kindle and PocketBook readers, and other readers with a Books or documents folder.")
            }
        }
    }
}

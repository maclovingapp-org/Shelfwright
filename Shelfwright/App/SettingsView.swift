import MaclovingOnboarding
import ShelfwrightCore
import SwiftUI

/// Settings, in Shelfwright's look.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var tab: Tab = .library

    enum Tab: String, CaseIterable { case library, reading, readers, general }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SWSegmented(options: [(Tab.library, "Library", Glyph.shelf), (.reading, "Reading", .read), (.readers, "E-readers", .device), (.general, "General", .card)],
                        selection: $tab, label: "Settings section")
                .frame(maxWidth: .infinity)
                .padding(.top, Space.l)
                .padding(.bottom, Space.m)
            Rule()
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    switch tab {
                    case .library: LibrarySettings()
                    case .reading: ReadingSettings()
                    case .readers: ReaderDeviceSettings()
                    case .general: GeneralSettings()
                    }
                }
                .padding(Space.xl)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 560, height: 470)
        .background(Palette.wall)
        .foregroundStyle(Palette.ink)
    }
}

struct SettingsSection<Content: View>: View {
    let title: String
    var note: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(title).swFont(.shelfLabel).tracking(0.5).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            content
            if let note {
                Text(note).swFont(.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct LibrarySettings: View {
    @Environment(AppModel.self) private var model
    @State private var mode: ImportMode = .copy
    @State private var watching = Prefs.defaults.bool(forKey: Prefs.Key.watchEnabled)

    var body: some View {
        SettingsSection(title: "Library folder", note: model.usesDefaultLibraryFolder
            ? "Books are kept inside Shelfwright's own folder. Choose a folder to keep them where you can see them, for example in Documents or on an external disk."
            : "Books are organised in Author/Title folders here.") {
            HStack(spacing: Space.s) {
                GlyphView(.folder, size: 15, color: Palette.ink2)
                Text(model.usesDefaultLibraryFolder ? "Inside Shelfwright" : (model.libraryFolder?.path(percentEncoded: false) ?? ""))
                    .swFont(.body).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Choose Folder…") { chooseLibraryFolder() }.buttonStyle(.swSecondary)
                    .disabled(model.isFixtureLibrary)
                    .help(model.isFixtureLibrary ? "The sample library can't be moved." : "Shelfwright copies your books there and uses it from now on.")
            }
        }
        SettingsSection(title: "When adding books", note: mode == .copy
            ? "A copy goes into the library folder, sorted by author and title. The file you added is left alone."
            : "Files stay in their own folders. If you move or delete them, Shelfwright can't open them.") {
            SWSegmented(options: [(ImportMode.copy, "Copy into the library", nil), (.inPlace, "Leave them where they are", nil)], selection: $mode, label: "When adding books")
        }
        .onAppear { mode = model.importMode }
        .onChange(of: mode) { _, m in model.importMode = m }
        SettingsSection(title: "Watched folder", note: "New books saved in this folder, for example your Downloads, are added on their own.") {
            Toggle("Add books saved in a folder", isOn: $watching)
                .toggleStyle(SWSwitchStyle())
                .swFont(.control)
                .onChange(of: watching) { _, on in
                    if on && model.watchedFolder == nil {
                        NSApp.sendAction(#selector(AppDelegate.chooseWatchFolder(_:)), to: nil, from: nil)
                    } else {
                        Prefs.defaults.set(on, forKey: Prefs.Key.watchEnabled)
                        model.startWatching()
                    }
                }
            if let folder = model.watchedFolder {
                HStack {
                    Text(folder.path(percentEncoded: false)).swFont(.caption).foregroundStyle(Palette.ink2).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Change…") { NSApp.sendAction(#selector(AppDelegate.chooseWatchFolder(_:)), to: nil, from: nil) }
                        .buttonStyle(SWButtonStyle(kind: .secondary, compact: true))
                }
            }
        }
    }

    private func chooseLibraryFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use Folder"
        panel.message = "Choose a folder for your library. Shelfwright copies your books there."
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            model.moveLibrary(to: url)
        }
    }
}

struct ReadingSettings: View {
    @State private var settings = ReaderSettings.load()

    var body: some View {
        SettingsSection(title: "New reader windows", note: "Each book remembers its place. These settings apply to every book, and you can change them while reading with the Aa button.") {
            HStack(spacing: Space.s) {
                ForEach(ReaderTheme.allCases) { t in
                    Button { settings.theme = t } label: {
                        VStack(spacing: Space.xs) {
                            Text("Aa").font(.garamond(18, weight: 500)).foregroundStyle(t.ink)
                                .frame(width: 64, height: 44)
                                .background(RoundedRectangle(cornerRadius: Radius.control).fill(t.chrome))
                                .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(settings.theme == t ? Palette.accent : Palette.control, lineWidth: settings.theme == t ? 2 : 1))
                            Text(t.title).swFont(.caption).foregroundStyle(Palette.ink2)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(t.title) theme")
                    .accessibilityAddTraits(settings.theme == t ? .isSelected : [])
                }
            }
            Toggle("Use a dark theme when the Mac is in Dark Mode", isOn: $settings.followsAppearance).toggleStyle(SWCheckboxStyle()).swFont(.control)
            HStack {
                Text("Typeface").swFont(.control)
                Picker("Typeface", selection: $settings.font) { ForEach(ReaderFont.allCases) { Text($0.title).tag($0) } }
                    .labelsHidden().frame(width: 200)
            }
            HStack {
                Text("Layout").swFont(.control)
                SWSegmented(options: [(ReaderSettings.LayoutMode.paged, "Pages", nil), (.scroll, "Scroll", nil)], selection: $settings.layout, label: "Layout")
            }
        }
        .onChange(of: settings) { _, s in s.save() }
    }
}

struct ReaderDeviceSettings: View {
    @Environment(AppModel.self) private var model
    @State private var detect = Prefs.defaults.bool(forKey: Prefs.Key.detectReaders)

    var body: some View {
        SettingsSection(title: "E-readers", note: "Shelfwright notices Kobo, Kindle and PocketBook readers when they're plugged in. The first time, it asks you to allow access to the reader's disk.") {
            Toggle("Look for e-readers when disks are connected", isOn: $detect)
                .toggleStyle(SWSwitchStyle()).swFont(.control)
                .onChange(of: detect) { _, on in Prefs.defaults.set(on, forKey: Prefs.Key.detectReaders); model.devices.refresh() }
            Button("Add an E-reader by Hand…") { NSApp.sendAction(#selector(AppDelegate.addReader(_:)), to: nil, from: nil) }
                .buttonStyle(.swSecondary)
        }
        SettingsSection(title: "Formats", note: "Kobo and PocketBook get EPUB. Kindles get AZW3 or MOBI; EPUBs are converted to MOBI on the way. Comics go to Kindles as PDF. Protected books are only copied, never converted.") {
            EmptyView()
        }
        if !model.devices.readers.isEmpty {
            SettingsSection(title: "Allowed readers") {
                ForEach(model.devices.readers) { d in
                    HStack {
                        GlyphView(.device, size: 15, color: Palette.ink2)
                        Text(d.name).swFont(.body)
                        Text(d.kind.displayName).swFont(.caption).foregroundStyle(Palette.ink2)
                        Spacer()
                        Button("Forget") { model.devices.forget(d) }.buttonStyle(SWButtonStyle(kind: .quiet, compact: true))
                    }
                }
            }
        }
    }
}

struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @State private var covers = Prefs.defaults.bool(forKey: Prefs.Key.lookupCovers)

    var body: some View {
        @Bindable var model = model
        SettingsSection(title: "Text size", note: "Sizes the text in Shelfwright's windows. The reader has its own size.") {
            SWSegmented(options: TextSize.allCases.map { ($0, $0.label, nil) }, selection: $model.textSize, label: "Text size")
        }
        SettingsSection(title: "Open Library", note: "Shelfwright only goes online when you choose Look Up. It sends the book's ISBN, or its title and author, and nothing else.") {
            Toggle("Fetch covers when looking up", isOn: $covers)
                .toggleStyle(SWSwitchStyle()).swFont(.control)
                .onChange(of: covers) { _, on in Prefs.defaults.set(on, forKey: Prefs.Key.lookupCovers) }
        }
        SettingsSection(title: "Welcome") {
            Button("Show the Welcome Again") {
                MaclovingOnboarding.show(style: ShelfwrightOnboarding.style) { ShelfwrightOnboarding.pages(model: model) }
            }
            .buttonStyle(.swSecondary)
        }
    }
}

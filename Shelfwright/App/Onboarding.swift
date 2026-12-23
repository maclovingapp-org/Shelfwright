import MaclovingOnboarding
import ShelfwrightCore
import SwiftUI

/// First-run onboarding: the shared Macloving template in Shelfwright's look (its own fonts,
/// colours and buttons through the style hook). Three pages: what it does, where books live, how to start.
@MainActor
enum ShelfwrightOnboarding {
    static var style: OnboardingStyle {
        var s = OnboardingStyle()
        s.titleFont = .custom(TypeFace.garamond(weight: 500).postScriptName(), size: 32, relativeTo: .largeTitle)
        s.messageFont = .custom(TypeFace.jost().postScriptName(), size: 15, relativeTo: .title3)
        s.itemTitleFont = .custom(TypeFace.jost(weight: 600).postScriptName(), size: 13.5, relativeTo: .headline)
        s.bodyFont = .custom(TypeFace.jost().postScriptName(), size: 13, relativeTo: .body)
        s.noteFont = .custom(TypeFace.jost().postScriptName(), size: 12, relativeTo: .callout)
        s.keyFont = .custom(TypeFace.jost(weight: 500).postScriptName(), size: 15, relativeTo: .title2)
        s.primaryText = Palette.ink
        s.secondaryText = Palette.ink2
        s.accent = Palette.accent
        s.groupBackground = Palette.card
        s.separator = Palette.rule
        s.cornerRadius = Radius.card
        s.background = AnyView(Palette.wall)
        s.primaryButton = OnboardingButtonStyle(SWButtonStyle(kind: .primary))
        s.secondaryButton = OnboardingButtonStyle(SWButtonStyle(kind: .quiet))
        return s
    }

    @OnboardingBuilder
    static func pages(model: AppModel) -> [OnboardingPage] {
        OnboardingPage.welcome(
            title: "Welcome to Shelfwright",
            message: "One tidy library for your EPUB, PDF, MOBI, AZW3 and comic files, with a reader, format conversion, and sending to your e-reader."
        ) {
            OnboardingShelf()
        }
        OnboardingPage.custom(
            id: "library-folder",
            title: "Where your books live",
            message: "Shelfwright keeps a copy of each book you add, sorted by author and title."
        ) {
            LibraryFolderChoice(model: model)
        }
        OnboardingPage.done(
            title: "Add your first books",
            message: "Drag books onto the Shelfwright window, or choose File › Add Books (⌘O). Coming from calibre? Choose File › Import calibre Library. Shelfwright reads it and never changes it.",
            finishTitle: "Open Shelfwright"
        )
    }
}

/// A small working piece of the shelf: real spines and a face-out cover, drawn the way the library draws them.
struct OnboardingShelf: View {
    private let samples: [(String, String, Int)] = [
        ("Emma", "Jane Austen", 0x8E2B25), ("Middlemarch", "George Eliot", 0x2F5F5B), ("Persuasion", "Jane Austen", 0xC38B2C),
        ("Cranford", "Elizabeth Gaskell", 0x26313F), ("Villette", "Charlotte Brontë", 0x6B4E7A), ("Shirley", "Charlotte Brontë", 0x3F6E46),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(samples.enumerated()), id: \.offset) { i, s in
                    let book = Book(id: BookID(i), uuid: "sample-\(i)", metadata: BookMetadata(title: s.0, authors: [s.1]), files: [],
                                    hasCover: false, spineColor: s.2, addedAt: .now, modifiedAt: .now)
                    if i == 0 {
                        CoverStandIn(book: book, height: 132).clipShape(RoundedRectangle(cornerRadius: Radius.cover))
                    } else {
                        SpineView(book: book, size: CGSize(width: [0, 26, 34, 24, 30, 36][i], height: [0, 124, 112, 130, 118, 126][i]))
                    }
                }
            }
            Rectangle().fill(Palette.ledge).frame(width: 300, height: Stroke.ledge)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.m)
        .accessibilityHidden(true)
    }
}

/// Choose a library folder, or keep books inside Shelfwright. Optional: Continue works either way.
struct LibraryFolderChoice: View {
    let model: AppModel
    @State private var chosen: URL?
    @State private var copying = true

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.s) {
                GlyphView(.folder, size: 16, color: Palette.ink2)
                Text(chosen?.path(percentEncoded: false) ?? (model.usesDefaultLibraryFolder ? "Inside Shelfwright (you can change this later)" : model.libraryFolder?.path(percentEncoded: false) ?? ""))
                    .swFont(.body)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("Choose Folder…") { choose() }.buttonStyle(.swSecondary)
            }
            .padding(Space.m)
            .background(RoundedRectangle(cornerRadius: Radius.card).fill(Palette.card))
            .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Palette.rule, lineWidth: Stroke.hairline))
            Toggle("Copy books into the library (recommended)", isOn: $copying)
                .toggleStyle(SWCheckboxStyle())
                .swFont(.control)
                .onChange(of: copying) { _, on in model.importMode = on ? .copy : .inPlace }
            Text(copying ? "The files you add stay untouched; Shelfwright works on its copies." : "Books stay in their own folders. Moving them later breaks the link.")
                .swFont(.caption)
                .foregroundStyle(Palette.ink2)
        }
        .onAppear { copying = model.importMode == .copy }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use Folder"
        panel.message = "Choose a folder for your library."
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            chosen = url
            model.moveLibrary(to: url)
        }
    }
}

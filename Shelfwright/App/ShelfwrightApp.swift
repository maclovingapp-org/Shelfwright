import MaclovingKit
import MaclovingOnboarding
import ShelfwrightCore
import SwiftUI

@main
struct ShelfwrightApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    // The app's one Macloving object. Access is decided at release (free or membership); keep it a
    // single constant here. Shelfwright works either way and never locks a person's books.
    @StateObject private var macloving = Macloving(appSlug: "shelfwright")
    @State private var model: AppModel

    init() {
        // Defaults must exist before the model reads them.
        Prefs.register()
        _model = State(initialValue: AppModel())
    }

    var body: some Scene {
        Window("Shelfwright", id: "library") {
            LibraryRoot(macloving: macloving)
                .environment(model)
                .environmentObject(macloving)
                .frame(minWidth: Metrics.minWindow.width, minHeight: Metrics.minWindow.height)
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unifiedCompact(showsTitle: false))
        .defaultSize(width: 1280, height: 820)
        .defaultLaunchBehavior(AppDelegate.isTesting ? .suppressed : .automatic)
        .commands {
            MaclovingCommands(macloving: macloving)
            MaclovingOnboardingCommand(style: ShelfwrightOnboarding.style) { ShelfwrightOnboarding.pages(model: model) }
            LibraryCommands(model: model)
        }

        WindowGroup("Reader", id: "reader", for: BookID.self) { $bookID in
            ReaderWindowRoot(bookID: bookID)
                .environment(model)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 980, height: 780)
        .commandsRemoved()

        Settings {
            SettingsView()
                .environment(model)
                .environment(\.textScale, model.textSize.scale)
        }
    }
}

/// The library window's root: starts the library once, shows onboarding the first time, and keeps
/// membership state (when Shelfwright is a membership app) in step.
struct LibraryRoot: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var macloving: Macloving

    var body: some View {
        LibraryWindow()
            .task {
                // Hosting unit tests: don't open the library, show onboarding or watch disks.
                if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
                ReaderOpener.openWindow = openWindow
                AppDelegate.model = model
                let launch = LaunchOptions.current
                await model.bootstrap(fixtures: launch.fixtures, profile: launch.journeys != nil ? "Shelfwright Journeys" : (launch.perf != nil ? "Shelfwright Perf" : nil))
                #if DEBUG
                await DebugHooks.run(launch, model: model)
                if let perf = launch.perf { await Performance.run(model: model, output: perf) }
                #endif
                if !launch.fixtures && launch.journeys == nil && launch.perf == nil && !launch.skipOnboarding {
                    MaclovingOnboarding.showIfNeeded(style: ShelfwrightOnboarding.style) { ShelfwrightOnboarding.pages(model: model) }
                }
            }
    }
}

/// Launch arguments. Debug builds understand -ShelfwrightFixtures (a generated sample library that
/// never touches real data), -ShelfwrightSnapshots <folder> and -ShelfwrightJourneys <folder>.
struct LaunchOptions {
    var fixtures = false
    var fixtureCount = 240
    var snapshots: URL?
    var journeys: URL?
    var perf: URL?
    var skipOnboarding = false

    static var current: LaunchOptions {
        var o = LaunchOptions()
        #if DEBUG
        let d = UserDefaults.standard
        o.fixtures = d.bool(forKey: "ShelfwrightFixtures")
        if d.integer(forKey: "ShelfwrightFixtureCount") > 0 { o.fixtureCount = d.integer(forKey: "ShelfwrightFixtureCount") }
        // A sandboxed app can only write inside its container: the folder name is used under its tmp folder
        // (~/Library/Containers/com.macloving.shelfwright/Data/tmp/<name>).
        let tmp = FileManager.default.temporaryDirectory
        o.snapshots = d.string(forKey: "ShelfwrightSnapshots").map { tmp.appendingPathComponent(($0 as NSString).lastPathComponent) }
        o.journeys = d.string(forKey: "ShelfwrightJourneys").map { tmp.appendingPathComponent(($0 as NSString).lastPathComponent) }
        o.perf = d.string(forKey: "ShelfwrightPerf").map { tmp.appendingPathComponent(($0 as NSString).lastPathComponent) }
        o.skipOnboarding = d.bool(forKey: "ShelfwrightSkipOnboarding") || o.snapshots != nil || o.journeys != nil || o.perf != nil
        #endif
        return o
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static var model: AppModel?

    /// The app is only the host of the unit tests: no window, no Dock icon.
    static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    func applicationWillFinishLaunching(_ notification: Notification) {
        if Self.isTesting { NSApp.setActivationPolicy(.prohibited) }
        BundledFonts.register()
        Prefs.register()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func application(_ application: NSApplication, open urls: [URL]) {
        // Files opened with Shelfwright (Open With, or dropped on the Dock icon) are added to the library.
        Task { @MainActor in
            for _ in 0..<50 where Self.model?.store == nil { try? await Task.sleep(for: .milliseconds(100)) }
            Self.model?.addBooks(urls)
        }
    }

    @objc func addBooks(_ sender: Any?) {
        guard let model = Self.model else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = []
        panel.prompt = "Add"
        panel.message = "Choose books (EPUB, PDF, MOBI, AZW3, CBZ) or folders of books."
        panel.begin { response in
            guard response == .OK else { return }
            model.addBooks(panel.urls)
        }
    }

    @objc func importCalibre(_ sender: Any?) {
        guard let model = Self.model else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Import"
        panel.message = "Choose your calibre library folder (the one with metadata.db). Shelfwright only reads it and never changes it."
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            model.importCalibre(url)
        }
    }

    @objc func chooseWatchFolder(_ sender: Any?) {
        guard let model = Self.model else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Watch"
        panel.message = "Books saved in this folder are added to your library on their own."
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            model.setWatchedFolder(url)
        }
    }

    @objc func addReader(_ sender: Any?) {
        guard let model = Self.model else { return }
        DevicePicker.allow(nil, model: model)
    }
}

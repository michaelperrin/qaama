import AppKit
import EditorKit
import LibraryKit
import SwiftUI

/// The keys of the app's settings, read with `@AppStorage` where they apply.
enum AppSettings {
    /// Show a card or a camera in the window as soon as it is plugged in.
    static let opensDevicesKey = "opensDevicesWhenPluggedIn"
    /// The app's appearance (`AppAppearance`), whatever the system's.
    static let appearanceKey = "appearance"
    /// Where the newest photos are in the grid (`ChronologicalOrder`), for every library.
    static let chronologicalOrderKey = "chronologicalOrder"
}

/// Light or dark for the whole app, or whatever the system uses.
///
/// Applied through `NSApp.appearance` rather than `preferredColorScheme`: the latter only reaches
/// the windows of the scene it is set in, not menus, alerts, open panels or the Settings window,
/// and it doesn't go back to the system's appearance once set.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: Self {
        self
    }

    var title: LocalizedStringKey {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// Makes every window of the app follow this choice; `nil` hands it back to the system.
    func apply() {
        NSApp.appearance = switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// The Settings window (Qaama › Settings…), one pane per tab.
struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                GeneralSettings()
            }
            Tab("Export", systemImage: "square.and.arrow.up") {
                ExportSettingsPane()
            }
        }
        .frame(width: 460)
    }
}

private struct GeneralSettings: View {
    @AppStorage(AppSettings.opensDevicesKey) private var opensDevices = true
    @AppStorage(AppSettings.appearanceKey) private var appearance = AppAppearance.system
    @AppStorage(AppSettings.chronologicalOrderKey) private var order = ChronologicalOrder.newestFirst
    @AppStorage(PhotosUse.key) private var photosUse = PhotosUse.undecided

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: $appearance) {
                    ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
                }
            }
            Section("Library") {
                Toggle("Use the Apple Photos library", isOn: Binding(get: { photosUse == .on }, set: { photosUse = $0 ? .on : .off }))
                    .help("Off, Qaama only shows your folders and leaves the Photos library alone. Nothing is deleted: its photos and what you did with them are back when you turn it on again.")
                Picker("Newest photos", selection: $order) {
                    Text("At the Top").tag(ChronologicalOrder.newestFirst)
                    Text("At the Bottom").tag(ChronologicalOrder.oldestFirst)
                }
                .help("Where the most recent photos show in every library sorted by date. At the bottom, as in Photos, a library opens on them. The Sort menu still turns one library the other way.")
            }
            Section("Import") {
                Toggle("Show a card or a camera when it is plugged in", isOn: $opensDevices)
                    .help("The window goes to the device in the sidebar, ready to import. A phone is never opened by itself.")
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Defaults for the photos that leave Qaama: the credits written into exported, dragged and shared files.
private struct ExportSettingsPane: View {
    @AppStorage(DefaultCredits.authorKey) private var author = ""
    @AppStorage(DefaultCredits.copyrightKey) private var copyright = ""

    var body: some View {
        Form {
            Section {
                TextField("Author", text: $author, prompt: Text("Your name"))
                TextField("Copyright", text: $copyright, prompt: Text("© \(String(Calendar.current.component(.year, from: .now))) Your Name"))
            } header: {
                Text("Credits")
            } footer: {
                Text("Written into the metadata of photos you export, drag or share, unless the export window sets its own. A JPEG or HEIC original dragged or shared without an edit gets them too, its image untouched; other originals leave unchanged.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }
}

#Preview {
    SettingsView()
}

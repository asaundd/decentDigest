import DigestCore
import SwiftData
import SwiftUI
import UIKit

@main
struct DecentDigestApp: App {
    private let container: ModelContainer
    private let refresher: NewsRefresher
    private let agenda: AgendaModel
    private let weather: WeatherModel
    private let preferences: DigestPreferences
    private let network = NetworkStatus()
    /// True in demo mode: sample content for screenshots, kept in memory (debug builds only).
    private let isDemo: Bool
    /// True when the saved data couldn't be opened: the app says so instead of showing an empty digest.
    private let storageFailed: Bool
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        // Edit Scheme › Run › Arguments: -demo fills the page with sample weather, events, to-dos,
        // news and episodes for screenshots. Nothing is read from or saved to the reader's data.
        if ProcessInfo.processInfo.arguments.contains("-demo") {
            // Tuesday, January 9 at 9:41 AM, to match the status bar in Apple's own screenshots.
            let morning = DateComponents(year: 2029, month: 1, day: 9, hour: 9, minute: 41)
            if let date = Calendar.current.date(from: morning) {
                AppClock.pin(to: date)
            }
            let defaults = UserDefaults(suiteName: "demo") ?? .standard
            defaults.removePersistentDomain(forName: "demo")
            let preferences = DigestPreferences(defaults: defaults)
            preferences.finishSetup()
            let container = DigestStore.previewContainer()
            self.isDemo = true
            self.storageFailed = false
            self.container = container
            self.refresher = NewsRefresher(container: container)
            self.preferences = preferences
            self.agenda = AgendaModel(source: SampleAgendaSource(), defaults: defaults)
            self.weather = WeatherModel(provider: DemoWeatherProvider(), places: SamplePlaces(), defaults: defaults)
            return
        }
        #endif
        isDemo = false
        preferences = DigestPreferences()
        var container: ModelContainer?
        #if DEBUG
        // Edit Scheme › Run › Arguments: -simulateStorageFailure shows the message below.
        let simulatesFailure = ProcessInfo.processInfo.arguments.contains("-simulateStorageFailure")
        #else
        let simulatesFailure = false
        #endif
        if !simulatesFailure {
            container = try? DigestStore.makeContainer()
        }
        storageFailed = container == nil
        // An empty store in memory, only so the app has something to hang the message on.
        let opened = container ?? (try! DigestStore.makeContainer(inMemory: true))
        self.container = opened
        self.refresher = NewsRefresher(container: opened)
        self.agenda = AgendaModel(source: EventKitSource())
        #if DEBUG
        // Until WeatherKit is turned on for the app's identifier, debug builds show sample weather
        // with a note saying so, so the layout can be checked on a device.
        let sampleOnFailure = true
        #else
        let sampleOnFailure = false
        #endif
        self.weather = WeatherModel(provider: WeatherKitSource(), places: LocationPlaces(), sampleOnFailure: sampleOnFailure)
        weather.deviceIsOffline = { [network] in network.isOffline }
    }

    var body: some Scene {
        WindowGroup {
            if storageFailed {
                StorageProblemView()
            } else {
                digest
            }
        }
        .modelContainer(container)
        .environment(network)
        .onChange(of: scenePhase) { _, phase in
            // Demo mode's sample content never reaches the reader's widget.
            guard phase == .background, !isDemo else { return }
            WidgetHandoff.publish(hasPlace: weather.hasPlaceSource)
        }
        // A new forecast goes to the widget at once, not only on leaving the app: iOS doesn't count
        // redraws asked for while the app is open.
        .onChange(of: weather.report?.fetchedAt) { _, fetchedAt in
            guard fetchedAt != nil, !weather.isSample, !isDemo else { return }
            WidgetHandoff.publish(hasPlace: weather.hasPlaceSource)
        }
    }

    private var digest: some View {
        DigestView(agenda: agenda, weather: weather, preferences: preferences, refresh: { [refresher, isDemo] force, kind in
            // Demo mode never fetches: its sample feeds aren't real.
            guard !isDemo else { return }
            await refresher.refresh(force: force, only: kind)
        })
        .onOpenURL { WidgetHandoff.open($0) }
    }
}

/// Shown instead of the digest when the saved data can't be opened, which should never happen.
/// Nothing is shown from memory, so nothing the reader does is lost on quit.
struct StorageProblemView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            LogoMark(color: Theme.logoButton)
                .frame(width: 44)
                .accessibilityHidden(true)
            Text("Decent digest couldn’t open its saved data.")
                .font(Theme.sectionTitleFont)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("Close the app and open it again. If this keeps happening, restart your device.")
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Theme.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Theme.page.ignoresSafeArea())
    }
}

/// Light, dark, or the device's setting, from Settings › Appearance. Set on the window, so sheets and
/// setup follow it too.
@MainActor
enum AppearanceStyle {
    static func apply(_ appearance: DigestPreferences.Appearance) {
        let style: UIUserInterfaceStyle = switch appearance {
        case .automatic: .unspecified
        case .light: .light
        case .dark: .dark
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                window.overrideUserInterfaceStyle = style
            }
        }
    }
}

#if DEBUG
/// Demo mode's weather: the sample forecast, with Apple's real credit in the footer when WeatherKit
/// is set up (the words "Apple Weather" otherwise), so screenshots show the page as it ships.
private struct DemoWeatherProvider: WeatherProvider {
    func report(latitude: Double, longitude: Double, now: Date) async throws -> WeatherReport {
        SampleDigest.weather(now: now)
    }

    func credit() async -> WeatherCredit? {
        #if canImport(WeatherKit)
        await WeatherKitSource().credit()
        #else
        .fallback
        #endif
    }
}
#endif

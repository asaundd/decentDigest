import Combine
import DigestCore
import EventKit
import SwiftData
import SwiftUI
import UIKit

/// The main screen: one quiet page with every section the user set up.
struct DigestView: View {
    /// Calendar and Reminders, read live.
    var agenda: AgendaModel
    /// The weather lines under the date.
    var weather: WeatherModel
    /// Which sections the reader set up, and whether setup is done.
    var preferences: DigestPreferences
    /// Fetches news and podcasts, or only one of them. `true` means the reader asked for it
    /// (pull to refresh, Refresh all, or News' Refresh).
    var refresh: @Sendable (Bool, SourceKind?) async -> Void = { _, _ in }
    var sectionOrder: [DigestSection] = DigestSection.allCases

    @Environment(\.scenePhase) private var scenePhase
    @Environment(NetworkStatus.self) private var network: NetworkStatus?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Query(sort: \SavedItem.savedAt, order: .reverse) private var saved: [SavedItem]
    @State private var panel: PanelRequest?
    @State private var showsWeatherSettings = false
    @State private var showsSettings = false
    /// Setup replayed from Start setup over in Settings.
    @State private var showsSetup = false
    /// Set when Start setup over closes Settings, so setup opens once Settings has gone.
    @State private var setupAfterSettings = false
    /// True while feeds are being checked, so News and Podcasts can say so.
    @State private var isRefreshing = false
    /// Set while only one list's feeds are checked (News' Refresh), so the other doesn't say so.
    @State private var refreshingOnly: SourceKind?
    /// Where the visible list ends on screen.
    @State private var listBottom: CGFloat = .infinity
    /// False until the launch animation lets the page show, whole.
    @State private var revealed = false
    /// The Settings button slides away while the reader scrolls down, and comes back on a scroll up
    /// or at the top of the page, so it never sits on what's being read.
    @State private var settingsButtonHidden = false
    /// The weekday's height at the top of the page, to center the Settings button on its first line.
    @State private var weekdayHeight: CGFloat = 52
    @ScaledMetric(relativeTo: .largeTitle) private var weekdayLineHeight: CGFloat = 52
    /// Where the page last turned between scrolling up and down.
    @State private var scrollTurn: CGFloat = 0
    /// How much of the launch logo is drawn, and whether it is still on screen.
    @State private var logoProgress: Double = 0
    @State private var logoOpacity: Double = 1
    @State private var showsLogo = false
    /// Empty space held at the foot of the page after a row near the bottom closes, so the page stays
    /// where it is instead of scrolling back. It goes once it is out of view.
    @State private var bottomSlack: CGFloat = 0
    /// A row closing asks the page to hold its place for a moment. It also keeps the last scroll
    /// position seen, outside of view state, so scrolling never redraws the page.
    @State private var scrollHold = ScrollHold()
    /// Set only to scroll an opened row into view, by offset. (Scrolling to a row by id made iOS keep
    /// that row's bottom pinned, so closing it later pulled the page back.)
    @State private var scrollPosition = ScrollPosition(idType: String.self)
    /// The date at the top of the page. Set again at midnight and on coming back to the app, so it
    /// changes with the day even while the page stays on screen.
    @State private var today = AppClock.now
    /// When the app last went to the background.
    @State private var leftAt: Date?
    /// Bumped to open the page fresh after a long time away: every section starts over, cards closed.
    @State private var pageEdition = 0
    /// The tap on a widget being answered, if any.
    @State private var arrival: WidgetArrival?
    /// Back sooner than this, the page is just as it was left, and new items wait for a pull to
    /// refresh. Away longer, it opens fresh, at the top, with new items in place.
    private static let freshAfter: TimeInterval = 30 * 60

    var body: some View {
        // A plain scrolling page. (A List re-measured expanded rows late, which made titles jump.)
        ScrollViewReader { _ in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                        .padding(.top, Theme.margin)
                        .digestRow()
                    ForEach(sectionOrder) { section in
                        if isShown(section) {
                            SectionRule(above: Theme.digestRuleAbove, below: Theme.digestRuleBelow)
                                .digestRow()
                            sectionView(section) { _, bottom in reveal(bottom: bottom) }
                        }
                    }
                    SectionRule(above: Theme.digestRuleAbove, below: Theme.digestRuleBelow)
                        .digestRow()
                    footer
                        .padding(.bottom, Theme.margin)
                        .digestRow()
                }
                .id(pageEdition)
                .opacity(revealed ? 1 : 0)
                .padding(.bottom, bottomSlack)
            }
            // The held space shrinks as soon as less of it is needed, so it never shows as a gap.
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.containerSize.height
                    - geometry.contentInsets.bottom - geometry.contentSize.height
            } action: { _, overhang in
                scrollHold.overhang = overhang
                trimSlack()
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y
            } action: { old, offset in
                scrollHold.offset = offset
                followScroll(from: old, to: offset)
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentInsets.top
            } action: { _, inset in
                scrollHold.topInset = inset
            }
            // The held space is trimmed only while the page is moving, so it never shifts the page
            // on its own: at the foot of the page, trimming it while still would snap the page down.
            .onScrollPhaseChange { _, phase in
                scrollHold.isScrolling = phase.isScrolling
                if phase == .tracking || phase == .interacting { scrollHold.touchedAt = .now }
                if phase.isScrolling { trimSlack() }
            }
            .scrollPosition($scrollPosition)
            .environment(\.scrollHold, scrollHold)
            .environment(\.widgetArrival, arrival)
            .onAppear {
                scrollHold.onHold = { holdPlace() }
                scrollHold.onMakeRoom = { holdPlace(room: $0) }
                scrollHold.scrollBy = { delta in
                    withAnimation(.easeInOut(duration: 0.25)) {
                        scrollPosition.scrollTo(y: scrollHold.offset + delta)
                    }
                }
            }
            // Pull to refresh on the digest only. Set here, on the page's own scroll view, so it
            // doesn't reach the scroll views in Settings and setup, where a pull down closes the sheet.
            .refreshable {
                await refreshAll()
            }
            .foregroundStyle(Theme.ink)
            .tint(Theme.accent)
            .background(
                LinearGradient(colors: [Theme.pageTintTop, Theme.pageTintBottom], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            )
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                listBottom = frame.maxY
                scrollHold.visibleTop = frame.minY
                scrollHold.visibleBottom = frame.maxY
            }
        }
        // Settings: the round logo button, pinned at the top right while the page scrolls under it.
        .overlay(alignment: .topTrailing) {
            SettingsButton { showsSettings = true }
                .padding(.trailing, Theme.margin)
                // Centered on the weekday's first line at the top of the page, and floating at that
                // same height when it comes back further down.
                .padding(.top, Theme.margin + max(0, min(weekdayHeight, weekdayLineHeight) / 2 - 22))
                // Away, it slides up behind the status bar (with Reduce Motion, it only fades).
                .offset(y: settingsButtonHidden && !reduceMotion ? -80 : 0)
                .opacity(revealed && !settingsButtonHidden ? 1 : 0)
                .allowsHitTesting(!settingsButtonHidden)
        }
        // The launch logo draws itself at the center, then fades as the page fades in.
        .overlay {
            if showsLogo {
                LaunchLogo(progress: logoProgress)
                    .opacity(logoOpacity)
            }
        }
        .task { await playLaunch() }
        .onOpenURL { url in
            guard let link = WidgetLink(url) else { return }
            Task {
                if case .app(let app) = link {
                    await passOn(to: app)
                } else {
                    await arrive(at: link)
                }
            }
        }
        // On first launch the page stays hidden under setup, then fades in when setup is done.
        .onChange(of: preferences.hasFinishedSetup) { _, finished in
            guard finished, !revealed else { return }
            withAnimation(.easeOut(duration: 0.25)) { revealed = true }
        }
        .blur(radius: panel == nil ? 0 : 2)
        .overlay { ArticlePanelHost(panel: $panel) }
        .sheet(isPresented: $showsSettings, onDismiss: {
            if setupAfterSettings {
                setupAfterSettings = false
                showsSetup = true
            }
        }) {
            SettingsView(agenda: agenda, weather: weather, preferences: preferences) {
                setupAfterSettings = true
                showsSettings = false
            }
        }
        .fullScreenCover(isPresented: setupBinding) {
            OnboardingFlow(agenda: agenda, weather: weather, preferences: preferences) {
                showsSetup = false
                Task { await reloadAgenda() }
                Task { await reloadWeather() }
                Task { await runRefresh(force: false) }
            }
        }
        .sheet(isPresented: $showsWeatherSettings) {
            // In a navigation stack so the search box's Done key above the keyboard shows.
            NavigationStack {
                WeatherSettingsView(model: weather, preferences: preferences)
            }
        }
        .onChange(of: preferences.appearance, initial: true) { _, appearance in
            AppearanceStyle.apply(appearance)
        }
        // Back online: finish what couldn't be checked while offline, so the offline notes clear.
        // Only what failed is checked again; nothing else is fetched.
        .onChange(of: network?.isOffline) { wasOffline, isOffline in
            guard wasOffline == true, isOffline == false else { return }
            let missed = SourceKind.allCases.filter { UserDefaults.standard.bool(forKey: NewsRefresher.offlineKey($0)) }
            if !missed.isEmpty {
                Task { await runRefresh(force: true, only: missed.count == 1 ? missed[0] : nil) }
            }
            if weather.isOffline {
                Task { await reloadWeather(force: true) }
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // Checked-off to-dos still showing leave when the app goes away.
            if phase == .background {
                agenda.finishAllChecked()
                leftAt = .now
            }
            guard phase == .active else { return }
            today = AppClock.now
            Task { await reloadAgenda() }
            Task { await reloadWeather() }
            // Nothing moves on a page the reader is in the middle of: back soon, new items wait for
            // a pull to refresh; back after a long time, the page opens fresh with them in place.
            if let left = leftAt {
                leftAt = nil
                guard Date.now.timeIntervalSince(left) >= Self.freshAfter else { return }
                startFresh()
            }
            Task { await runRefresh(force: false) }
        }
        // Edits made in Calendar or Reminders, or checking off here, show within moments.
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged).receive(on: RunLoop.main)) { _ in
            Task { await reloadAgenda() }
        }
        // A new day, or a time zone change.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification).receive(on: RunLoop.main)) { _ in
            today = AppClock.now
            Task { await reloadAgenda() }
        }
    }

    /// On a cold launch: the logo draws itself (about 0.5s) while the phone's own reads finish
    /// (Calendar and Reminders; stored news and the cached forecast are already there), then the logo
    /// fades as the page fades in, whole (about 0.25s). A read still going after 0.6s shows placeholder
    /// bars in its section. With Reduce Motion on, the page just fades in. On first launch the welcome
    /// page plays its own version, and the page stays hidden under setup until it is done, so nothing
    /// shows while setup slides up.
    private func playLaunch() async {
        guard !revealed, preferences.hasFinishedSetup else { return }
        guard !LaunchIntro.hasPlayed else {
            revealed = true
            return
        }
        LaunchIntro.hasPlayed = true
        let start = ContinuousClock.now
        if !reduceMotion {
            showsLogo = true
            withAnimation(.easeInOut(duration: LaunchLogo.drawDuration)) { logoProgress = 1 }
            try? await Task.sleep(for: .seconds(LaunchLogo.drawDuration))
        }
        while !agenda.hasLoaded, ContinuousClock.now - start < .milliseconds(600) {
            try? await Task.sleep(for: .milliseconds(30))
        }
        withAnimation(.easeOut(duration: 0.25)) {
            revealed = true
            logoOpacity = 0
        }
        try? await Task.sleep(for: .seconds(0.25))
        showsLogo = false
    }

    /// When a row near the foot of the page closes or leaves, the page gets shorter and iOS would
    /// scroll it back. Before the change lands, plenty of empty space goes at the foot of the page, in
    /// the same update, so the page can't move; once the row has settled, the space shrinks to just
    /// what keeps the screen where it is, and it goes as the reader scrolls up.
    /// Hides the Settings button after a deliberate scroll down (about 40pt), and brings it back after
    /// one up, or at the top of the page, so small adjustments while reading don't make it flicker.
    /// With VoiceOver on it always stays.
    private func followScroll(from old: CGFloat, to offset: CGFloat) {
        let atTop = offset + scrollHold.topInset <= 8
        let hide: Bool
        if voiceOver || atTop {
            hide = false
            scrollTurn = offset
        } else {
            // A change of direction starts a new run.
            let goingDown = offset > old
            if goingDown != (offset > scrollTurn) { scrollTurn = old }
            if offset - scrollTurn > Self.buttonHideRun {
                hide = true
            } else if scrollTurn - offset > Self.buttonHideRun {
                hide = false
            } else {
                return
            }
        }
        guard hide != settingsButtonHidden else { return }
        withAnimation(.easeOut(duration: 0.25)) { settingsButtonHidden = hide }
    }

    /// How far the page has to move one way before the Settings button follows.
    private static let buttonHideRun: CGFloat = 40

    private func holdPlace(room: CGFloat = 2_000) {
        scrollHold.holdsUntil = .now.addingTimeInterval(0.6)
        // Never animated, even when the row's own change is, so the space is there before the row
        // gets shorter.
        setSlack(bottomSlack + room)
    }

    /// Cuts the held space down to what shows on screen. Only while the reader scrolls: the cut is
    /// then below the screen, out of sight, and the space goes as the reader scrolls up.
    private func trimSlack() {
        guard bottomSlack > 0, scrollHold.isScrolling, Date.now >= scrollHold.holdsUntil else { return }
        let needed = max(0, (bottomSlack + scrollHold.overhang).rounded(.up))
        // Only when it changes by a point or more, so scrolling through the space doesn't redraw
        // the page on every frame.
        if needed < bottomSlack - 0.5 { setSlack(needed) }
    }

    /// Back after a long time away: the page starts over at the top, every card closed and every
    /// list folded, like a cold launch.
    private func startFresh() {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            panel = nil
            bottomSlack = 0
            pageEdition += 1
            scrollPosition.scrollTo(edge: .top)
        }
    }

    /// A tap on a widget that leads to another app: opens it at once, leaving the page as it was. If it
    /// can't be opened (Apple's apps can be deleted), the matching section stands in.
    private func passOn(to app: WidgetLink.AppleApp) async {
        let url = switch app {
        case .calendar: AgendaLinks.calendar(at: .now)
        case .reminders: AgendaLinks.reminders
        case .weather: WeatherApp.url
        }
        if await !UIApplication.shared.open(url) { await arrive(at: app.section) }
    }

    /// A tap on a widget: closes whatever covers the page, then opens the item and brings its section to the top.
    private func arrive(at link: WidgetLink) async {
        // Setup comes first.
        guard preferences.hasFinishedSetup, !showsSetup else { return }
        panel = nil
        showsSettings = false
        showsWeatherSettings = false
        arrival = nil
        // The page as it is now, once the launch or the return from another app has settled: opening
        // fresh would close the item again.
        await reloadAgenda()
        let start = ContinuousClock.now
        while !revealed || !agenda.hasLoaded || leftAt != nil, ContinuousClock.now - start < .seconds(3) {
            try? await Task.sleep(for: .milliseconds(30))
        }
        // The section scrolls itself, so nothing is left for SwiftUI to go back to.
        if link != .weather { scrollPosition = ScrollPosition(idType: String.self) }
        arrival = WidgetArrival(link: link)
        if link == .weather {
            withAnimation(.easeInOut(duration: 0.25)) { scrollPosition.scrollTo(edge: .top) }
        }
        // Answered: from here the page is the reader's again. Long enough for a new forecast to land.
        let answered = arrival
        try? await Task.sleep(for: .seconds(2.5))
        if arrival == answered { arrival = nil }
    }

    private func setSlack(_ slack: CGFloat) {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { bottomSlack = slack }
    }

    private func reloadAgenda() async {
        await agenda.reload()
    }

    private func reloadWeather(force: Bool = false) async {
        await weather.reload(force: force)
    }

    /// The top of the page: the weekday large, with the Settings button on its line, and the month
    /// and day under it in gray. No app name: the Dd button carries it.
    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(today, format: .dateTime.weekday(.wide))
                    .font(Theme.weekdayFont)
                    // Clear of the Settings button beside it; at the largest sizes it wraps instead.
                    .padding(.trailing, 44 + 8)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.height
                    } action: { height in
                        weekdayHeight = height
                    }
                Text(today, format: .dateTime.month(.wide).day())
                    .font(Theme.dateLineFont)
                    .foregroundStyle(Theme.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            // A short ink rule closes the masthead, so the weather starts fresh below it. Left out
            // when nothing follows before the first section's own rule.
            if preferences.isShown(.weather) || network?.isOffline == true {
                Rectangle()
                    .fill(Theme.ink)
                    .frame(width: 40, height: 1)
                    .padding(.top, 14)
                    .padding(.bottom, 2)
                    .accessibilityHidden(true)
            }
            if network?.isOffline == true {
                OfflineBar()
                    .padding(.top, 8)
            }
            // Weather is the page's opening lines, not a titled section.
            if preferences.isShown(.weather) {
                WeatherLines(model: weather) { showsWeatherSettings = true }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Setup shows on first launch, and again from Start setup over in Settings.
    private var setupBinding: Binding<Bool> {
        Binding(
            get: { !preferences.hasFinishedSetup || showsSetup },
            set: { showsSetup = $0 }
        )
    }

    /// A section skipped in setup, or whose access is off, isn't shown at all.
    private func isShown(_ section: DigestSection) -> Bool {
        switch section {
        // Saved appears only once something is saved.
        case .saved: !saved.isEmpty
        case .calendar: preferences.isShown(.calendar) && agenda.calendarAccess == .granted
        case .todos: preferences.isShown(.todos) && agenda.remindersAccess == .granted
        case .news: preferences.isShown(.news)
        case .podcasts: preferences.isShown(.podcasts)
        }
    }

    /// Fetches news and podcasts, or only `kind`. The page draws right away; items appear as each
    /// feed arrives.
    private func runRefresh(force: Bool, only kind: SourceKind? = nil) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        refreshingOnly = kind
        await refresh(force, kind)
        isRefreshing = false
        refreshingOnly = nil
    }

    /// Pull to refresh, and Refresh all at the foot of the page: everything on the page, read again.
    private func refreshAll() async {
        await reloadAgenda()
        await reloadWeather(force: true)
        await runRefresh(force: true)
    }

    private func refreshes(_ kind: SourceKind) -> Bool {
        isRefreshing && (refreshingOnly == nil || refreshingOnly == kind)
    }

    /// Scrolls an expanded row up only when its bottom is hidden, so rows higher on the screen stay put.
    private func reveal(bottom: CGFloat) {
        guard bottom > listBottom - 8 else { return }
        let target = scrollHold.offset + bottom - listBottom
        withAnimation(.easeInOut(duration: 0.25)) {
            scrollPosition.scrollTo(y: target)
        }
    }

    @ViewBuilder
    private func sectionView(_ section: DigestSection, reveal: @escaping (String, CGFloat) -> Void) -> some View {
        switch section {
        case .calendar:
            CalendarSectionView(model: agenda)
                .digestRow()
        case .todos:
            // Rows set their own margins, so swipes can reach the page's edge.
            TodosSectionView(model: agenda)
        case .news:
            FeedListSection(kind: .news, isRefreshing: refreshes(.news), refresh: {
                Task { await runRefresh(force: true, only: .news) }
            }, panel: $panel, reveal: reveal)
        case .podcasts:
            FeedListSection(kind: .podcast, isRefreshing: refreshes(.podcast), panel: $panel, reveal: reveal)
        case .saved:
            SavedSectionView(saved: saved, panel: $panel, reveal: reveal)
        }
    }

    /// The end of the page, on one line: Refresh all on the left, the weather credit on the right.
    /// No logo or name, since the Dd button sits at the top. On a narrow screen or at large text
    /// sizes the credit drops to a second line.
    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 16) {
                refreshPart
                Spacer(minLength: 0)
                weatherCredit
            }
            VStack(alignment: .leading, spacing: 12) {
                refreshPart
                weatherCredit
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Refresh all (left out while offline; the bar under the date says why), then Settings, a
    /// second way in for a reader at the foot of the page, where the Dd button has slid away.
    private var refreshPart: some View {
        HStack(spacing: 6) {
            if network?.isOffline != true {
                refreshAllLink
                Text("·")
                    .foregroundStyle(Theme.secondary)
                    .accessibilityHidden(true)
            }
            FooterLink("Settings", still: true) { showsSettings = true }
        }
        .font(.subheadline)
    }

    /// Does what pulling down at the top does, for a reader at the foot of the page. Reads
    /// "Refreshing…" in gray while anything is being checked.
    @ViewBuilder
    private var refreshAllLink: some View {
        if isRefreshing {
            Text("Refreshing…")
                .font(.subheadline)
                .foregroundStyle(Theme.secondary)
                .fixedSize()
                .padding(.vertical, 4)
        } else {
            FooterLink("Refresh all", still: true) {
                Task { await refreshAll() }
            }
            .accessibilityHint("Checks for new events, to-dos, weather, news, and episodes")
        }
    }

    /// WeatherKit asks for the Apple Weather mark and a link to its legal page.
    @ViewBuilder
    private var weatherCredit: some View {
        if let credit = weather.credit, weather.report != nil, !weather.isSample, preferences.isShown(.weather) {
            WeatherCreditLine(credit: credit)
                .fixedSize()
        }
    }
}

/// Under the date while the device has no connection: one line on the same pale slate as the event
/// happening now. Everything on the page is what was saved; nothing is fetched until it is back.
struct OfflineBar: View {
    var body: some View {
        Text("You’re offline. Showing only what’s saved on this device.")
            .font(.subheadline)
            .foregroundStyle(Theme.ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The tint reaches past the text on both sides, so the words line up with the page's.
            .padding(.horizontal, 10)
            .background(Theme.nowTint, in: RoundedRectangle(cornerRadius: 6))
            .padding(.horizontal, -10)
    }
}

extension View {
    /// Sets a row in from the page's side margins.
    func digestRow() -> some View {
        padding(.horizontal, Theme.margin)
    }
}

@MainActor
private func samplePreferences() -> DigestPreferences {
    let defaults = UserDefaults(suiteName: "preview-preferences")!
    defaults.set(true, forKey: "setup.finished")
    return DigestPreferences(defaults: defaults)
}

@MainActor
private func sampleWeather(access: AccessState = .granted) -> WeatherModel {
    WeatherModel(provider: SampleWeatherProvider(), places: SamplePlaces(access: access), defaults: UserDefaults(suiteName: "preview")!)
}

#Preview("Light") {
    DigestView(agenda: AgendaModel(source: SampleAgendaSource()), weather: sampleWeather(), preferences: samplePreferences())
        .modelContainer(DigestStore.previewContainer())
}

#Preview("Dark") {
    DigestView(agenda: AgendaModel(source: SampleAgendaSource()), weather: sampleWeather(), preferences: samplePreferences())
        .modelContainer(DigestStore.previewContainer())
        .preferredColorScheme(.dark)
}

#Preview("Access declined") {
    DigestView(agenda: AgendaModel(source: SampleAgendaSource(access: .denied)), weather: sampleWeather(access: .denied), preferences: samplePreferences())
        .modelContainer(DigestStore.previewContainer())
}

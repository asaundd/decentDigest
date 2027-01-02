import Foundation
import Testing
@testable import DigestCore

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

private let us = Locale(identifier: "en_US")

/// Monday Nov 9 2026 at the given hour and minute, UTC, shifted by whole days.
private func at(_ hour: Int, _ minute: Int = 0, day: Int = 0) -> Date {
    utc.date(from: DateComponents(year: 2026, month: 11, day: 9 + day, hour: hour, minute: minute))!
}

private func event(_ id: String, _ start: Date, _ end: Date, allDay: Bool = false) -> CalendarEntry {
    CalendarEntry(id: id, title: id, start: start, end: end, isAllDay: allDay, calendarName: "Home")
}

private func forecast(wet: ClosedRange<Int>? = nil, fetchedAt: Date = at(9, 41)) -> WeatherReport {
    let hours = (0..<48).map { hour in
        WeatherHour(date: at(hour), sky: wet?.contains(hour) == true ? .rain : .cloudy, temperature: Double(30 + hour), condition: "Hour \(hour)")
    }
    func day(_ offset: Int) -> WeatherDay {
        WeatherDay(date: at(0, day: offset), high: 60 + Double(offset), low: 45, condition: "Cloudy", sky: .cloudy)
    }
    return WeatherReport(fetchedAt: fetchedAt, temperature: 48, condition: "Cloudy", sky: .cloudy, today: day(0), hours: hours, days: (1...6).map(day))
}

private func alert(_ name: String, severity: Int, agency: String = "National Weather Service") -> WeatherAlertNotice {
    WeatherAlertNotice(name: name, agency: agency, page: URL(string: "https://weatherkit.apple.com/alertDetails?id=1")!, severity: severity)
}

private func calendarPlan(_ events: [CalendarEntry], now: Date, lines: Double = 10) -> WidgetColumn<AgendaEvent> {
    WidgetPlan.calendar(events, now: now, lines: lines, calendar: utc, locale: us)
}

private func todoPlan(_ todos: [TodoEntry], now: Date = at(9), span: WidgetSpan = .today, lines: Double = 10) -> WidgetColumn<TodoEntry> {
    WidgetPlan.todos(todos, now: now, span: span, lines: lines, calendar: utc, locale: us)
}

private func todo(_ id: String, day: Int? = nil) -> TodoEntry {
    TodoEntry(id: id, title: id, listName: "", due: day.map { at(0, day: $0) })
}

private extension WidgetColumn {
    var times: [String?] { rows.map(\.time) }
    var sections: [String?] { rows.map(\.section) }
}

private func ids(_ column: WidgetColumn<TodoEntry>) -> [String] { column.rows.map(\.entry.id) }
private func ids(_ column: WidgetColumn<AgendaEvent>) -> [String] { column.rows.map(\.entry.entry.id) }

// MARK: Today, or tomorrow

@Test func widgetShowsWhatIsLeftOfToday() {
    let events = [event("run", at(7), at(8)), event("coffee", at(9), at(10)), event("lunch", at(12), at(13)), event("dentist", at(9, day: 1), at(10, day: 1))]
    let plan = calendarPlan(events, now: at(9, 41))
    #expect(plan.title == "November 9")
    #expect(ids(plan) == ["coffee", "lunch"])
    #expect(plan.times == ["9:00a", "12:00p"])
    #expect(plan.sections == [nil, nil])
    #expect(plan.aside == nil)
    #expect(plan.footer == "Tomorrow: 1 event")
}

@Test func tomorrowJoinsOnceTodayIsDone() {
    let holiday = event("holiday", at(0), at(0, day: 1), allDay: true)
    let lunch = event("lunch", at(12), at(13)), dinner = event("dinner", at(18), at(20))
    let trip = event("trip", at(0, day: 1), at(0, day: 2), allDay: true)
    let dentist = event("dentist", at(9, day: 1), at(10, day: 1))
    // In the afternoon tomorrow comes under what is left of today, with its label.
    let both = calendarPlan([holiday, lunch, trip, dentist], now: at(14))
    #expect(both.note == nil)
    #expect(ids(both) == ["holiday", "trip", "dentist"])
    #expect(both.times == [nil, nil, "9:00a"])
    #expect(both.sections == [nil, "Tomorrow", nil])
    #expect(both.rows.map(\.above) == [0, WidgetPlan.firstSectionGap, WidgetPlan.gap])
    // Only what is under a label is set in.
    #expect(both.rows.map(\.isUnderLabel) == [false, true, true])
    #expect(both.aside == nil)
    #expect(both.footer == nil)
    // With nothing of today above them, a note says so.
    let quiet = calendarPlan([lunch, dentist], now: at(14))
    #expect(quiet.note == "No more events today.")
    #expect(ids(quiet) == ["dentist"])
    #expect(quiet.sections == ["Tomorrow"])
    #expect(quiet.aside == nil)
    #expect(calendarPlan([dentist], now: at(8)).note == "No events today.")
    // Without the room, it is counted instead.
    #expect(calendarPlan([lunch, dentist], now: at(14), lines: 3).footer == "Tomorrow: 1 event")
    // Not while something is still to come or going on.
    #expect(ids(calendarPlan([lunch, dinner, dentist], now: at(17))) == ["dinner"])
    #expect(ids(calendarPlan([lunch, dinner, dentist], now: at(19))) == ["dinner"])
    // In the evening too the date at the top stays today's.
    let evening = calendarPlan([lunch, dinner, dentist], now: at(20))
    #expect(evening.title == "November 9")
    #expect(evening.note == "No more events today.")
    #expect(evening.sections == ["Tomorrow"])
    #expect(ids(evening) == ["dentist"])
    #expect(evening.footer == nil)
    #expect(calendarPlan([dentist], now: at(0, day: 1)).title == "November 10")
}

@Test func widgetListsWhatIsDueTodayThenAnytime() {
    let timed = TodoEntry(id: "call", title: "call", listName: "", due: at(15), dueIncludesTime: true)
    let plan = todoPlan([todo("someday"), todo("later", day: 1), timed, todo("today", day: 0), todo("old", day: -2)])
    #expect(plan.title == "To do")
    #expect(ids(plan) == ["old", "today", "call", "someday"])
    #expect(plan.aside == "1 past due")
    #expect(plan.sections == [nil, "Today", nil, "Anytime"])
    #expect(plan.times == [nil, nil, "3:00p", nil])
    #expect(plan.footer == nil)
    // Today's lead with no label; anything else at the top is named beside the heading.
    #expect(todoPlan([todo("today", day: 0), todo("someday")]).aside == nil)
    let undated = todoPlan([todo("someday")])
    #expect(undated.aside == "Anytime")
    #expect(undated.sections == [nil])
    #expect(todoPlan([todo("later", day: 1)]).note == "Nothing due today.")
}

@Test func anytimeTakesOnlyTheRoomLeft() {
    let someday = (1...4).map { todo("s\($0)") }
    // The heading takes 1.6 lines, today's 1, the first undated one 2.7 with its label, the next 1.17.
    let some = todoPlan([todo("today", day: 0)] + someday, lines: 6.5)
    #expect(ids(some) == ["today", "s1", "s2"])
    #expect(some.footer == "2 more anytime")
    // Tomorrow's come first.
    let meds = TodoEntry(id: "meds", title: "meds", listName: "", due: at(19, day: 1), dueIncludesTime: true)
    let ahead = todoPlan(someday + [meds, todo("next", day: 1), todo("today", day: 0)], span: .todayAndTomorrow, lines: 10.2)
    #expect(ahead.sections == [nil, "Tomorrow", nil, "Anytime", nil])
    // The first label has more space above it than later ones.
    #expect(ahead.rows.map(\.above) == [0, WidgetPlan.firstSectionGap, WidgetPlan.gap, WidgetPlan.sectionGap, WidgetPlan.gap])
    #expect(ahead.times == [nil, nil, "7:00p", nil, nil])
    // Never while something with a date is left out.
    let full = todoPlan((1...5).map { todo("t\($0)", day: 0) } + someday, lines: 5)
    #expect(ids(full) == ["t1", "t2", "t3"])
    #expect(full.footer == "2 more to do")
}

@Test func openTodosStayInViewWithTomorrows() {
    let plan = todoPlan([todo("next", day: 1), todo("today", day: 0), todo("old", day: -2), todo("later", day: 2)], now: at(20), span: .todayAndTomorrow)
    #expect(ids(plan) == ["old", "today", "next"])
    #expect(plan.aside == "1 past due")
    #expect(plan.sections == [nil, "Today", "Tomorrow"])
    #expect(todoPlan([], now: at(20), span: .todayAndTomorrow).note == "Nothing due today.")
}

// MARK: What fits

@Test func widgetCountsEventsThatDoNotFit() {
    let events = (10..<18).map { event("e\($0)", at($0), at($0, 30)) } + [event("dentist", at(9, day: 1), at(10, day: 1))]
    // The heading takes 1.6 lines; four events take 1 each with 0.17 between.
    let plan = calendarPlan(events, now: at(9), lines: 6.12)
    #expect(ids(plan).count == 4)
    #expect(plan.footer == "4 more events")
    #expect(ids(calendarPlan(events, now: at(9), lines: 6.09)).count == 3)
}

@Test func pastDueLeavesRoomForToday() {
    let old = (1...5).map { todo("old\($0)", day: -$0) }
    // Everything fits.
    #expect(ids(todoPlan(old + [todo("today", day: 0)], lines: 10)).count == 6)
    // Five rows' room: the last past due one gives way.
    let tight = todoPlan(old + [todo("today", day: 0)], lines: 8.9)
    #expect(ids(tight).last == "today")
    #expect(ids(tight).count == 5)
    #expect(tight.footer == "1 more to do")
    // The count beside the heading is all of them.
    #expect(tight.aside == "5 past due")
    // Many of each: two past due, then today's as far as they fit.
    let busy = todoPlan(old + (1...6).map { todo("t\($0)", day: 0) }, lines: 7.7)
    #expect(ids(busy).prefix(3) == ["old5", "old4", "t1"])
    #expect(busy.footer == "\(11 - ids(busy).count) more to do")
}

@Test func fiveDayConditionsStayShort() {
    func short(_ condition: String, _ sky: Sky) -> String {
        WeatherRules.shortCondition(WeatherDay(date: at(0), high: 60, low: 45, condition: condition, sky: sky))
    }
    #expect(short("Drizzle", .rain) == "Drizzle")
    #expect(short("Partly cloudy", .cloudy) == "Some sun")
    #expect(short("Mostly cloudy", .cloudy) == "Cloudy")
    #expect(short("Isolated thunderstorms", .storm) == "Storms")
    #expect(short("Heavy rain", .rain) == "Rain")
}

// MARK: The forecast between fetches

@Test func forecastMovesOnWithTheHour() {
    let report = forecast(wet: 16...21)
    #expect(report.asOf(at(9, 50), calendar: utc)?.temperature == 48)
    let evening = report.asOf(at(17, 30), calendar: utc)
    #expect(evening?.temperature == 47)
    #expect(evening?.sky == .rain)
    #expect(evening?.condition == "Hour 17")
}

@Test func forecastRollsOverAtMidnight() {
    let next = forecast().asOf(at(1, day: 1), calendar: utc)
    #expect(next?.today.high == 61)
    #expect(next?.days.count == 5)
    #expect(next?.temperature == 55)
    // Past the hours known, an old temperature would be wrong.
    #expect(forecast().asOf(at(9, day: 3), calendar: utc) == nil)
}

@Test func lockScreenLeadsWithTheNextRain() {
    func words(_ report: WeatherReport, _ now: Date) -> LockConditions {
        LockConditions(report, now: now, unit: .fahrenheit, calendar: utc, locale: us)
    }
    let rain = words(forecast(wet: 16...21), at(9, 41))
    #expect(rain.title == "Rain 4 to 10 pm")
    #expect(rain.detail == "Tomorrow and Wednesday look about the same.")
    #expect(words(forecast(), at(9, 41)).title == "Cloudy")
    // Rain after midnight waits for the evening.
    #expect(words(forecast(wet: 25...28), at(12)).title == "Cloudy")
    #expect(words(forecast(wet: 25...28), at(19)).title == "Rain 1 to 5 am")

    var alerted = forecast(wet: 16...21)
    alerted.alerts = [alert("Flood Watch", severity: 2), alert("Wind Advisory", severity: 1)]
    let warning = words(alerted, at(9, 41))
    // Alerts stay off the Lock Screen.
    #expect(warning == rain)
}

// MARK: Updates

@Test func widgetRedrawsAsEventsStartAndEnd() {
    let events = [event("coffee", at(9, 30), at(10, 15)), event("holiday", at(0), at(0, day: 1), allDay: true)]
    #expect(WidgetTimeline.moments(now: at(9, 41), events: events, hasWeather: false, calendar: utc) == [at(9, 41), at(10, 15), at(0, day: 1)])
    let hourly = WidgetTimeline.moments(now: at(9, 41), events: events, hasWeather: true, calendar: utc)
    #expect(Array(hourly.prefix(4)) == [at(9, 41), at(10), at(10, 15), at(11)])
    // Few enough for iOS to draw at once, however full the day.
    let busy = (0..<40).map { event("e\($0)", at(10, $0), at(12, $0)) }
    let full = WidgetTimeline.moments(now: at(9, 41), events: busy, hasWeather: true, calendar: utc)
    #expect(full.count == 24)
    // Midnight stays, so the date is never yesterday's.
    #expect(full.last == at(0, day: 1))
}

@Test func widgetRefreshesMoreOftenNearRain() {
    func minutes(_ report: WeatherReport?, _ now: Date) -> Double {
        WidgetTimeline.nextRefresh(now: now, report: report, calendar: utc).timeIntervalSince(now) / 60
    }
    #expect(minutes(forecast(), at(9)) == 60)
    #expect(minutes(forecast(wet: 11...12), at(9)) == 30)
    #expect(minutes(forecast(fetchedAt: at(23)), at(23)) == 180)
    #expect(minutes(nil, at(9)) == 60)
    // Checking for changes made in Calendar and Reminders.
    #expect(WidgetTimeline.nextRefresh(now: at(9), report: nil, hasLists: true, calendar: utc) == at(9, 30))
    // The last fetch didn't come in time.
    #expect(minutes(forecast(fetchedAt: at(9)), at(10)) == 30)
}

// MARK: What the app hands over

@MainActor
@Test func widgetSeesTheReadersChoices() throws {
    let app = try #require(UserDefaults(suiteName: "widget-test-app"))
    let shared = try #require(UserDefaults(suiteName: "widget-test-shared"))
    for defaults in [app, shared] {
        for key in defaults.dictionaryRepresentation().keys { defaults.removeObject(forKey: key) }
    }
    #expect(!WidgetSettings(shared: shared).isSetUp)

    let preferences = DigestPreferences(defaults: app)
    preferences.finishSetup()
    preferences.setShown(false, .todos)
    app.set(["work"], forKey: AgendaModel.Keys.excludedCalendars)
    let place = WeatherPlace(name: "Brooklyn, NY", latitude: 40.68, longitude: -73.94, isCurrentLocation: true)
    app.set(try JSONEncoder().encode(place), forKey: WeatherModel.Keys.place)
    app.set(try JSONEncoder().encode(forecast()), forKey: WeatherModel.Keys.report)

    SharedSettings.publish(from: app, to: shared, hasPlace: true)
    var settings = WidgetSettings(shared: shared)
    #expect(settings.isSetUp && settings.showsWeather && settings.showsCalendar && !settings.showsTodos)
    #expect(settings.excludedCalendarIDs == ["work"])
    #expect(settings.place == place)
    #expect(settings.report?.fetchedAt == at(9, 41))

    // A newer forecast the widget fetched itself wins, until the place changes.
    SharedSettings.keep(forecast(fetchedAt: at(11)), for: place, in: shared)
    #expect(WidgetSettings(shared: shared).report?.fetchedAt == at(11))
    let lyon = WeatherPlace(name: "Lyon, France", latitude: 45.76, longitude: 4.84, isCurrentLocation: false)
    app.set(try JSONEncoder().encode(lyon), forKey: WeatherModel.Keys.typedCity)
    SharedSettings.publish(from: app, to: shared, hasPlace: true)
    settings = WidgetSettings(shared: shared)
    #expect(settings.place == lyon)
    #expect(settings.report == nil)

    // Location turned off and no city: the widget forgets the place.
    SharedSettings.publish(from: app, to: shared, hasPlace: false)
    #expect(WidgetSettings(shared: shared).place == nil)
}

@Test func widgetLinksSurviveTheTrip() {
    for link in [WidgetLink.weather, .calendar, .todos, .event("A1:B2@1799500000#1799452800"), .todo("A1/B2 &?=+#")] + WidgetLink.AppleApp.allCases.map(WidgetLink.app) {
        #expect(WidgetLink(link.url) == link)
    }
    #expect(WidgetLink(URL(string: "https://example.com/event?id=1")!) == nil)
    #expect(WidgetLink(URL(string: "decentdigest://widget/todo")!) == nil)
    // Only the three apps, never an address of the link's choosing.
    #expect(WidgetLink(URL(string: "decentdigest://widget/app?id=https://apple.com")!) == nil)
    #expect(WidgetLink(URL(string: "decentdigest://widget/alert?page=https://apple.com")!) == nil)
}

@Test func alertsNameTheWorstFirst() {
    var report = forecast()
    #expect(report.alertLine(now: at(10)) == nil)
    report.alerts = [alert("Wind Advisory", severity: 1), alert("Flood Watch", severity: 2), alert("Flood Watch", severity: 2)]
    #expect(report.alertLine(now: at(10))?.text == "Flood Watch and Wind Advisory (National Weather Service).")
    report.alerts?.append(alert("Heat Advisory", severity: 0))
    #expect(report.alertLine(now: at(10))?.text == "Flood Watch, Wind Advisory, and 1 more (National Weather Service).")
    report.alerts = [alert("Flood Watch", severity: 2), alert("Storm Warning", severity: 1, agency: "Another agency")]
    #expect(report.alertLine(now: at(10))?.text == "Flood Watch and 1 more (National Weather Service).")
    // An old forecast's alert may be over.
    #expect(report.alertLine(now: at(14)) == nil)
}

@Test func rainStripCoversTheHoursAhead() {
    func strip(_ report: WeatherReport, _ now: Date) -> RainStrip? { RainStrip(report, now: now, calendar: utc, locale: us) }
    let rain = strip(forecast(wet: 16...21), at(11, 2))
    #expect(rain?.hours.count == 12)
    #expect(rain?.hours.compactMap(\.label) == ["Now", "2p", "5p", "8p"])
    #expect(rain?.hours.filter { $0.level > .dry }.count == 6)
    #expect(rain?.isAllWet == false)
    #expect(strip(forecast(wet: 9...30), at(11))?.isAllWet == true)
    #expect(strip(forecast(), at(11)) == nil)
    // A few hours more show it stopping at 10.
    #expect(strip(forecast(wet: 16...21), at(9, 41))?.hours.count == 14)
    #expect(strip(forecast(wet: 16...21), at(9, 41))?.hours.last?.level == .dry)
    // Late today: the strip reaches midnight. Tomorrow's rain waits until it is within 12 hours.
    #expect(strip(forecast(wet: 20...22), at(6))?.hours.count == 18)
    #expect(strip(forecast(wet: 30...32), at(11)) == nil)
}

@Test func heavierRainIsShadedDarker() {
    #expect(RainLevel(sky: .cloudy, millimeters: 9) == .dry)
    #expect(RainLevel(sky: .rain, millimeters: nil) == .light)
    #expect(RainLevel(sky: .rain, millimeters: 4) == .moderate)
    #expect(RainLevel(sky: .storm, millimeters: 9) == .heavy)
    #expect(RainLevel(sky: .snow, millimeters: 3) == .heavy)
}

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

private func calendarPlan(_ events: [CalendarEntry], now: Date, rows: Double) -> [WidgetGroup<AgendaEvent>] {
    WidgetPlan.calendar(events, now: now, rows: rows, calendar: utc, locale: us)
}

private func todoPlan(_ todos: [TodoEntry], rows: Double) -> [WidgetGroup<TodoEntry>] {
    WidgetPlan.todos(todos, now: at(9), rows: rows, calendar: utc, locale: us)
}

// MARK: What fits

@Test func widgetLeavesOutEventsThatAreOver() {
    let events = [event("run", at(7), at(8)), event("coffee", at(9), at(10)), event("lunch", at(12), at(13))]
    #expect(calendarPlan(events, now: at(9, 41), rows: 10).first?.items.map(\.entry.id) == ["coffee", "lunch"])
}

@Test func widgetSaysWhenTodayIsDone() {
    let run = event("run", at(7), at(8))
    let tomorrow = event("dentist", at(9, day: 1), at(10, day: 1))
    let groups = calendarPlan([run, tomorrow], now: at(20), rows: 10)
    #expect(groups.map(\.title) == ["Today", "Tuesday"])
    #expect(groups[0].note == "Nothing else today.")
    #expect(calendarPlan([tomorrow], now: at(20), rows: 10)[0].note == "Nothing today.")
}

@Test func widgetCountsTodaysEventsThatDoNotFit() {
    let events = (10..<18).map { event("e\($0)", at($0), at($0, 30)) }
    let today = calendarPlan(events, now: at(9), rows: 6)[0]
    // One row for the name, four events, one for "4 more".
    #expect(today.items.count == 4)
    #expect(today.more == 4)
}

@Test func widgetCountsEveryGroupThatIsCutShort() {
    let today = TodoEntry(id: "today", title: "Today", listName: "", due: at(0))
    let someday = (1...3).map { TodoEntry(id: "s\($0)", title: "Someday", listName: "") }
    // Today takes two rows and Anytime's name 1.2.
    let two = todoPlan([today] + someday, rows: 5.2)
    #expect(two.last?.items.count == 1)
    #expect(two.last?.more == 2)
    #expect(two.last?.saysMoreBesideTitle == false)
    let one = todoPlan([today] + someday, rows: 4.2)
    #expect(one.last?.items.count == 1)
    #expect(one.last?.more == 2)
    #expect(one.last?.saysMoreBesideTitle == true)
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

@Test func widgetNeverShowsADayNameAlone() {
    let events = [event("a", at(10), at(11)), event("b", at(10, day: 1), at(11, day: 1))]
    // Today takes two rows; Tuesday needs 2.2 more.
    #expect(calendarPlan(events, now: at(9), rows: 4.1).count == 1)
    #expect(calendarPlan(events, now: at(9), rows: 4.2).count == 2)
}

@Test func widgetLooksFurtherAheadWhenThereIsRoom() {
    let events = (0..<5).map { event("e\($0)", at(10, day: $0), at(11, day: $0)) }
    #expect(calendarPlan(events, now: at(9), rows: 30).map(\.title) == ["Today", "Tuesday", "Wednesday", "Thursday", "Friday"])
    #expect(calendarPlan(events, now: at(9), rows: 7).map(\.title) == ["Today", "Tuesday", "Wednesday"])
}

@Test func laterDaysNeverPushAnytimeOut() {
    let dated = (0..<5).map { TodoEntry(id: "d\($0)", title: "Dated", listName: "", due: at(0, day: $0)) }
    let someday = TodoEntry(id: "someday", title: "Someday", listName: "")
    // Six groups of one take 6 names, 6 items and 5 gaps: 13 rows.
    #expect(todoPlan(dated + [someday], rows: 13).map(\.title) == ["To do today", "Tuesday", "Wednesday", "Thursday", "Friday", "Anytime"])
    #expect(todoPlan(dated + [someday], rows: 12.9).map(\.title) == ["To do today", "Tuesday", "Wednesday", "Anytime"])
}

@Test func manyPastDueLeaveRoomForToday() {
    let old = (1...6).map { TodoEntry(id: "old\($0)", title: "Old", listName: "", due: at(0, day: -$0)) }
    let today = TodoEntry(id: "today", title: "Today", listName: "", due: at(0))
    let someday = TodoEntry(id: "someday", title: "Someday", listName: "")
    let groups = todoPlan(old + [today, someday], rows: 12)
    #expect(groups.map(\.title) == ["Past due", "To do today", "Anytime"])
    #expect(groups[0].items.count == 2)
    #expect(groups[0].more == 4)
}

@Test func widgetSaysWhenThereIsNothingToDo() {
    let groups = todoPlan([], rows: 10)
    #expect(groups.count == 1)
    #expect(groups[0].note == "Nothing to do.")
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
    #expect(warning.title == "Flood Watch +1")
    #expect(warning.agency == "National Weather Service")
    #expect(warning.detail == "Rain 4 to 10 pm")
}

// MARK: Updates

@Test func widgetRedrawsAsEventsStartAndEnd() {
    let events = [event("coffee", at(9, 30), at(10, 15)), event("holiday", at(0), at(0, day: 1), allDay: true)]
    #expect(WidgetTimeline.moments(now: at(9, 41), events: events, hasWeather: false, calendar: utc) == [at(9, 41), at(10, 15), at(0, day: 1)])
    let hourly = WidgetTimeline.moments(now: at(9, 41), events: events, hasWeather: true, calendar: utc)
    #expect(Array(hourly.prefix(4)) == [at(9, 41), at(10), at(10, 15), at(11)])
    // Few enough for iOS to draw at once, however full the day.
    let busy = (0..<40).map { event("e\($0)", at(10, $0), at(12, $0)) }
    #expect(WidgetTimeline.moments(now: at(9, 41), events: busy, hasWeather: true, calendar: utc).count == 24)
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
    for link in [WidgetLink.event(at(9, 30)), .todo("A1/B2 &?=+"), .weather] {
        #expect(WidgetLink(link.url) == link)
    }
    #expect(WidgetLink(URL(string: "https://example.com/event?at=1")!) == nil)
    #expect(WidgetLink(URL(string: "decentdigest://widget/todo")!) == nil)
}

@Test func alertLinksOpenOnlyApplePages() {
    let page = URL(string: "https://weatherkit.apple.com/alertDetails/index.html?ids=a,b&lang=en-US")!
    #expect(WidgetLink(WidgetLink.alert(page).url) == .alert(page))
    #expect(WidgetLink(WidgetLink.alert(URL(string: "https://example.com/")!).url) == nil)
    #expect(WidgetLink(WidgetLink.alert(URL(string: "https://notapple.com/")!).url) == nil)
    #expect(WidgetLink(WidgetLink.alert(URL(string: "http://apple.com/")!).url) == nil)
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

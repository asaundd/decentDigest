import Foundation
import Testing
@testable import DigestCore

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

private let us = Locale(identifier: "en_US")

/// Monday Nov 9 2026 at the given hour, UTC, shifted by whole days.
private func at(_ hour: Int, day: Int = 0) -> Date {
    utc.date(from: DateComponents(year: 2026, month: 11, day: 9 + day, hour: hour))!
}

private func day(_ offset: Int, _ high: Double, _ low: Double, _ sky: Sky, _ condition: String = "Cloudy") -> WeatherDay {
    WeatherDay(date: at(0, day: offset), high: high, low: low, condition: condition, sky: sky)
}

private func report(_ today: WeatherDay, _ days: [WeatherDay], now sky: Sky = .cloudy, condition: String = "Cloudy", hours: [WeatherHour] = []) -> WeatherReport {
    WeatherReport(fetchedAt: at(9), temperature: 48, condition: condition, sky: sky, today: today, hours: hours, days: days)
}

private func line(_ report: WeatherReport, unit: TemperatureUnit = .fahrenheit) -> String? {
    WeatherRules.changeLine(report, unit: unit, calendar: utc, locale: us)
}

// MARK: What changes next

@Test func nothingChangingSaysSo() {
    let r = report(day(0, 60, 45, .cloudy), [day(1, 62, 46, .cloudy), day(2, 58, 44, .cloudy)])
    #expect(line(r) == "Tomorrow and Wednesday look about the same.")
}

@Test func laterChangeNamesTheDay() {
    let r = report(day(0, 61, 46, .cloudy), [day(1, 57, 44, .cloudy), day(2, 49, 38, .rain)])
    #expect(line(r) == "Tomorrow is much like today. Rain Wednesday, and colder.")
}

@Test func heatGivesANumberInTheDeviceUnit() {
    let r = report(day(0, 88, 70, .clear), [day(1, 94, 72, .clear), day(2, 93, 73, .clear)])
    #expect(line(r) == "Hot tomorrow and Wednesday, highs near 94°.")
    #expect(line(r, unit: .celsius) == "Hot tomorrow and Wednesday, highs near 34°.")
}

@Test func stormsComeFirst() {
    let r = report(day(0, 77, 60, .cloudy), [day(1, 76, 61, .cloudy), day(2, 65, 55, .storm)])
    #expect(line(r) == "Tomorrow is much like today. Storms likely Wednesday, and colder.")
}

@Test func rainStoppingReadsAsDry() {
    let r = report(day(0, 49, 41, .rain), [day(1, 54, 43, .clear), day(2, 58, 45, .clear)])
    #expect(line(r) == "Dry tomorrow and Wednesday.")
}

@Test func twoDifferentChangesMakeTwoSentences() {
    let r = report(day(0, 60, 50, .clear), [day(1, 60, 50, .rain), day(2, 45, 30, .clear)])
    #expect(line(r) == "Rain tomorrow. Dry Wednesday, with a freeze.")
}

@Test func smallTemperatureChangesDoNotCount() {
    let r = report(day(0, 60, 45, .clear), [day(1, 67, 46, .clear), day(2, 53, 40, .clear)])
    #expect(line(r) == "Tomorrow and Wednesday look about the same.")
}

@Test func rainAgainTomorrowComesFirst() {
    let r = report(day(0, 55, 45, .rain), [day(1, 56, 46, .rain), day(2, 57, 46, .cloudy)])
    #expect(line(r) == "Rain again tomorrow. Dry Wednesday.")
}

@Test func wetAgainNamesBothDaysAndTheTemperature() {
    let r = report(day(0, 60, 45, .storm), [day(1, 50, 40, .storm), day(2, 49, 40, .storm)])
    #expect(line(r) == "Storms again tomorrow and Wednesday, and colder.")
}

@Test func snowAgainTomorrow() {
    let r = report(day(0, 30, 20, .snow), [day(1, 29, 19, .snow), day(2, 31, 20, .snow)])
    #expect(line(r) == "Snow again tomorrow and Wednesday.")
}

@Test func aDifferentKindIsNotAgain() {
    let r = report(day(0, 36, 30, .rain), [day(1, 33, 28, .snow), day(2, 34, 28, .snow)])
    #expect(line(r) == "Snow tomorrow and Wednesday.")
    let storms = report(day(0, 70, 60, .rain), [day(1, 71, 60, .storm), day(2, 72, 61, .cloudy)])
    #expect(line(storms) == "Storms likely tomorrow. Dry Wednesday.")
}

@Test func rainNowCountsAsWetToday() {
    let r = report(day(0, 55, 45, .cloudy), [day(1, 56, 46, .rain), day(2, 57, 46, .rain)], now: .rain)
    #expect(line(r) == "Rain again tomorrow and Wednesday.")
}

@Test func noLineWithoutTwoMoreDays() {
    let r = report(day(0, 60, 45, .clear), [day(1, 67, 46, .clear)])
    #expect(line(r) == nil)
}

// MARK: The rest of the week

private func week(_ today: WeatherDay, _ days: [(Double, Sky)]) -> String? {
    let forecast = days.enumerated().map { day($0.offset + 1, $0.element.0, $0.element.0 - 14, $0.element.1) }
    return WeatherRules.weekLine(report(today, forecast), unit: .fahrenheit, calendar: utc, locale: us)
}

@Test func weekLineNamesAStormDay() {
    let line = week(day(0, 60, 46, .cloudy), [(60, .cloudy), (60, .cloudy), (60, .cloudy), (60, .storm), (60, .cloudy), (60, .cloudy)])
    #expect(line == "Storms likely Friday.")
}

@Test func weekLineSumsUpTheWeekend() {
    let line = week(day(0, 60, 46, .cloudy), [(60, .cloudy), (60, .cloudy), (58, .cloudy), (55, .cloudy), (48, .clear), (47, .clear)])
    #expect(line == "Cold and sunny this weekend.")
}

@Test func weekLineSaysWhenRainStartsLater() {
    let line = week(day(0, 60, 46, .clear), [(60, .clear), (60, .clear), (60, .rain), (60, .rain), (60, .cloudy), (60, .cloudy)])
    #expect(line == "Rain Thursday and Friday.")
}

@Test func weekLineNamesRainBeforeTheWeekend() {
    let line = week(day(0, 60, 46, .cloudy), [(60, .cloudy), (60, .cloudy), (60, .rain), (60, .cloudy), (60, .clear), (60, .clear)])
    #expect(line == "Rain Thursday.")
}

@Test func weekLineNamesTemperatureBeforeTheWeekend() {
    let line = week(day(0, 60, 46, .cloudy), [(60, .cloudy), (60, .cloudy), (70, .cloudy), (70, .cloudy), (70, .clear), (70, .clear)])
    #expect(line == "Warmer starting Thursday.")
}

@Test func stormsShareTheLineWithOneMore() {
    let line = week(day(0, 60, 46, .cloudy), [(60, .cloudy), (60, .cloudy), (60, .storm), (60, .cloudy), (48, .clear), (47, .clear)])
    #expect(line == "Storms likely Thursday. Cold and sunny this weekend.")
}

@Test func weekLineLeavesRainTheChangeLineCovers() {
    // Rain from Wednesday is already in the two-day line.
    let line = week(day(0, 60, 46, .clear), [(60, .clear), (60, .rain), (60, .rain), (60, .rain), (60, .cloudy), (60, .cloudy)])
    #expect(line == nil)
}

@Test func weekLineSaysTheDryGapBeforeRainComesBack() {
    // Rain tomorrow and Wednesday is the change line's; then a clear day before it comes back.
    let line = week(day(0, 60, 46, .cloudy), [(60, .rain), (60, .rain), (60, .clear), (60, .rain), (60, .rain), (60, .rain)])
    #expect(line == "Clear Thursday, then rain again starting Friday.")
}

@Test func weekLineSaysAGapOfTwoDryDays() {
    let line = week(day(0, 60, 46, .cloudy), [(60, .rain), (60, .rain), (60, .cloudy), (60, .clear), (60, .snow), (60, .cloudy)])
    #expect(line == "Dry Thursday and Friday, then snow Saturday.")
}

@Test func weekLineNamesATurnInTemperature() {
    let line = week(day(0, 60, 46, .cloudy), [(61, .cloudy), (62, .cloudy), (70, .cloudy), (70, .cloudy), (62, .cloudy), (62, .cloudy)])
    #expect(line == "Warmer starting Thursday.")
}

@Test func quietWeekHasNoWeekLine() {
    let line = week(day(0, 60, 46, .cloudy), [(60, .cloudy), (61, .cloudy), (59, .cloudy), (60, .cloudy), (62, .cloudy), (58, .cloudy)])
    #expect(line == nil)
}

// MARK: Today

@Test func todaySaysWhenRainStarts() {
    let hours = (0..<24).map { WeatherHour(date: at($0), sky: $0 >= 16 ? .rain : .cloudy) }
    let r = report(day(0, 61, 46, .rain), [], hours: hours)
    #expect(WeatherRules.todayPhrase(r, now: at(9), calendar: utc, locale: us) == "Rain after 4 pm")
}

@Test func todaySaysWhenLaterRainStartsAndStops() {
    func phrase(_ wet: Set<Int>) -> String {
        let hours = (0..<48).map { WeatherHour(date: at($0), sky: wet.contains($0) ? .rain : .cloudy) }
        return WeatherRules.todayPhrase(report(day(0, 61, 46, .rain), [], hours: hours), now: at(9), calendar: utc, locale: us)
    }
    #expect(phrase(Set(16...21)) == "Rain 4 to 10 pm")
    #expect(phrase(Set(10...13)) == "Rain 10 am to 2 pm")
    #expect(phrase(Set(22...25)) == "Rain 10 pm to 2 am")
    #expect(phrase(Set(16...40)) == "Rain after 4 pm")
    #expect(phrase([11, 12, 17, 18]) == "Rain on and off after 11 am")
    // Tomorrow's rain is left to the line below.
    #expect(phrase(Set(26...30)) == "Cloudy")
}

@Test func todaySaysWhenRainStops() {
    let hours = (0..<24).map { WeatherHour(date: at($0), sky: $0 < 14 ? .rain : .cloudy) }
    let r = report(day(0, 61, 46, .rain), [], now: .rain, condition: "Rain", hours: hours)
    #expect(WeatherRules.todayPhrase(r, now: at(9), calendar: utc, locale: us) == "Rain until 2 pm")
}

@Test func rainAllDay() {
    let hours = (0..<24).map { WeatherHour(date: at($0), sky: .rain) }
    let r = report(day(0, 49, 41, .rain), [], now: .rain, condition: "Rain", hours: hours)
    #expect(WeatherRules.todayPhrase(r, now: at(9), calendar: utc, locale: us) == "Rain all day")
}

@Test func dryDayUsesTheConditionNow() {
    let hours = (0..<24).map { WeatherHour(date: at($0), sky: .clear) }
    let r = report(day(0, 68, 51, .clear), [], now: .clear, condition: "Sunny", hours: hours)
    #expect(WeatherRules.todayPhrase(r, now: at(9), calendar: utc, locale: us) == "Sunny")
}

@Test func rainThatAlreadyPassedIsIgnored() {
    let hours = (0..<24).map { WeatherHour(date: at($0), sky: $0 < 6 ? .rain : .clear) }
    let r = report(day(0, 68, 51, .rain), [], now: .clear, condition: "Clear", hours: hours)
    #expect(WeatherRules.todayPhrase(r, now: at(9), calendar: utc, locale: us) == "Clear")
}

// MARK: Formatting

@Test func temperaturesFollowTheUnit() {
    let d = day(0, 61, 46, .cloudy)
    #expect(WeatherRules.highLow(d, unit: .fahrenheit) == "High 61° · Low 46°")
    #expect(WeatherRules.lowToHigh(d, unit: .fahrenheit) == "46–61°")
    #expect(WeatherRules.highLow(d, unit: .celsius) == "High 16° · Low 8°")
    #expect(TemperatureUnit.current(locale: us) == .fahrenheit)
    #expect(TemperatureUnit.current(locale: Locale(identifier: "de_DE")) == .celsius)
}

@Test func conditionsUseSentenceCase() {
    #expect(WeatherRules.sentenceCase("Partly Cloudy") == "Partly cloudy")
    #expect(WeatherRules.sentenceCase("Clear") == "Clear")
}

// MARK: Model

@MainActor
private func model(access: AccessState = .granted) -> (WeatherModel, SamplePlaces) {
    let defaults = UserDefaults(suiteName: "weather-tests-\(UUID().uuidString)")!
    let places = SamplePlaces(access: access)
    return (WeatherModel(provider: SampleWeatherProvider(), places: places, defaults: defaults), places)
}

@MainActor
@Test func weatherLoadsForTheDeviceLocation() async {
    let (weather, _) = model()
    await weather.reload()
    #expect(weather.report != nil)
    #expect(weather.place?.name == "Brooklyn, NY")
    #expect(weather.place?.isCurrentLocation == true)
}

@MainActor
@Test func noLocationAndNoCityMeansNoWeather() async {
    let (weather, _) = model(access: .denied)
    await weather.reload()
    #expect(weather.report == nil)
    #expect(!weather.hasPlaceSource)
}

@MainActor
@Test func aTypedCityIsUsedWithoutLocation() async {
    let (weather, _) = model(access: .denied)
    let found = await weather.setCity("Philadelphia, PA")
    #expect(found)
    #expect(weather.report != nil)
    #expect(weather.place?.name == "Philadelphia, PA")
    #expect(weather.place?.isCurrentLocation == false)
    await weather.clearCity()
    #expect(weather.report == nil)
}

private struct CreditedWeather: WeatherProvider {
    func report(latitude: Double, longitude: Double, now: Date) async throws -> WeatherReport {
        SampleDigest.weather(now: now)
    }

    func credit() async -> WeatherCredit? {
        let url = URL(string: "https://example.com")!
        return WeatherCredit(markLight: url, markDark: url, legalPage: url)
    }
}

@MainActor
@Test func cachedForecastStillGetsTheCredit() async {
    let defaults = UserDefaults(suiteName: "weather-tests-\(UUID().uuidString)")!
    let places = SamplePlaces()
    let first = WeatherModel(provider: CreditedWeather(), places: places, defaults: defaults)
    await first.reload()
    #expect(first.credit != nil)
    // A new launch opens with the cached forecast and doesn't fetch again, but shows the credit.
    let next = WeatherModel(provider: CreditedWeather(), places: places, defaults: defaults)
    #expect(next.report != nil)
    await next.reload()
    #expect(next.credit != nil)
}

private final class CountingWeather: WeatherProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var fetches: Int { lock.withLock { count } }

    func report(latitude: Double, longitude: Double, now: Date) async throws -> WeatherReport {
        lock.withLock { count += 1 }
        return SampleDigest.weather(now: now)
    }

    func credit() async -> WeatherCredit? { nil }
}

@MainActor
@Test func pullingToRefreshFetchesAtMostEveryTenMinutes() async {
    let defaults = UserDefaults(suiteName: "weather-tests-\(UUID().uuidString)")!
    let provider = CountingWeather()
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    var clock = start
    let weather = WeatherModel(provider: provider, places: SamplePlaces(), defaults: defaults, now: { clock })
    await weather.reload(force: true)
    #expect(provider.fetches == 1)
    // Pulling again and again in the next few minutes reuses the forecast.
    clock = start.addingTimeInterval(60)
    await weather.reload(force: true)
    await weather.reload(force: true)
    #expect(provider.fetches == 1)
    // After ten minutes a pull fetches again; opening the page still waits for thirty.
    clock = start.addingTimeInterval(11 * 60)
    await weather.reload()
    #expect(provider.fetches == 1)
    await weather.reload(force: true)
    #expect(provider.fetches == 2)
}

@Test func fallbackCreditNamesAppleWeatherInWords() {
    #expect(WeatherCredit.fallback.isFallback)
    #expect(WeatherCredit.fallback.legalPage.host() == "developer.apple.com")
    let url = URL(string: "https://example.com")!
    #expect(!WeatherCredit(markLight: url, markDark: url, legalPage: url).isFallback)
}

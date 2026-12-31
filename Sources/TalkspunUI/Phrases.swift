// Small texts that several pages share: times, sizes, languages.
import Foundation
import TalkspunModel

enum Phrases {
    /// "0.24 sec". Rounded so it never claims more precision than it has.
    static func seconds(_ value: Double) -> String {
        "\(value.formatted(.number.precision(.fractionLength(value < 10 ? 2 : 1)))) sec"
    }

    /// "9:41" today, the weekday this week, the date before that.
    static func moment(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return date.formatted(date: .omitted, time: .shortened) }
        if calendar.isDate(date, inSameDayAs: now.addingTimeInterval(-86_400)) { return "Yesterday" }
        if now.timeIntervalSince(date) < 6 * 86_400 { return date.formatted(.dateTime.weekday(.wide)) }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }

    static func day(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if calendar.isDate(date, inSameDayAs: now.addingTimeInterval(-86_400)) { return "Yesterday" }
        let sameYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
        let style = Date.FormatStyle.dateTime.weekday(.wide).day().month(.wide)
        return date.formatted(sameYear ? style : style.year())
    }

    static func length(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        let parts = [(whole / 3600, "h"), (whole / 60 % 60, "min"), (whole % 60, "sec")].filter { $0.0 > 0 }
        return parts.isEmpty ? "0 sec" : parts.map { "\($0.0) \($0.1)" }.joined(separator: " ")
    }

    static func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }

    static func words(_ count: Int) -> String { count == 1 ? "1 word" : "\(count.formatted()) words" }

    /// Nil for the name of a pack, which covers several languages and does not say which one was spoken.
    static func language(_ code: String?) -> String? {
        guard let code, code.count <= 3 else { return nil }
        return Locale.current.localizedString(forLanguageCode: code)
    }

    static func list(_ names: [String]) -> String { names.joined(separator: ", ") }
}

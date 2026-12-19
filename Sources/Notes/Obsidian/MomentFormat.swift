import Foundation

/// Formats dates with Moment.js tokens, the syntax Obsidian uses for unique note names,
/// daily notes and `{{date:…}}` template variables. `[text]` is copied literally.
enum MomentFormat {
    static func string(from date: Date, format: String, calendar: Calendar = .current, locale: Locale = .current) -> String {
        var calendar = calendar
        calendar.locale = locale
        let parts = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second, .nanosecond, .weekday], from: date)
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = calendar.timeZone
        let isoParts = iso.dateComponents([.weekOfYear, .yearForWeekOfYear], from: date)
        let localWeek = calendar.component(.weekOfYear, from: date)
        let year = parts.year ?? 0, month = parts.month ?? 1, day = parts.day ?? 1
        let hour = parts.hour ?? 0, minute = parts.minute ?? 0, second = parts.second ?? 0
        let millis = (parts.nanosecond ?? 0) / 1_000_000
        let weekday = parts.weekday ?? 1 // 1 = Sunday
        let dayOfYear = calendar.ordinality(of: .day, in: .year, for: date) ?? 1
        let symbols = DateFormatter()
        symbols.locale = locale
        symbols.calendar = calendar

        func pad(_ value: Int, _ width: Int) -> String {
            let text = String(abs(value))
            return (value < 0 ? "-" : "") + String(repeating: "0", count: max(0, width - text.count)) + text
        }
        func offset(colon: Bool) -> String {
            let seconds = calendar.timeZone.secondsFromGMT(for: date)
            let sign = seconds < 0 ? "-" : "+"
            let h = abs(seconds) / 3600, m = abs(seconds) % 3600 / 60
            return sign + pad(h, 2) + (colon ? ":" : "") + pad(m, 2)
        }
        func ordinal(_ n: Int) -> String {
            let tens = n % 100
            if (11...13).contains(tens) { return "\(n)th" }
            switch n % 10 {
            case 1: return "\(n)st"
            case 2: return "\(n)nd"
            case 3: return "\(n)rd"
            default: return "\(n)th"
            }
        }
        let hour12 = hour % 12 == 0 ? 12 : hour % 12

        // Longest tokens first, so `YYYY` never reads as two `YY`.
        let tokens: [(String, () -> String)] = [
            ("YYYY", { pad(year, 4) }), ("GGGG", { pad(isoParts.yearForWeekOfYear ?? year, 4) }),
            ("MMMM", { symbols.standaloneMonthSymbols[month - 1] }),
            ("MMM", { symbols.shortStandaloneMonthSymbols[month - 1] }),
            ("dddd", { symbols.weekdaySymbols[weekday - 1] }),
            ("ddd", { symbols.shortWeekdaySymbols[weekday - 1] }),
            ("DDDD", { pad(dayOfYear, 3) }), ("DDD", { String(dayOfYear) }),
            ("SSS", { pad(millis, 3) }),
            ("YY", { pad(year % 100, 2) }), ("GG", { pad((isoParts.yearForWeekOfYear ?? year) % 100, 2) }),
            ("MM", { pad(month, 2) }), ("DD", { pad(day, 2) }), ("Do", { ordinal(day) }),
            ("dd", { String(symbols.veryShortWeekdaySymbols[weekday - 1]) }),
            ("HH", { pad(hour, 2) }), ("hh", { pad(hour12, 2) }), ("kk", { pad(hour == 0 ? 24 : hour, 2) }),
            ("mm", { pad(minute, 2) }), ("ss", { pad(second, 2) }),
            ("WW", { pad(isoParts.weekOfYear ?? 1, 2) }), ("ww", { pad(localWeek, 2) }),
            ("ZZ", { offset(colon: false) }),
            ("M", { String(month) }), ("D", { String(day) }), ("d", { String(weekday - 1) }),
            ("E", { String(weekday == 1 ? 7 : weekday - 1) }), ("e", { String(weekday - 1) }),
            ("H", { String(hour) }), ("h", { String(hour12) }), ("k", { String(hour == 0 ? 24 : hour) }),
            ("m", { String(minute) }), ("s", { String(second) }),
            ("W", { String(isoParts.weekOfYear ?? 1) }), ("w", { String(localWeek) }),
            ("Q", { String((month - 1) / 3 + 1) }),
            ("A", { hour < 12 ? "AM" : "PM" }), ("a", { hour < 12 ? "am" : "pm" }),
            ("X", { String(Int(date.timeIntervalSince1970)) }),
            ("x", { String(Int(date.timeIntervalSince1970 * 1000)) }),
            ("Z", { offset(colon: true) }),
        ]

        var output = ""
        var rest = Substring(format)
        outer: while let first = rest.first {
            if first == "[" {
                if let close = rest.firstIndex(of: "]") {
                    output += rest[rest.index(after: rest.startIndex)..<close]
                    rest = rest[rest.index(after: close)...]
                    continue
                }
            }
            for (token, value) in tokens where rest.hasPrefix(token) {
                output += value()
                rest = rest.dropFirst(token.count)
                continue outer
            }
            output.append(first)
            rest = rest.dropFirst()
        }
        return output
    }
}

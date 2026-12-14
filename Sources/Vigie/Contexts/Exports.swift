import Roost

/// Helpers the exports share: CSV rows, days and file names.
enum CSV {
    /// One CSV line, with its line break. A field holding a comma, a quote or a line break
    /// is quoted. One that starts like a formula is prefixed with `'`, so a spreadsheet
    /// shows it instead of running it: a reason or an email is anyone's text.
    static func line(_ fields: [String]) -> String {
        fields.map(field).joined(separator: ",") + "\r\n"
    }

    static func field(_ value: String) -> String {
        var value = value
        if let first = value.unicodeScalars.first, "=+-@\t\r".unicodeScalars.contains(first) {
            value = "'" + value
        }
        guard value.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

/// Days and months as the exports name them: in UTC, so that a file reads the same for
/// everyone, whatever their time zone.
enum UTC {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        // English month names, whatever the server's locale.
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    /// "2026-12-13".
    static func day(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The start of the day "2026-12-13" names, or nil.
    static func day(_ text: String) -> Date? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              Self.day(date) == text
        else { return nil }
        return date
    }

    /// "2026-12-13 21:04".
    static func minute(_ date: Date) -> String {
        day(date) + " " + clock(date)
    }

    /// "21:04".
    static func clock(_ date: Date) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// "2026-12-13T21:04:05Z".
    static func instant(_ date: Date) -> String {
        date.ISO8601Format()
    }
}

extension String {
    /// For a file name: "Acme & Co" gives "acme-co".
    var slug: String {
        let words = lowercased().unicodeScalars.split { !(("a" ... "z").contains($0) || ("0" ... "9").contains($0)) }
        let slug = words.map { String(String.UnicodeScalarView($0)) }.joined(separator: "-")
        return slug.isEmpty ? "vigie" : slug
    }
}

extension Connection {
    /// `content` as a file the browser downloads under `filename`, which must be a slug.
    func download(_ content: String, filename: String, contentType: String) -> Connection {
        data(Data(content.utf8), contentType: contentType)
            .putRespHeader("Content-Disposition", "attachment; filename=\"\(filename)\"")
    }
}

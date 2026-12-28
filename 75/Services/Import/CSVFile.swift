import Foundation

/// A table from another app. Reads quotes, any of the usual separators, and
/// files with a byte-order mark or Windows line ends.
struct CSVFile {
    let headers: [String]
    let rows: [[String]]
    let separator: Character

    init?(_ data: Data) {
        guard let text = Self.text(data) else { return nil }
        let first = text.prefix { $0 != "\n" && $0 != "\r\n" && $0 != "\r" }
        separator = [",", ";", "\t"].max { a, b in first.filter { $0 == a }.count < first.filter { $0 == b }.count } ?? ","
        var all = Self.parse(text, separator).filter { $0.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
        guard all.count > 0, all[0].count > 1 else { return nil }
        headers = all.removeFirst().map { $0.trimmingCharacters(in: .whitespaces) }
        rows = all
    }

    private static func text(_ data: Data) -> String? {
        let raw = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
            ? String(data: data, encoding: .utf16) : String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252)
        return raw.map { $0.hasPrefix("\u{FEFF}") ? String($0.dropFirst()) : $0 }
    }

    private static func parse(_ text: String, _ separator: Character) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        var i = text.startIndex
        while i < text.endIndex {
            let c = text[i]
            let next = text.index(after: i)
            if quoted {
                if c == "\"" {
                    if next < text.endIndex, text[next] == "\"" { field.append("\""); i = text.index(after: next); continue }
                    quoted = false
                } else { field.append(c) }
            } else if c == "\"", field.isEmpty {
                quoted = true
            } else if c == separator {
                row.append(field); field = ""
            } else if c.isNewline {
                row.append(field); rows.append(row); row = []; field = ""
            } else { field.append(c) }
            i = next
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }

    /// "Fat (g)", "fat_g" and "Fat" are one column; case and marks don't count.
    static func plain(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// The first header that's one of `names`.
    func column(_ names: String...) -> Int? {
        let plain = headers.map(Self.plain)
        return names.lazy.compactMap { plain.firstIndex(of: $0) }.first
    }

    func number(_ row: [String], _ column: Int?) -> Double? {
        Self.value(row, column).flatMap { Self.number($0, commaIsDecimal: separator == ";") }
    }
    static func value(_ row: [String], _ column: Int?) -> String? {
        guard let column, row.indices.contains(column) else { return nil }
        let text = row[column].trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// "3,436mg" is thousands, "82,5" is a decimal, and "--" is nothing.
    static func number(_ raw: String, commaIsDecimal: Bool = false) -> Double? {
        var text = raw.filter { $0.isNumber || ".,-".contains($0) }
        if text.contains(","), text.contains(".") {
            let decimalComma = text.lastIndex(of: ",")! > text.lastIndex(of: ".")!
            text.removeAll { $0 == (decimalComma ? "." : ",") }
        } else if text.contains(","), !commaIsDecimal, text.wholeMatch(of: /-?\d{1,3}(,\d{3})+/) != nil {
            text.removeAll { $0 == "," }
        }
        guard let v = Double(text.replacingOccurrences(of: ",", with: ".")), v.isFinite else { return nil }
        return v
    }
}

/// Dates as other apps write them.
struct CSVDates {
    private let formats: [DateFormatter]

    /// 03/04 is two different days, so the whole column decides which.
    init(_ samples: [String]) {
        let slashes = samples.compactMap { $0.firstMatch(of: /^(\d{1,2})[\/.](\d{1,2})[\/.]\d{2,4}/) }
        let dayFirst = slashes.contains { Int($0.1)! > 12 }
            || (!slashes.contains { Int($0.2)! > 12 } && Locale.current.region != .unitedStates && !slashes.isEmpty)
        let day = dayFirst ? "d/M" : "M/d"
        let patterns = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ssZZZZZ", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd",
                        "d MMM yyyy, HH:mm", "d MMM yyyy, h:mm a", "MMM d, yyyy, h:mm a", "MMM d, yyyy h:mm a", "MMM d, yyyy, HH:mm", "MMM d, yyyy", "MMMM d, yyyy",
                        "\(day)/yyyy HH:mm:ss", "\(day)/yyyy HH:mm", "\(day)/yyyy h:mm a", "\(day)/yyyy", "\(day)/yy", "d.M.yyyy HH:mm", "d.M.yyyy"]
        // English month names, then this phone's.
        formats = [Locale(identifier: "en_US_POSIX"), Locale.current].flatMap { locale in
            patterns.map { pattern in
                let f = DateFormatter()
                f.locale = locale
                f.calendar = Calendar(identifier: .gregorian)
                f.isLenient = false
                f.dateFormat = pattern
                return f
            }
        }
    }

    func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        guard let date = formats.lazy.compactMap({ $0.date(from: text) }).first,
              date > Date(timeIntervalSince1970: 0), date < Date().addingTimeInterval(86_400) else { return nil }
        return date
    }
}

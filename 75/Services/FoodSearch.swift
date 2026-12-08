import Foundation

/// One way of matching and ranking food names against what was typed, shared
/// by every source: online results (Open Food Facts, USDA) and your own
/// foods, favorites and recents.
///
/// - Punctuation and apostrophes don't matter ("Hebrew National, hot dog",
///   "dave's" == "daves").
/// - Common synonyms match ("hot dog" finds franks / frankfurters / wieners).
/// - Plurals, word prefixes ("chick") and one-letter typos ("chiken") match.
/// - Ranking: names matching every word first, then partial matches, then
///   shorter, more specific names.
enum FoodSearch {

    // MARK: Normalising

    /// Lowercased, accent-free words. Apostrophes join ("dave's" → "daves");
    /// every other non-alphanumeric character splits.
    static func words(_ text: String) -> [String] {
        let folded = text
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .init(identifier: "en_US"))
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "\u{2019}", with: "")
            .replacingOccurrences(of: "\u{2018}", with: "")
        return folded
            .split(whereSeparator: { !($0.isLetter || $0.isNumber) })
            .map(String.init)
    }

    /// Words that carry no meaning in a food query ("mac and cheese" vs
    /// "Macaroni & Cheese"). Ignored unless the query is nothing but these.
    static let stopWords: Set<String> = ["a", "an", "the", "and", "with", "of", "in", "n", "w"]

    /// Groups of names for the same food. Entries may be phrases.
    static let synonymGroups: [[String]] = [
        ["hot dog", "hotdog", "frank", "frankfurter", "wiener", "weiner"],
        ["fries", "french fries", "frites"],
        ["soda", "pop", "soft drink"],
        ["yogurt", "yoghurt", "yogourt"],
        ["donut", "doughnut"],
        ["burger", "hamburger"],
        ["ketchup", "catsup"],
        ["chickpea", "garbanzo"],
        ["shrimp", "prawn"],
        ["cilantro", "coriander"],
        ["eggplant", "aubergine"],
        ["zucchini", "courgette"],
        ["mac and cheese", "macaroni and cheese", "mac n cheese", "mac cheese"],
        ["oatmeal", "porridge"],
        ["pb", "peanut butter"],
        ["sub", "hoagie"],
        ["jello", "gelatin"],
        ["popsicle", "ice pop"],
        ["coke", "cola"],
        ["omelet", "omelette"],
        ["bbq", "barbecue", "barbeque"],
    ]

    /// Synonym groups as word lists, stop words removed.
    private static let synonymPhrases: [[[String]]] = synonymGroups.map { group in
        group.map { content(words($0)) }
    }

    private static func content(_ ws: [String]) -> [String] {
        let kept = ws.filter { !stopWords.contains($0) }
        return kept.isEmpty ? ws : kept
    }

    // MARK: Words

    /// A word without its plural ending: berries → berry, tomatoes → tomato,
    /// peaches → peach, franks → frank. Good enough to compare two words.
    static func singular(_ w: String) -> String {
        guard w.count > 3 else { return w }
        if w.hasSuffix("ies"), w.count > 4 { return String(w.dropLast(3)) + "y" }
        for suffix in ["oes", "ches", "shes", "xes", "sses"] where w.hasSuffix(suffix) {
            return String(w.dropLast(2))
        }
        if w.hasSuffix("s"), !w.hasSuffix("ss"), !w.hasSuffix("us") { return String(w.dropLast()) }
        return w
    }

    /// How one typed word matches one word of a name — nil when it doesn't.
    /// Lower is better: 0 exact or plural, 1 prefix, 2 typo.
    /// `strict` (synonyms nobody typed) allows only exact or plural, so
    /// "soda" → "pop" doesn't drag in popcorn.
    static func wordMatch(_ q: String, _ w: String, strict: Bool = false) -> Int? {
        if q == w || singular(q) == singular(w) { return 0 }
        if strict { return nil }
        if q.count >= 3, w.hasPrefix(q) { return 1 }
        if q.count >= 5, w.count >= 5, withinOneEdit(q, w) { return 2 }
        return nil
    }

    /// True when one insert, delete or substitution turns `a` into `b`.
    static func withinOneEdit(_ a: String, _ b: String) -> Bool {
        let a = Array(a), b = Array(b)
        guard abs(a.count - b.count) <= 1 else { return false }
        var i = 0, j = 0, edits = 0
        while i < a.count && j < b.count {
            if a[i] == b[j] { i += 1; j += 1; continue }
            edits += 1
            if edits > 1 { return false }
            if a.count > b.count { i += 1 }
            else if a.count < b.count { j += 1 }
            else { i += 1; j += 1 }
        }
        edits += (a.count - i) + (b.count - j)
        return edits <= 1
    }

    // MARK: Queries

    /// One thing the name has to contain: a typed word, or a synonym group
    /// standing in for the words it replaced (each alternative a phrase).
    struct Term: Equatable {
        let typed: [String]
        let alternatives: [[String]]
    }

    struct Query: Equatable {
        let terms: [Term]
        var isEmpty: Bool { terms.isEmpty }
    }

    /// Splits what was typed into terms, folding known synonyms in.
    static func query(_ text: String) -> Query {
        let ws = content(words(text))
        var terms: [Term] = []
        var i = 0
        outer: while i < ws.count {
            // Longest synonym phrase starting here wins.
            for len in stride(from: min(3, ws.count - i), through: 1, by: -1) {
                let slice = Array(ws[i..<(i + len)])
                for group in synonymPhrases
                where group.contains(where: { $0.count == len && zip($0, slice).allSatisfy { singular($0) == singular($1) } }) {
                    terms.append(Term(typed: slice, alternatives: group))
                    i += len
                    continue outer
                }
            }
            terms.append(Term(typed: [ws[i]], alternatives: [[ws[i]]]))
            i += 1
        }
        return Query(terms: terms)
    }

    // MARK: Matching

    struct Match: Comparable {
        let matched: Int       // terms found in the name
        let total: Int         // terms in the query
        let penalty: Int       // sum of word-match quality (lower = closer)
        let leads: Bool        // the name starts with the first term
        let extra: Int         // name words no term accounted for

        var all: Bool { total > 0 && matched == total }

        static func < (l: Match, r: Match) -> Bool {
            if l.all != r.all { return l.all }
            if l.matched != r.matched { return l.matched > r.matched }
            if l.penalty != r.penalty { return l.penalty < r.penalty }
            if l.leads != r.leads { return l.leads }
            return l.extra < r.extra
        }
    }

    static func match(_ q: Query, name: String) -> Match {
        let nameWords = content(words(name))
        var used = Set<Int>()
        var matched = 0, penalty = 0
        var leads = false
        for (t, term) in q.terms.enumerated() {
            var best: (score: Int, positions: [Int])?
            for alt in term.alternatives {
                if let hit = find(alt, in: nameWords, strict: alt != term.typed), best == nil || hit.score < best!.score {
                    best = hit
                }
            }
            guard let best else { continue }
            matched += 1
            penalty += best.score
            used.formUnion(best.positions)
            if t == 0, best.positions.first == 0 { leads = true }
        }
        return Match(matched: matched, total: q.terms.count, penalty: penalty,
                     leads: leads, extra: max(0, nameWords.count - used.count))
    }

    /// Where a phrase sits among a name's words, and how closely it matched.
    private static func find(_ phrase: [String], in name: [String],
                             strict: Bool) -> (score: Int, positions: [Int])? {
        guard !phrase.isEmpty, phrase.count <= name.count else { return nil }
        var best: (score: Int, positions: [Int])?
        for start in 0...(name.count - phrase.count) {
            var score = 0
            var ok = true
            for (k, q) in phrase.enumerated() {
                guard let s = wordMatch(q, name[start + k], strict: strict) else { ok = false; break }
                score += s
            }
            if ok, best == nil || score < best!.score {
                best = (score, Array(start..<(start + phrase.count)))
                if score == 0 { break }
            }
        }
        return best
    }

    static func matchesAll(_ name: String, query text: String) -> Bool {
        let q = query(text)
        return !q.isEmpty && match(q, name: name).all
    }

    // MARK: Names

    /// Two names that read the same: case, punctuation and spacing ignored.
    static func key(_ name: String) -> String {
        words(name).joined(separator: " ")
    }

    /// Acronyms that stay capitalised when shouting is fixed.
    static let acronyms: Set<String> = ["BBQ", "BLT", "KFC", "USA", "NFS", "XL", "PB&J", "IPA", "TV"]
    private static let smallWords: Set<String> = ["and", "with", "of", "in", "or", "a", "the", "for", "on"]

    /// "HOT DOG" → "Hot Dog"; "HEBREW NATIONAL Lean Beef" → "Hebrew National
    /// Lean Beef". A fully shouted name is title-cased throughout; otherwise
    /// only shouted words of 4+ letters are.
    static func fixShouting(_ text: String) -> String {
        let letters = text.filter(\.isLetter)
        let upper = letters.filter(\.isUppercase).count
        let allShouted = letters.count >= 3 && Double(upper) / Double(letters.count) >= 0.8
        let parts = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        return parts.enumerated().map { i, word in
            let ls = word.filter(\.isLetter)
            guard !ls.isEmpty, ls.allSatisfy(\.isUppercase), !acronyms.contains(word.uppercased()) else { return word }
            guard allShouted || ls.count >= 4 else { return word }
            let lower = word.lowercased()
            if i > 0, allShouted, smallWords.contains(lower) { return lower }
            return lower.prefix(1).uppercased() + lower.dropFirst()
        }.joined(separator: " ")
    }

    /// A brand as people write it: "hebrew-national" → "Hebrew National",
    /// "tyson" → "Tyson", "BROOKLYN" → "Brooklyn".
    static func brandName(_ raw: String) -> String {
        var b = raw.trimmingCharacters(in: .whitespaces)
        if !b.contains(" "), b.contains("-"), b == b.lowercased() {
            b = b.replacingOccurrences(of: "-", with: " ")
        }
        if b == b.lowercased() {
            b = b.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        }
        return fixShouting(b)
    }

    private static let packageSize = try! NSRegularExpression(
        pattern: #"\s*\(?\s*\d+(?:[.,]\d+)?\s*(?:fl\.?\s*oz|oz|ounces?|g|gr|grams?|kg|lbs?|ml|l|ct|count|pk|pack)\.?\s*\)?\s*$"#,
        options: [.caseInsensitive])

    /// Drops a trailing package size: "Beef Franks 12 OZ" → "Beef Franks".
    static func dropPackageSize(_ text: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        return packageSize.stringByReplacingMatches(in: text, range: range, withTemplate: "")
            .trimmingCharacters(in: .whitespaces)
    }

    /// A product name fit to list: repeated segments removed ("Hebrew
    /// National, Beef Franks, Hebrew National, Beef Franks"), package sizes
    /// dropped, shouting fixed, and the brand moved to the end
    /// ("Beef Franks — Hebrew National").
    static func displayName(_ raw: String, brand rawBrand: String? = nil) -> String {
        var seen = Set<String>()
        var segments = raw.split(separator: ",")
            .map { dropPackageSize(String($0).trimmingCharacters(in: .whitespaces)) }
            .filter { !$0.isEmpty && seen.insert(key($0)).inserted }
        if segments.isEmpty { segments = [raw.trimmingCharacters(in: .whitespaces)] }

        var brand: String?
        if let rawBrand, !key(rawBrand).isEmpty {
            let b = brandName(rawBrand)
            let bk = key(b)
            let rest: [String] = segments.compactMap { seg in
                if key(seg) == bk { return nil }
                let lower = seg.lowercased(), bl = b.lowercased()
                if lower.hasPrefix(bl + " ") {
                    let tail = seg.dropFirst(bl.count + 1).trimmingCharacters(in: .whitespaces)
                    return tail.prefix(1).uppercased() + tail.dropFirst()
                }
                return seg
            }
            if !rest.isEmpty {
                segments = rest
                brand = b
            }
        }
        let name = segments.map(fixShouting).joined(separator: ", ")
        return brand.map { "\(name) — \($0)" } ?? name
    }

    // MARK: Open Food Facts queries

    /// A word's plural, for widening a search ("berry" → "berries").
    static func plural(_ w: String) -> String {
        if w.hasSuffix("y"), let before = w.dropLast().last, !"aeiou".contains(before) {
            return String(w.dropLast()) + "ies"
        }
        if ["ch", "sh", "x", "s", "o"].contains(where: { w.hasSuffix($0) }) { return w + "es" }
        return w + "s"
    }

    /// One alternative as OFF's query language wants it: phrases quoted.
    private static func offPhrase(_ ws: [String]) -> String {
        ws.count == 1 ? ws[0] : "\"\(ws.joined(separator: " "))\""
    }

    /// Every spelling a term could appear under: each alternative plus its
    /// singular and plural, and — for the last word, likely still being
    /// typed — a prefix wildcard.
    private static func offAlternatives(_ term: Term, isLast: Bool) -> [String] {
        var out: [String] = []
        func add(_ s: String) { if !out.contains(s) { out.append(s) } }
        for alt in term.alternatives {
            if alt.count == 1 {
                let w = alt[0], one = singular(w)
                add(w); add(one); add(plural(one))
            } else {
                add(offPhrase(alt))
            }
        }
        if isLast, term.typed.count == 1, term.typed[0].count >= 3 { add(term.typed[0] + "*") }
        return out
    }

    /// Every term required: "(hebrew OR hebrews) ("hot dog" OR frank OR franks …)".
    /// Empty when nothing searchable was typed.
    static func offStrictQuery(_ text: String) -> String {
        let terms = query(text).terms
        return terms.enumerated().map { i, term in
            "(" + offAlternatives(term, isLast: i == terms.count - 1).joined(separator: " OR ") + ")"
        }.joined(separator: " ")
    }

    /// Any term will do — the fallback when the strict search comes back thin.
    static func offAnyWordQuery(_ text: String) -> String {
        let terms = query(text).terms
        let all = terms.enumerated().flatMap { i, term in offAlternatives(term, isLast: i == terms.count - 1) }
        return all.isEmpty ? "" : "(" + all.joined(separator: " OR ") + ")"
    }

    // MARK: Ranking

    /// Items best-first for what was typed. Ties keep the source's order
    /// (popularity, for Open Food Facts). With `requireAll`, items that miss
    /// any term are dropped; otherwise they trail, partial matches first.
    static func rank<T>(_ items: [T], query text: String, requireAll: Bool = false,
                        name: (T) -> String) -> [T] {
        let q = query(text)
        guard !q.isEmpty else { return items }
        return items.enumerated()
            .map { (index: $0.offset, item: $0.element, match: match(q, name: name($0.element))) }
            .filter { !requireAll || $0.match.all }
            .sorted { l, r in
                if l.match != r.match { return l.match < r.match }
                return l.index < r.index
            }
            .map(\.item)
    }

    /// How many items match every term — "is this search thin?"
    static func fullMatchCount<T>(_ items: [T], query text: String, name: (T) -> String) -> Int {
        let q = query(text)
        guard !q.isEmpty else { return 0 }
        return items.reduce(0) { $0 + (match(q, name: name($1)).all ? 1 : 0) }
    }
}

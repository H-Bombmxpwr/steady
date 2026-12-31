import Foundation

// MARK: - Amounts

/// "1 1/2 cups flour, sifted" → 354.9 ml of flour, sifted.
///
/// Only conversions that are always true happen here: ounces to grams, cups to
/// millilitres. A cup of flour stays a volume, because its weight would be a
/// guess.
enum RecipeAmount {
    private static let fractions: [Character: Double] = ["½": 0.5, "⅓": 1.0 / 3, "⅔": 2.0 / 3, "¼": 0.25, "¾": 0.75, "⅛": 0.125, "⅜": 0.375, "⅝": 0.625, "⅞": 0.875, "⅕": 0.2]

    private static let units: [(words: [String], unit: FoodBaseUnit, factor: Double)] = [
        (["g", "gr", "gram", "grams"], .grams, 1),
        (["kg", "kilo", "kilos", "kilogram", "kilograms"], .grams, 1000),
        (["oz", "ounce", "ounces"], .grams, 28.3495),
        (["lb", "lbs", "pound", "pounds"], .grams, 453.592),
        (["ml", "milliliter", "milliliters", "millilitre", "millilitres"], .milliliters, 1),
        (["l", "liter", "liters", "litre", "litres"], .milliliters, 1000),
        (["tsp", "tsps", "teaspoon", "teaspoons"], .milliliters, 4.92892),
        (["tbsp", "tbsps", "tbs", "tablespoon", "tablespoons"], .milliliters, 14.7868),
        (["cup", "cups"], .milliliters, 236.588)
    ]

    /// What a unit word means, or nil if it isn't a weight or a volume.
    static func unit(_ word: String?) -> (unit: FoodBaseUnit, factor: Double)? {
        guard let key = word?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .")) else { return nil }
        return units.first { $0.words.contains(key) }.map { ($0.unit, $0.factor) }
    }

    /// The first number in some text: "2", "1/2", "1 ½", "35g", "about 450 kcal".
    static func number(in text: String) -> Double? { leading(in: text[...], anywhere: true)?.value }

    private static func leading(in text: Substring, anywhere: Bool) -> (value: Double, rest: Substring)? {
        var rest = text
        if anywhere {
            guard let start = rest.firstIndex(where: { $0.isASCII && $0.isNumber || fractions[$0] != nil }) else { return nil }
            if start > rest.startIndex, "-−".contains(rest[rest.index(before: start)]) { return nil }
            rest = rest[start...]
        } else {
            rest = rest.drop { $0.isWhitespace }
        }
        func plain() -> Double? {
            let digits = rest.prefix { $0.isASCII && $0.isNumber || $0 == "." || $0 == "," }
            guard let first = digits.first, first.isNumber else { return nil }
            var word = String(digits)
            while let last = word.last, !last.isNumber { word.removeLast() }
            rest = rest.dropFirst(word.count)
            // 1,200 is thousands; 1,5 is one and a half.
            if word.range(of: #"^\d{1,3}(,\d{3})+(\.\d+)?$"#, options: .regularExpression) != nil { word = word.replacingOccurrences(of: ",", with: "") }
            return Double(word.replacingOccurrences(of: ",", with: "."))
        }
        func mark() -> Double? {
            let after = rest.drop { $0 == " " }
            guard let c = after.first, let value = fractions[c] else { return nil }
            rest = after.dropFirst()
            return value
        }
        if let only = mark() { return (only, rest) }
        guard var value = plain() else { return nil }
        if rest.first == "/" || rest.first == "⁄" {
            let before = rest
            rest = rest.dropFirst()
            if let under = plain(), under > 0 { value /= under } else { rest = before }
        } else if let extra = mark() {
            value += extra
        } else if rest.first == " " {
            // "1 1/2"
            let before = rest
            rest = rest.dropFirst()
            if let over = plain(), rest.first == "/" || rest.first == "⁄" {
                rest = rest.dropFirst()
                if let under = plain(), under > 0, over < under { value += over / under } else { rest = before }
            } else { rest = before }
        }
        return value.isFinite ? (value, rest) : nil
    }

    /// One ingredient line. The wording is always kept in `originalText`.
    static func ingredient(_ line: String) -> RecipeIngredient? {
        let text = line.trimmingCharacters(in: CharacterSet(charactersIn: " \t-–—•*·▪️◦●✅✔️☑️➡️👉🔸🔹").union(.whitespaces))
        guard text.contains(where: \.isLetter) else { return nil }
        var rest = text[...]
        var quantity: Double?
        var unit = FoodBaseUnit.count
        if let (value, after) = leading(in: rest, anywhere: false), value > 0 {
            quantity = value
            rest = after
            // "2-3 cloves", "2 to 3 cloves": the first is the safe one to buy.
            if let range = rest.range(of: #"^\s*(-|–|to)\s*(?=[\d½⅓⅔¼¾])"#, options: .regularExpression) {
                if let (_, past) = leading(in: rest[range.upperBound...], anywhere: false) { rest = past }
            }
            rest = rest.drop { $0.isWhitespace }
            let word = rest.prefix { $0.isLetter || $0 == "." }
            if let known = Self.unit(String(word)) {
                quantity = value * known.factor
                unit = known.unit
                rest = rest[word.endIndex...]
            }
        }
        var name = rest.trimmingCharacters(in: .whitespaces)
        var notes: [String] = []
        while let r = name.range(of: #"\([^)]*\)"#, options: .regularExpression) {
            notes.append(name[r].trimmingCharacters(in: CharacterSet(charactersIn: "() ")))
            name.removeSubrange(r)
        }
        if let comma = name.firstIndex(of: ",") {
            notes.append(name[name.index(after: comma)...].trimmingCharacters(in: .whitespaces))
            name = String(name[..<comma])
        }
        if let taste = name.range(of: #"\s*[-–]?\s*to taste\b"#, options: [.regularExpression, .caseInsensitive]) {
            name.removeSubrange(taste)
            notes.append("to taste")
        }
        name = name.replacingOccurrences(of: #"^of\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " .:;-–"))
        guard name.contains(where: \.isLetter) else { return nil }
        let note = notes.filter { !$0.isEmpty }.joined(separator: ", ")
        return RecipeIngredient(name: name, quantity: quantity, unit: unit, category: .guess(for: name),
                                note: note.isEmpty ? nil : note, originalText: text)
    }
}

extension RecipeIngredient {
    /// Steady used to weigh everything solid, so "1 cup flour" was kept as
    /// 120 g. For someone who measures in cups this goes back to what the
    /// recipe said, as long as the amount is still the one it came with. The
    /// calories are for the same amount of food, so they don't move.
    func measured(in system: FoodUnitSystem) -> RecipeIngredient {
        guard system == .us, unit == .grams, let quantity, quantity > 0, let food, food.source == "ai",
              let per = food.per, abs(per - quantity) <= quantity * 0.005,
              let written = originalText.flatMap(RecipeAmount.ingredient), written.unit == .milliliters,
              let volume = written.quantity, volume > 0,
              // Lighter than herbs or heavier than honey: one of them is wrong.
              (0.04...2).contains(quantity / volume) else { return self }
        var item = self
        item.unit = .milliliters
        item.quantity = volume
        item.food?.per = volume
        item.food?.grams = food.grams ?? quantity
        return item
    }
}

extension [RecipeIngredient] {
    private static let lines = NSCache<NSString, NSArray>()

    /// The same for a whole recipe. Imports used to lose an ingredient's own
    /// line, so it's looked for in the text the recipe was read from.
    func measured(in system: FoodUnitSystem, from text: String?) -> [RecipeIngredient] {
        guard system == .us else { return self }
        let lost = contains { $0.originalText == nil && $0.unit == .grams && $0.food?.source == "ai" }
        guard lost, let text, !text.isBlank else { return map { $0.measured(in: system) } }
        let written: [RecipeIngredient]
        if let kept = Self.lines.object(forKey: text as NSString) as? [RecipeIngredient] { written = kept } else {
            written = RecipeTextParser.parse(text).ingredients
            Self.lines.setObject(written as NSArray, forKey: text as NSString)
        }
        let words = written.map { Set(FoodWords.of($0.name)) }
        return map { item in
            guard item.originalText == nil else { return item.measured(in: system) }
            let name = Set(FoodWords.of(item.name))
            guard !name.isEmpty else { return item }
            // One line it could be, or it stays as it is.
            let same = written.indices.filter { words[$0] == name }
            let near = same.isEmpty ? written.indices.filter { words[$0].isSuperset(of: name) } : same
            guard near.count == 1 else { return item }
            var found = item
            found.originalText = written[near[0]].originalText
            let measured = found.measured(in: system)
            return measured == found ? item : measured
        }
    }
}

// MARK: - Reading a recipe without AI

/// Finds the recipe in a caption by its shape: a title, a list, some steps.
/// It isn't clever, but it works offline, with AI off, and when Gemini is
/// busy, and it never changes a word.
enum RecipeTextParser {
    struct Stated: Equatable {
        var calories: Double
        var protein, carbs, fat: Double?
    }

    struct Found: Equatable {
        var name = ""
        var servings: Double?
        var ingredients: [RecipeIngredient] = []
        var steps: [String] = []
        /// Per portion, as written.
        var stated: Stated?
        var isUseful: Bool { !ingredients.isEmpty }
    }

    private static func matches(_ line: String, _ pattern: String) -> Bool {
        line.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func first(_ text: String, _ patterns: [String]) -> Double? {
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else { continue }
            if let value = RecipeAmount.number(in: String(text[range])) { return value }
        }
        return nil
    }

    static func servings(in text: String) -> Double? {
        first(text, [#"\b(?:serves|servings?\s*:|makes|yields?\s*:?|portions?\s*:)\s*(?:about\s*)?(\d+)"#, #"\b(\d+)\s*(?:servings|portions|serves)\b"#])
            .flatMap { (1...48).contains($0) ? $0 : nil }
    }

    /// Calories a caption claims for one portion. Batch totals and the odd
    /// "1 tbsp oil (120 cal)" are left alone rather than read as a portion.
    static func stated(in text: String) -> Stated? {
        guard !matches(text, #"(whole|entire|total)\s+(batch|recipe)[^\n]{0,20}\d+\s*(k?cal)"#) else { return nil }
        let lines = text.components(separatedBy: .newlines).filter { line in
            guard matches(line, #"k?cals?\b|calories"#) else { return false }
            return matches(line, #"\b(protein|macros?|per|each|serving|portion)\b|(calories|kcal|cals?)\s*[:\-–]"#)
                || matches(line, #"^\D*\d[\d,]*\s*(k?cals?|calories)\b"#)
        }
        guard let calories = first(lines.joined(separator: "\n"), [#"\b(?:calories|kcal|cals?)\s*[:\-–]?\s*(\d[\d,]*)"#, #"(\d[\d,]*)\s*(?:k?cals?|calories)\b"#]),
              (20...4000).contains(calories) else { return nil }
        // "40g protein", "Protein: 40", and the shorthand "40P / 30C / 12F".
        func macro(_ words: String, _ letter: String) -> Double? {
            (first(text, ["\\b(?:\(words))\\s*[:\\-–]\\s*(\\d+(?:\\.\\d+)?)", "(\\d+(?:\\.\\d+)?)\\s*g?\\s*(?:of\\s+)?(?:\(words))\\b"])
                ?? first(text, ["\\b(?-i:\(letter))\\s*:\\s*(\\d+)", "\\b(\\d+)(?:\\s?g\\s?)?(?-i:\(letter))\\b"])).flatMap { $0 < 500 ? $0 : nil }
        }
        return Stated(calories: calories, protein: macro("protein", "P"), carbs: macro("carbohydrates|carbs?", "C"), fat: macro("fats?", "F"))
    }

    static func parse(_ text: String) -> Found {
        var found = Found()
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        enum Part { case before, ingredients, steps, after }
        var part = Part.before
        var loose: [RecipeIngredient] = []

        for line in lines where !line.isEmpty {
            // A line of nothing but hashtags or handles.
            if line.split(separator: " ").allSatisfy({ $0.hasPrefix("#") || $0.hasPrefix("@") }) { continue }
            let heading = line.trimmingCharacters(in: CharacterSet.letters.inverted)
            if heading.count < 60 {
                if matches(heading, #"^(the )?(ingredients?|what you.?ll need|you.?ll need|shopping list)\b"#) {
                    part = .ingredients
                    // "Ingredients: 2 eggs, 100 g oats"
                    if let colon = line.firstIndex(of: ":") { found.ingredients += list(String(line[line.index(after: colon)...])) }
                    continue
                }
                if matches(heading, #"^(the )?(instructions?|method|directions?|steps?|how to( make( it)?)?|preparation|recipe steps)$"#)
                    || matches(line, #"^\W*(instructions?|method|directions?|preparation)\s*:"#) {
                    part = .steps
                    if let colon = line.firstIndex(of: ":") {
                        let rest = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                        if !rest.isEmpty { found.steps.append(rest) }
                    }
                    continue
                }
                if matches(heading, #"^(macros?|nutrition( facts| info)?|per serving)\b"#) { part = .after; continue }
            }
            switch part {
            case .ingredients:
                if isAside(line) { continue }
                if let item = RecipeAmount.ingredient(line) { found.ingredients.append(item) }
            case .steps:
                if isAside(line) { continue }
                let step = line.replacingOccurrences(of: #"^\W*(step\s*)?\d+\s*[.):\-]?\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
                if step.contains(where: \.isLetter) { found.steps.append(step) }
            case .before:
                if found.name.isEmpty { found.name = title(line) }
                // No headings at all: anything that opens with a bullet and an
                // amount is an ingredient.
                if matches(line, #"^[-–•*·▪◦●✅✔☑🔸🔹]*\s*[\d½⅓⅔¼¾⅛][\d/.,½⅓⅔¼¾⅛ ]*\s*\p{L}"#), line.count < 90, !isAside(line),
                   let item = RecipeAmount.ingredient(line) { loose.append(item) }
            case .after: break
            }
        }
        if found.ingredients.isEmpty, loose.count >= 2 { found.ingredients = loose }
        found.servings = servings(in: text)
        found.stated = stated(in: text)
        return found
    }

    /// Yields, macros, sign-offs and sub-headings that sit inside a list.
    private static func isAside(_ line: String) -> Bool {
        line.hasSuffix(":") || line.hasPrefix("#") || line.hasPrefix("@")
            || matches(line, #"^\W*(serves|servings?|makes|yields?|macros?|calories|k?cal|protein|carbs?|fats?|fiber|per serving)\b"#)
            || matches(line, #"\b\d+\s*(k?cals?|calories)\b"#) || matches(line, #"\b(follow|save this|share this|tag a|link in bio|comment)\b"#)
    }

    private static func list(_ text: String) -> [RecipeIngredient] {
        guard text.contains(where: \.isLetter) else { return [] }
        return text.split(whereSeparator: { $0 == ";" || $0 == "," }).compactMap { RecipeAmount.ingredient(String($0)) }
    }

    /// A caption's first line, without the emoji and shouting around it.
    static func title(_ line: String) -> String {
        var name = String(line.unicodeScalars.filter { !($0.properties.isEmoji && $0.value > 0x238C) && $0.value != 0xFE0F && $0.value != 0x200D })
        if let tag = name.range(of: " #") { name = String(name[..<tag.lowerBound]) }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: " \t-–—•*!:|.\"“”"))
        if name.count > 80 {
            let sentence = name.prefix { !".!?\n".contains($0) }
            name = sentence.count <= 80 ? String(sentence) : String(name.prefix(80)).trimmingCharacters(in: .whitespaces)
        }
        return name
    }

    /// The recipe is somewhere this can't reach.
    static func pointsToComments(_ text: String) -> Bool {
        matches(text, #"(recipe|ingredients?|details|macros|full)[^.\n]{0,40}\b(in|check|see)?\b[^.\n]{0,15}\bcomments?\b"#)
            || matches(text, #"\b(pinned|first|top) comment\b"#)
    }
}

// MARK: - Captions

/// A post's caption, from the preview text its public page carries for link
/// previews: the same text Messages reads to draw a link. Nothing is signed
/// in to, and comments aren't there.
enum SocialCaption {
    static func isSocial(_ url: URL) -> Bool { site(url) != nil }

    static func site(_ url: URL) -> String? {
        let host = url.host?.lowercased() ?? ""
        let sites = ["instagram.com": "Instagram", "tiktok.com": "TikTok", "facebook.com": "Facebook", "fb.watch": "Facebook", "threads.net": "Threads", "threads.com": "Threads"]
        return sites.first { host == $0.key || host.hasSuffix("." + $0.key) }?.value
    }

    struct Found: Equatable {
        var text: String
        var author: String?
        /// The page only gave the start of it.
        var isCutOff: Bool
    }

    static func read(_ html: String) -> Found? {
        let title = meta("og:title", in: html), description = meta("og:description", in: html) ?? meta("description", in: html)
        // "Name on Instagram: "caption"" and "12 likes, 3 comments - name on
        // June 16, 2015: "caption". ". Whichever has more of it wins.
        let options = [title, description].compactMap { $0.flatMap(quoted) }
        var text = options.max { $0.count < $1.count }
        if text == nil, let description, !boilerplate(description) { text = description }
        guard let text, text.contains(where: \.isLetter), !boilerplate(text) else { return nil }
        let author = title.flatMap { $0.range(of: " on Instagram").map { String(title![..<$0.lowerBound]) } }
        let end = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return Found(text: end, author: author, isCutOff: end.hasSuffix("…") || end.hasSuffix("..."))
    }

    /// What a login page, a private account or a deleted post says.
    private static func boilerplate(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count < 3 || t.range(of: #"^(instagram|log ?in\b|login\b|tiktok( - make your day)?$|create an account|see (photos|instagram)|this (page|account)|page not found|facebook$)"#,
                                      options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func quoted(_ text: String) -> String? {
        guard let open = text.range(of: #":\s*["“]"#, options: .regularExpression) else { return nil }
        var body = String(text[open.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasSuffix(".") , body.dropLast().last.map({ "\"”".contains($0) }) == true { body.removeLast() }
        if let last = body.last, "\"”".contains(last) { body.removeLast() }
        return body.isEmpty ? nil : body
    }

    static func meta(_ name: String, in html: String) -> String? {
        let n = NSRegularExpression.escapedPattern(for: name)
        for pattern in [#"<meta[^>]*?(?:property|name)=["']\#(n)["'][^>]*?content="([^"]*)""#, #"<meta[^>]*?content="([^"]*)"[^>]*?(?:property|name)=["']\#(n)["']"#] {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                  let range = Range(match.range(at: 1), in: html) else { continue }
            let value = HTMLText.decode(String(html[range]))
            if !value.isBlank { return value }
        }
        return nil
    }
}

enum HTMLText {
    private static let names = ["amp": "&", "quot": "\"", "apos": "'", "lt": "<", "gt": ">", "nbsp": " ", "frac12": "½", "frac14": "¼", "frac34": "¾",
                                "deg": "°", "ndash": "–", "mdash": "—", "rsquo": "’", "lsquo": "‘", "ldquo": "“", "rdquo": "”", "hellip": "…", "eacute": "é"]

    /// "&#x1f35d; Mac &amp; cheese" → "🍝 Mac & cheese"
    static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = "", rest = text[...]
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let tail = rest[rest.index(after: amp)...]
            guard let end = tail.prefix(12).firstIndex(of: ";") else { out += "&"; rest = tail; continue }
            let code = tail[..<end]
            var value: String?
            if code.hasPrefix("#") {
                let digits = code.dropFirst()
                let number = digits.lowercased().hasPrefix("x") ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
                value = number.flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            } else { value = names[String(code)] }
            if let value { out += value; rest = tail[tail.index(after: end)...] } else { out += "&"; rest = tail }
        }
        return out + rest
    }
}

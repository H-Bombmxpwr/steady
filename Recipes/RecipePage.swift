import Foundation

/// Reads the structured recipe data most recipe sites publish on the page.
enum RecipePage {
    struct Found: Equatable {
        let name: String
        let ingredients: [String]
        let steps: [String]
        /// Per portion, as the page states them.
        var calories: Int?
        var protein: Int?
        var minutes: Int?
        var servings: Int?
        /// The rest of what the page states for a portion. Nil is "not
        /// stated", never zero.
        var carbs: Double?
        var fat: Double?
        var saturatedFat: Double?
        var fiber: Double?
        var sugar: Double?
        /// Milligrams.
        var sodium: Double?
        /// Milligrams.
        var cholesterol: Double?

        /// Nil without calories. Partial unless the page gives everything a
        /// nutrition label would, so what's missing isn't read as none.
        var perPortion: MeasuredNutrition? {
            guard let calories, calories > 0 else { return nil }
            var facts = NutritionFacts.macros(carbs: carbs ?? 0, fat: fat ?? 0, fiber: fiber ?? 0)
            facts.saturatedFatGrams = saturatedFat ?? 0
            facts.sugarGrams = sugar ?? 0
            facts.sodiumMg = sodium ?? 0
            facts.cholesterolMg = cholesterol ?? 0
            let known = [protein.map(Double.init), carbs, fat, saturatedFat, fiber, sugar, sodium, cholesterol]
            return MeasuredNutrition(calories: Double(calories), protein: Double(protein ?? 0), facts: facts,
                                     source: "recipe", partial: known.contains { $0 == nil })
        }

        /// Everything needed to save it as it's written, with nothing to guess.
        var isComplete: Bool {
            ingredients.count > 1 && steps.contains { !$0.isEmpty } && (1...48).contains(servings ?? 0)
                && (calories ?? 0) > 0 && protein != nil
        }
    }

    /// Reddit and the like: a post about a dish, with no recipe data to read.
    static func isDiscussion(_ url: URL) -> Bool { url.host?.hasSuffix("reddit.com") ?? false }

    private static func number(_ value: Any?) -> Int? {
        if let n = value as? NSNumber { return n.intValue }
        let text = (value as? [Any])?.first.map { "\($0)" } ?? value as? String ?? ""
        return first(in: text).map { Int($0.rounded()) }
    }

    /// "1,200 mg" is twelve hundred, not one.
    private static func first(in text: String) -> Double? {
        text.replacingOccurrences(of: #"(?<=\d),(?=\d{3}(\D|$))"#, with: "", options: .regularExpression)
            .firstMatch(of: /\d+(\.\d+)?/).flatMap { Double($0.0) }
    }

    /// An amount in grams, or in milligrams, whichever way the page wrote it.
    private static func weight(_ value: Any?, milligrams: Bool = false) -> Double? {
        if let n = value as? NSNumber { return n.doubleValue }
        guard let text = value as? String, let amount = first(in: text) else { return nil }
        let isMilligrams = text.range(of: #"\d\s*(mg|milligram)"#, options: [.regularExpression, .caseInsensitive]) != nil
        let isGrams = text.range(of: #"\d\s*(g|gram)s?\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        if milligrams { return isGrams ? amount * 1000 : amount }
        return isMilligrams ? amount / 1000 : amount
    }

    /// "PT1H30M" → 90
    static func minutes(iso text: String?) -> Int? {
        guard let m = text?.wholeMatch(of: /P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:[\d.]+S)?)?/) else { return nil }
        let total = (m.1.flatMap { Int($0) } ?? 0) * 1440 + (m.2.flatMap { Int($0) } ?? 0) * 60 + (m.3.flatMap { Int($0) } ?? 0)
        return total > 0 ? total : nil
    }

    /// Sites escape their recipe data: "&#8217;", "&frac12;", stray tags.
    private static func plain(_ text: String) -> String {
        let t = HTMLText.decode(HTMLText.decode(text).replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression))
            .replacingOccurrences(of: "⁄", with: "/")
        return t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    @Sendable static func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: request)
        // A recipe page that's bigger than this isn't a recipe page.
        return data.prefix(4_000_000)
    }

    /// The same, for a link someone is waiting on: a page that's gone says so
    /// instead of being read as a recipe.
    @Sendable static func open(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard ((response as? HTTPURLResponse)?.statusCode ?? 200) < 400 else { throw URLError(.fileDoesNotExist) }
        return data.prefix(4_000_000)
    }

    /// The picture a page offers: from its recipe data, or its share image.
    static func image(in html: String) -> String? {
        // The share image first: sites keep it working because every preview
        // uses it, while the one in the recipe data can be long gone.
        let patterns = [#"<meta[^>]+(?:property|name)=["']og:image["'][^>]+content=["']([^"']+)"#,
                        #"<meta[^>]+content=["']([^"']+)["'][^>]+(?:property|name)=["']og:image["']"#]
        for pattern in patterns {
            if let range = html.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                let tag = String(html[range])
                if let start = tag.range(of: "https://") {
                    let url = tag[start.lowerBound...].prefix { $0 != "\"" && $0 != "'" }
                    return AIFoodEstimator.validLink(direct(url.replacingOccurrences(of: "&amp;", with: "&")))
                }
            }
        }
        return recipeNodes(in: html).first.flatMap { imageURL(from: $0["image"]) }
    }

    /// Some sites point at an image proxy (i0.wp.com) that has forgotten the
    /// picture. The original behind it is still there.
    private static func direct(_ url: String) -> String {
        url.replacingOccurrences(of: #"^https://i\d\.wp\.com/"#, with: "https://", options: .regularExpression)
    }

    private static func imageURL(from value: Any?) -> String? {
        if let text = value as? String { return text.hasPrefix("https://") ? direct(text) : nil }
        if let list = value as? [Any] { return list.lazy.compactMap(imageURL).first }
        if let node = value as? [String: Any] { return imageURL(from: node["url"] ?? node["contentUrl"]) }
        return nil
    }

    private static func recipeNodes(in html: String) -> [[String: Any]] {
        let pattern = #"<script[^>]*application/ld\+json[^>]*>(.*?)</script>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive]) else { return [] }
        return regex.matches(in: html, range: NSRange(html.startIndex..., in: html)).compactMap { match in
            guard let body = Range(match.range(at: 1), in: html), let data = html[body].data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) else { return nil }
            return findRecipe(in: json)
        }
    }

    static func extract(from html: String) -> Found? {
        for recipe in recipeNodes(in: html) {
            let ingredients = ((recipe["recipeIngredient"] as? [String]) ?? []).map(plain).filter { !$0.isEmpty }
            let name = plain(recipe["name"] as? String ?? "")
            let nutrition = recipe["nutrition"] as? [String: Any]
            guard !name.isEmpty || !ingredients.isEmpty else { continue }
            return Found(name: name, ingredients: ingredients, steps: steps(from: recipe["recipeInstructions"]).map(plain),
                         calories: number(nutrition?["calories"]), protein: number(nutrition?["proteinContent"]),
                         minutes: minutes(iso: recipe["totalTime"] as? String), servings: number(recipe["recipeYield"]),
                         carbs: weight(nutrition?["carbohydrateContent"]), fat: weight(nutrition?["fatContent"]),
                         saturatedFat: weight(nutrition?["saturatedFatContent"]), fiber: weight(nutrition?["fiberContent"]),
                         sugar: weight(nutrition?["sugarContent"]), sodium: weight(nutrition?["sodiumContent"], milligrams: true),
                         cholesterol: weight(nutrition?["cholesterolContent"], milligrams: true))
        }
        return nil
    }

    private static func findRecipe(in json: Any) -> [String: Any]? {
        if let list = json as? [Any] { return list.lazy.compactMap(findRecipe).first }
        guard let node = json as? [String: Any] else { return nil }
        let type = node["@type"]
        if type as? String == "Recipe" || (type as? [String])?.contains("Recipe") == true { return node }
        return node["@graph"].flatMap(findRecipe)
    }

    private static func steps(from value: Any?) -> [String] {
        if let text = value as? String { return [text] }
        if let list = value as? [Any] { return list.flatMap(steps) }
        guard let node = value as? [String: Any] else { return [] }
        if let items = node["itemListElement"] { return steps(from: items) }
        return (node["text"] as? String).map { [$0] } ?? []
    }

    /// Plain page text for sites without structured data.
    static func text(from html: String, limit: Int = 12_000) -> String {
        // Line breaks are what tell one ingredient from the next, so the tags
        // that make them on the page make them here too.
        let marked = html
            .replacingOccurrences(of: #"(?s)<(script|style|svg|noscript|head)\b[^>]*>.*?</\1>"#, with: " ", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"(?s)<!--.*?-->"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"<(/?(p|div|li|ul|ol|h[1-6]|tr|section|article|table)|br)\b[^>]*>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        let stripped = HTMLText.decode(marked).components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
        return String(stripped.prefix(limit))
    }
}

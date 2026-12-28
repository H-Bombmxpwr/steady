import Foundation
import SwiftUI

/// Noom-style calorie-density buckets: green under 1 kcal/g, orange up to
/// 2.4, red above. Computed from per-100g data, or supplied by the AI for
/// described meals.
enum FoodDensity: String {
    case green, orange, red

    init?(caloriesPer100g: Double) {
        guard caloriesPer100g > 0 else { return nil }
        switch caloriesPer100g / 100 {
        case ..<1.0: self = .green
        case ..<2.4: self = .orange
        default: self = .red
        }
    }

    var color: Color {
        switch self {
        case .green: return .green
        case .orange: return .orange
        case .red: return .red
        }
    }

    var label: String {
        switch self {
        case .green: return "Green — low calorie density"
        case .orange: return "Orange — moderate calorie density"
        case .red: return "Red — high calorie density"
        }
    }
}

/// One food, nutrients per 100 g. Sourced from Open Food Facts (text search
/// or barcode scan); custom foods are entered manually.
struct FoodItem: Codable, Identifiable, Hashable {
    let n: String          // name
    let c: Double          // kcal / 100 g
    let p: Double          // protein g / 100 g
    let f: Double          // fat g / 100 g
    let cb: Double         // carbs g / 100 g
    let pd: String?        // household portion description (e.g. "1 cup")
    let pg: Double?        // gram weight of that portion
    var pu: Bool? = nil    // true when the source had no protein value
    var micro: Micro? = nil
    /// True for a food only known as "one serving" (a custom food logged
    /// with no weight): `pg` is a stand-in 100, and only servings make sense.
    var so: Bool? = nil
    /// The full panel per 100 g when it came from a log rather than a
    /// database — kept whole instead of squeezed through `Micro`.
    var fx: NutritionFacts? = nil
    /// Where a search result came from ("usda"); nil means Open Food Facts.
    var src: String? = nil
    /// Every portion USDA gives, on foods looked up for a described meal.
    var portions: [Portion]? = nil

    struct Portion: Codable, Hashable {
        /// "1 medium or regular slice".
        let t: String
        /// Grams.
        let g: Double
    }

    /// Extended nutrients per 100 g, when the source knows them.
    struct Micro: Codable, Hashable {
        var satFatG: Double = 0
        var transFatG: Double = 0
        var cholesterolMg: Double = 0
        var sodiumMg: Double = 0
        var fiberG: Double = 0
        var sugarG: Double = 0
        var potassiumMg: Double = 0
        var calciumMg: Double = 0
        var ironMg: Double = 0
    }

    var id: String { n }
    var name: String { n }
    var proteinKnown: Bool { !(pu ?? false) }
    var densityBucket: FoodDensity? { FoodDensity(caloriesPer100g: c) }

    func calories(grams: Double) -> Int { Int((c * grams / 100).rounded()) }
    func protein(grams: Double) -> Int { Int((p * grams / 100).rounded()) }

    var servingOnly: Bool { so ?? false }

    func facts(grams: Double) -> NutritionFacts {
        if let fx { return fx.scaled(by: grams / 100) }
        let m = micro ?? Micro()
        return NutritionFacts(carbsGrams: cb, fatGrams: f,
                              saturatedFatGrams: m.satFatG,
                              transFatGrams: m.transFatG,
                              cholesterolMg: m.cholesterolMg,
                              sodiumMg: m.sodiumMg,
                              fiberGrams: m.fiberG,
                              sugarGrams: m.sugarG,
                              addedSugarGrams: 0,   // OFF rarely splits added sugar out
                              potassiumMg: m.potassiumMg,
                              calciumMg: m.calciumMg,
                              ironMg: m.ironMg)
            .scaled(by: grams / 100)
    }
}

extension FoodItem {
    /// A food from your own log, as something that can be portioned again.
    /// With a weight it's per-100 g like anything else, and "your usual" is
    /// the serving; without one, the log itself is the one serving.
    init(log: FoodLog) { self.init(log: log, servings: 1) }

    /// `servings` is how many of them the log holds, so one is one again.
    init(log: FoodLog, servings: Double) {
        let g: Double? = (log.grams ?? 0) > 0 ? log.grams.map { $0 / servings } : nil
        let base: Double = g ?? 100
        let per100: Double = 100 / base / servings
        let kcal: Double = Double(log.calories) * per100
        let protein: Double = Double(log.proteinGrams) * per100
        let fat: Double = log.fatGrams * per100
        let carbs: Double = log.carbsGrams * per100
        self.init(n: log.name,
                  c: kcal,
                  p: protein,
                  f: fat,
                  cb: carbs,
                  pd: g == nil ? "1 serving" : "Your usual",
                  pg: base,
                  pu: false,
                  micro: nil,
                  so: g == nil,
                  fx: log.facts.scaled(by: per100))
    }

}

// MARK: - Open Food Facts (barcode + text search)

enum OpenFoodFacts {
    enum OFFError: LocalizedError {
        case rateLimited, unreachable
        var errorDescription: String? {
            switch self {
            case .rateLimited:
                return "Open Food Facts is rate-limiting — wait a few seconds, then try again."
            case .unreachable:
                return "Couldn't reach Open Food Facts — check your connection, or use Custom Food."
            }
        }
    }

    /// Per-100g nutrient block shared by barcode lookup and text search.
    /// OFF reports cholesterol/sodium/potassium/calcium/iron in grams.
    private struct Nutriments: Codable {
        let kcal: Double?
        let protein: Double?
        let fat: Double?
        let carbs: Double?
        let satFat: Double?
        let transFat: Double?
        let cholesterol: Double?
        let sodium: Double?
        let fiber: Double?
        let sugars: Double?
        let potassium: Double?
        let calcium: Double?
        let iron: Double?
        enum CodingKeys: String, CodingKey {
            case kcal = "energy-kcal_100g"
            case protein = "proteins_100g"
            case fat = "fat_100g"
            case carbs = "carbohydrates_100g"
            case satFat = "saturated-fat_100g"
            case transFat = "trans-fat_100g"
            case cholesterol = "cholesterol_100g"
            case sodium = "sodium_100g"
            case fiber = "fiber_100g"
            case sugars = "sugars_100g"
            case potassium = "potassium_100g"
            case calcium = "calcium_100g"
            case iron = "iron_100g"
        }

        var micro: FoodItem.Micro {
            FoodItem.Micro(satFatG: satFat ?? 0,
                           transFatG: transFat ?? 0,
                           cholesterolMg: (cholesterol ?? 0) * 1000,
                           sodiumMg: (sodium ?? 0) * 1000,
                           fiberG: fiber ?? 0,
                           sugarG: sugars ?? 0,
                           potassiumMg: (potassium ?? 0) * 1000,
                           calciumMg: (calcium ?? 0) * 1000,
                           ironMg: (iron ?? 0) * 1000)
        }
    }

    private static let nutrimentFields =
        "product_name,brands,nutriments,serving_size,serving_quantity"

    /// OFF's `serving_quantity` is a number on some products and a string on
    /// others; either way it's the serving's grams.
    private struct LooseNumber: Codable {
        let value: Double?
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let d = try? c.decode(Double.self) { value = d }
            else if let s = try? c.decode(String.self) { value = Double(s.replacingOccurrences(of: ",", with: ".")) }
            else { value = nil }
        }
        func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            try c.encode(value)
        }
    }

    /// The serving's grams: OFF's number when it has one, else whatever the
    /// description says ("1 tortilla (45 g)").
    private static func servingGrams(_ quantity: LooseNumber?, _ size: String?) -> Double? {
        if let q = quantity?.value, q > 0 { return q }
        return FoodMeasure.grams(inServingSize: size)
    }

    /// Fetch a product by barcode.
    static func lookup(barcode: String) async throws -> FoodItem? {
        let url = URL(string: "https://world.openfoodfacts.org/api/v2/product/\(barcode).json?fields=\(nutrimentFields)")!
        var request = URLRequest(url: url)
        request.setValue("75-fitness-ios - personal use", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: request)

        struct Response: Codable {
            struct Product: Codable {
                let productName: String?
                let nutriments: Nutriments?
                let servingSize: String?
                let servingQuantity: LooseNumber?
                enum CodingKeys: String, CodingKey {
                    case productName = "product_name"
                    case nutriments
                    case servingSize = "serving_size"
                    case servingQuantity = "serving_quantity"
                }
            }
            let status: Int
            let product: Product?
        }

        let decoded = try JSONDecoder().decode(Response.self, from: data)
        guard decoded.status == 1,
              let product = decoded.product,
              let nutriments = product.nutriments,
              let kcal = nutriments.kcal else { return nil }
        return FoodItem(n: product.productName ?? "Scanned item",
                        c: kcal,
                        p: nutriments.protein ?? 0,
                        f: nutriments.fat ?? 0,
                        cb: nutriments.carbs ?? 0,
                        pd: product.servingSize,
                        pg: servingGrams(product.servingQuantity, product.servingSize),
                        pu: nutriments.protein == nil,
                        micro: nutriments.micro)
    }

    // Session cache + retry: OFF's search endpoint 503s intermittently, so
    // transient failures retry silently and repeat queries never refetch.
    private static var cache: [String: [FoodItem]] = [:]
    private static let cacheLock = NSLock()

    /// Crowd-sourced text search across ~3M products — the main food search.
    ///
    /// OFF's newer search service goes first: fast and reliable. The classic
    /// US endpoint (better US coverage, but 503s about every other request)
    /// is the fallback. Only if both fail does anything surface. Empty
    /// results aren't cached, so a dry spell doesn't stick for the session.
    /// `page` counts from 1; each page is `limit` products.
    static func search(_ query: String, page: Int = 1, limit: Int = 40) async throws -> [FoodItem] {
        let key = "\(query)#\(page)#\(limit)"
        if let cached = cacheLock.withLock({ cache[key] }) { return cached }
        return try await fetchAndCache(query, page: page, limit: limit, key: key)
    }

    private static func fetchAndCache(_ query: String, page: Int, limit: Int, key: String) async throws -> [FoodItem] {
        var lastError: Error = OFFError.unreachable
        let attempts: [(Int) async throws -> [SearchProduct]] = [
            { try await widenedSearch(query, page: page, limit: $0) },
            { try await classicSearch(query, page: page, limit: $0) },
            { try await widenedSearch(query, page: page, limit: $0) }
        ]
        for (i, attempt) in attempts.enumerated() {
            try Task.checkCancellation()
            if i == 2 { try await Task.sleep(nanoseconds: 1_000_000_000) }
            do {
                let items = rank(build(try await attempt(limit)), for: query)
                if !items.isEmpty { cacheLock.withLock { cache[key] = items } }
                return items
            } catch {
                if Task.isCancelled { throw CancellationError() }
                lastError = error
            }
        }
        throw lastError
    }

    /// One product as either search endpoint returns it.
    private struct SearchProduct: Codable {
        let productName: String?
        let brands: LooseStrings?
        let nutriments: Nutriments?
        let servingSize: String?
        let servingQuantity: LooseNumber?
        enum CodingKeys: String, CodingKey {
            case productName = "product_name"
            case brands
            case nutriments
            case servingSize = "serving_size"
            case servingQuantity = "serving_quantity"
        }
    }

    /// Brands come as "Tyson, Walmart" from one endpoint and as
    /// ["xx:tyson", "walmart"] from the other.
    private struct LooseStrings: Codable {
        let first: String?
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            let raw: String?
            if let s = try? c.decode(String.self) {
                raw = s.split(separator: ",").first.map(String.init)
            } else if let a = try? c.decode([String].self) {
                raw = a.first
            } else {
                raw = nil
            }
            var cleaned = raw?.trimmingCharacters(in: .whitespaces) ?? ""
            if let colon = cleaned.firstIndex(of: ":"), cleaned.distance(from: cleaned.startIndex, to: colon) <= 3 {
                cleaned = String(cleaned[cleaned.index(after: colon)...])
            }
            first = cleaned.isEmpty ? nil : cleaned
        }
        func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            try c.encode(first)
        }
    }

    private static func get(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("75-fitness-ios - personal use", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw http.statusCode == 429 ? OFFError.rateLimited : OFFError.unreachable
        }
        return data
    }

    /// The classic search, on the US subdomain: US-market products with
    /// English names (the world index surfaces mostly European entries).
    private static func classicSearch(_ query: String, page: Int, limit: Int) async throws -> [SearchProduct] {
        var comps = URLComponents(string: "https://us.openfoodfacts.org/cgi/search.pl")!
        comps.queryItems = [
            URLQueryItem(name: "search_terms", value: query),
            URLQueryItem(name: "search_simple", value: "1"),
            URLQueryItem(name: "action", value: "process"),
            URLQueryItem(name: "json", value: "1"),
            URLQueryItem(name: "sort_by", value: "unique_scans_n"),
            URLQueryItem(name: "page_size", value: "\(limit)"),
            URLQueryItem(name: "page", value: "\(page)"),
            URLQueryItem(name: "fields", value: nutrimentFields)
        ]
        struct Response: Codable { let products: [SearchProduct]? }
        return try JSONDecoder().decode(Response.self, from: try await get(comps.url!)).products ?? []
    }

    /// The search service with synonyms and plurals folded in: every word
    /// required first ("(hot OR hots) ("hot dog" OR franks …)"); when that
    /// comes back thin, an any-word search tops it up, so "hebrew national
    /// hot dog" still finds Hebrew National Beef Franks. Ranking sorts the
    /// mix out afterwards.
    /// Paging stays stateless: once the strict pages run dry, later pages
    /// are any-word pages.
    private static func widenedSearch(_ query: String, page: Int, limit: Int) async throws -> [SearchProduct] {
        let strict = FoodSearch.offStrictQuery(query)
        guard !strict.isEmpty else { return try await searchService(query, page: page, limit: limit) }
        let hits = try await searchService(strict, page: page, limit: limit)
        guard hits.count < limit / 2 else { return hits }
        let anyWord = (try? await searchService(FoodSearch.offAnyWordQuery(query), page: page, limit: limit)) ?? []
        return hits + anyWord
    }

    /// OFF's newer search service ("search-a-licious"). Takes its query
    /// language: OR, parentheses, quoted phrases, trailing * wildcards.
    private static func searchService(_ query: String, page: Int, limit: Int) async throws -> [SearchProduct] {
        var comps = URLComponents(string: "https://search.openfoodfacts.org/search")!
        comps.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "langs", value: "en"),
            URLQueryItem(name: "page_size", value: "\(limit)"),
            URLQueryItem(name: "page", value: "\(page)"),
            URLQueryItem(name: "fields", value: nutrimentFields)
        ]
        struct Response: Codable { let hits: [SearchProduct]? }
        return try JSONDecoder().decode(Response.self, from: try await get(comps.url!)).hits ?? []
    }

    /// Products with a name and calories, as foods, names cleaned up. One
    /// entry per name: OFF lists the same product under several barcodes
    /// (same name, same numbers), and the list is keyed by name.
    private static func build(_ products: [SearchProduct]) -> [FoodItem] {
        var seen = Set<String>()
        return products.compactMap { p in
            guard let name = p.productName?.trimmingCharacters(in: .whitespaces), !name.isEmpty,
                  let kcal = p.nutriments?.kcal else { return nil }
            let display = FoodSearch.displayName(name, brand: p.brands?.first)
            guard seen.insert(FoodSearch.key(display)).inserted else { return nil }
            return FoodItem(n: display, c: kcal,
                            p: p.nutriments?.protein ?? 0,
                            f: p.nutriments?.fat ?? 0,
                            cb: p.nutriments?.carbs ?? 0,
                            pd: p.servingSize,
                            pg: servingGrams(p.servingQuantity, p.servingSize),
                            pu: p.nutriments?.protein == nil,
                            micro: p.nutriments?.micro)
        }
    }

    /// OFF orders by scan popularity, not text relevance, so results are
    /// re-ranked by `FoodSearch`; popularity breaks ties.
    private static func rank(_ items: [FoodItem], for query: String) -> [FoodItem] {
        FoodSearch.rank(items, query: query, name: \.n)
    }
}

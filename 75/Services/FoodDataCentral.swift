import Foundation

/// USDA FoodData Central: generic foods with household servings ("1 regular
/// hot dog = 57 g"), US branded products, and classic fast food. Searched
/// alongside Open Food Facts and ranked together.
///
/// Key: `STEADY_FDC_KEY` in the environment (handy for tests), else
/// `FDCAPIKey` in Resources/Secrets.plist (git-ignored), else USDA's shared
/// DEMO_KEY. Failures — rate limits included — are silent: a 429 starts a
/// 15-minute cool-down and Open Food Facts carries the search meanwhile.
enum FoodDataCentral {
    static let apiKey: String = {
        let env = ProcessInfo.processInfo.environment["STEADY_FDC_KEY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !env.isEmpty { return env }
        if let url = Bundle.main.url(forResource: "Secrets", withExtension: "plist"),
           let dict = NSDictionary(contentsOf: url) as? [String: Any],
           let key = (dict["FDCAPIKey"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !key.isEmpty {
            return key
        }
        return "DEMO_KEY"
    }()

    static let coolDown: TimeInterval = 15 * 60

    private static let lock = NSLock()
    private static var pausedUntil: Date?
    private static var cache: [String: [FoodItem]] = [:]

    /// One page of foods for what was typed — empty on any failure.
    /// `asEaten` leaves out brands and lab samples: foods as people describe
    /// them, where "NFS" is USDA's entry for when no more was said.
    static func search(_ query: String, page: Int = 1, pageSize: Int = 25, asEaten: Bool = false) async -> [FoodItem] {
        let text = FoodSearch.words(query).joined(separator: " ")
        guard !text.isEmpty else { return [] }
        let cacheKey = "\(text)#\(page)#\(pageSize)#\(asEaten)"
        if let hit = lock.withLock({ cache[cacheKey] }) { return hit }
        if let until = lock.withLock({ pausedUntil }), until > Date() { return [] }

        var comps = URLComponents(string: "https://api.nal.usda.gov/fdc/v1/foods/search")!
        comps.queryItems = [URLQueryItem(name: "api_key", value: apiKey)]
        var request = URLRequest(url: comps.url!)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "query": text,
            "pageSize": pageSize,
            "pageNumber": page,
            "dataType": asEaten ? ["Survey (FNDDS)"] : ["Survey (FNDDS)", "Foundation", "SR Legacy", "Branded"]
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                if http.statusCode == 429 || http.statusCode == 403 {
                    lock.withLock { pausedUntil = Date().addingTimeInterval(coolDown) }
                }
                return []
            }
            let items = foods(from: data, portions: asEaten)
            if !items.isEmpty { lock.withLock { cache[cacheKey] = items } }
            return items
        } catch {
            return []
        }
    }

    /// The branded food with one of these barcodes; the newest entry when it's
    /// listed more than once. nil on any failure, like search.
    static func lookup(barcodes: [String]) async -> FoodItem? {
        if let until = lock.withLock({ pausedUntil }), until > Date() { return nil }
        guard !barcodes.isEmpty, let url = URL(string: "https://api.nal.usda.gov/fdc/v1/foods/search?api_key=\(apiKey)") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Any of the words may match, so one request tries every length.
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "query": barcodes.joined(separator: " "), "pageSize": 10, "dataType": ["Branded"],
            "sortBy": "publishedDate", "sortOrder": "desc"
        ] as [String: Any])
        guard let (data, response) = try? await URLSession.shared.data(for: request) else { return nil }
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
            if status == 429 || status == 403 { lock.withLock { pausedUntil = Date().addingTimeInterval(coolDown) } }
            return nil
        }
        return food(barcodes: barcodes, in: data)
    }

    static func food(barcodes: [String], in data: Data) -> FoodItem? {
        func bare(_ s: String) -> Substring { s.drop { $0 == "0" } }
        let wanted = Set(barcodes.map(bare))
        // A code can also turn up as a word in some other product's text.
        return (try? JSONDecoder().decode(Response.self, from: data))?.foods?
            .filter { $0.gtinUpc.map { wanted.contains(bare($0)) } ?? false }
            .lazy.compactMap(item).first
    }

    // MARK: Decoding

    struct Response: Decodable {
        let foods: [Food]?
    }

    struct Food: Decodable {
        var gtinUpc: String? = nil
        let description: String?
        let dataType: String?
        let brandOwner: String?
        let brandName: String?
        let servingSize: Double?
        let servingSizeUnit: String?
        let householdServingFullText: String?
        let foodNutrients: [Nutrient]?
        let foodMeasures: [Measure]?
    }

    struct Nutrient: Decodable {
        let nutrientNumber: String?
        let value: Double?
    }

    struct Measure: Decodable {
        let disseminationText: String?
        let gramWeight: Double?
    }

    /// Foods with a name and calories. All search nutrients are per 100 g;
    /// minerals and cholesterol are already in mg.
    static func foods(from data: Data, portions: Bool = false) -> [FoodItem] {
        guard let decoded = try? JSONDecoder().decode(Response.self, from: data) else { return [] }
        return (decoded.foods ?? []).compactMap { food in
            var made = item(food)
            if portions {
                made?.portions = (food.foodMeasures ?? []).compactMap { m in
                    guard let text = m.disseminationText, let grams = m.gramWeight, grams > 0 else { return nil }
                    return .init(t: text, g: grams)
                }
            }
            return made
        }
    }

    static func item(_ food: Food) -> FoodItem? {
        guard let name = food.description?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
        var n: [String: Double] = [:]
        for nutrient in food.foodNutrients ?? [] {
            if let number = nutrient.nutrientNumber, let value = nutrient.value, n[number] == nil {
                n[number] = value
            }
        }
        // 208 is kcal; Foundation foods sometimes only carry the Atwater figures.
        guard let kcal = n["208"] ?? n["958"] ?? n["957"], kcal > 0 else { return nil }

        let display = FoodSearch.displayName(name, brand: food.brandName ?? food.brandOwner)
        let serving = Self.serving(food)
        return FoodItem(n: display, c: kcal,
                        p: n["203"] ?? 0,
                        f: n["204"] ?? 0,
                        cb: n["205"] ?? 0,
                        pd: serving?.text,
                        pg: serving?.grams,
                        pu: n["203"] == nil,
                        micro: FoodItem.Micro(satFatG: n["606"] ?? 0,
                                              transFatG: n["605"] ?? 0,
                                              cholesterolMg: n["601"] ?? 0,
                                              sodiumMg: n["307"] ?? 0,
                                              fiberG: n["291"] ?? 0,
                                              sugarG: n["269"] ?? 0,
                                              potassiumMg: n["306"] ?? 0,
                                              calciumMg: n["301"] ?? 0,
                                              ironMg: n["303"] ?? 0),
                        src: "usda")
    }

    /// A household serving: the label's for branded foods ("1 HOT DOG" =
    /// 57 g), the first real measure for generic ones ("1 regular" = 57 g).
    static func serving(_ food: Food) -> (text: String, grams: Double)? {
        // Some entries say "MG" for what are plainly grams.
        if let size = food.servingSize, size > 0, let unit = food.servingSizeUnit?.lowercased(),
           ["g", "grm", "ml", "mlt"].contains(unit) || (unit == "mg" && size >= 5) {
            let text = food.householdServingFullText?.trimmingCharacters(in: .whitespaces)
            return ((text?.isEmpty == false ? text!.lowercased() : "1 serving"), size)
        }
        let measures = (food.foodMeasures ?? []).filter {
            ($0.gramWeight ?? 0) > 0 && !($0.disseminationText ?? "").isEmpty
        }
        let pick = measures.first { $0.disseminationText != "Quantity not specified" } ?? measures.first
        guard let pick, let text = pick.disseminationText, let grams = pick.gramWeight else { return nil }
        return (text, grams)
    }
}

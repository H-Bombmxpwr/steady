import Foundation

/// The recipes that come with the app (`RecipeCatalog.json`, a snapshot of real
/// recipe sites), for a phone that hasn't downloaded Discover's feed or whose
/// feed is short. Anything newer comes from Steady's server: see `DiscoverStore`.
struct RecipeCatalog: Codable, Equatable {
    var fetchedAt: Date
    var ideas: [RecipeIdea]

    static func bundled() -> RecipeCatalog? {
        guard let url = Bundle.main.url(forResource: "RecipeCatalog", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return decodeSnapshot(data)
    }

    /// The data script's format.
    static func decodeSnapshot(_ data: Data) -> RecipeCatalog? {
        struct Payload: Decodable {
            struct Idea: Decodable {
                let title: String
                let why: String?
                let approxCalories: Int?
                let protein: Int?
                let minutes: Int?
                let ingredients: [String]?
                let tags: [String]?
                let sourceName: String?
                let sourceURL: String?
                let imageURL: String?
                let list: String?
                let crockPot: Bool?
                let partialIngredients: Bool?
            }
            let generatedAt: Date
            let ideas: [Lossy<Idea>]
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let payload = try? decoder.decode(Payload.self, from: data) else { return nil }
        let ideas = payload.ideas.compactMap(\.value).map {
            RecipeIdea(title: $0.title, why: $0.why ?? "", calories: $0.approxCalories, protein: $0.protein,
                       minutes: $0.minutes, sourceName: $0.sourceName,
                       sourceURL: AIFoodEstimator.validLink($0.sourceURL),
                       imageURL: AIFoodEstimator.validLink($0.imageURL),
                       ingredients: $0.ingredients, partialIngredients: $0.partialIngredients, crockPot: $0.crockPot, tags: $0.tags, list: $0.list)
        }
        guard !ideas.isEmpty else { return nil }
        return RecipeCatalog(fetchedAt: payload.generatedAt, ideas: ideas)
    }

    /// Ideas worth offering: not rejected, not excluded.
    func usable(taste: TasteProfile, restrictions: FoodRestrictions) -> [RecipeIdea] {
        ideas.filter { idea in
            // With an allergy or a diet set, a dish whose ingredients aren't
            // known can't be vouched for.
            if !restrictions.allergies.isEmpty || !restrictions.diets.isEmpty, (idea.ingredients ?? []).isEmpty || idea.partialIngredients == true { return false }
            return !taste.rejects(idea.title) && restrictions.conflict(in: [idea.title] + (idea.ingredients ?? [])) == nil
        }
    }
}

extension RecipeIdea {
    /// Why it's listed, led by how new it is today. The list is kept for
    /// weeks, so "New this week" is worked out when it's read, not stored.
    func reason(now: Date = Date()) -> String {
        if let publishedAt, let signal = Self.signal(published: publishedAt, now: now) {
            return "\(signal)\(sourceName.map { " on \($0)" } ?? ""). \(why)".trimmingCharacters(in: .whitespaces)
        }
        // Lists saved before dates were kept said this of everything.
        let old = "New this week on "
        return why.hasPrefix(old) ? "From " + why.dropFirst(old.count) : why
    }

    /// "New this week" only when it is.
    static func signal(published: Date?, now: Date = Date()) -> String? {
        guard let published, published <= now.addingTimeInterval(86_400) else { return nil }
        if now.timeIntervalSince(published) < 7 * 86_400 { return "New this week" }
        let sameYear = Calendar.current.isDate(published, equalTo: now, toGranularity: .year)
        let style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        return "Published \(published.formatted(sameYear ? style : style.year()))"
    }
}

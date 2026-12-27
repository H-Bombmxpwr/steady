import Foundation

/// Online food search: Open Food Facts and USDA FoodData Central queried
/// together, merged, and ranked as one list by `FoodSearch`.
enum FoodSearchService {
    static let offPageSize = 40
    static let usdaPageSize = 25

    /// One page of results for what was typed (pages count from 1). Throws
    /// only when Open Food Facts failed and USDA had nothing either — one
    /// source down is not an error.
    static func search(_ query: String, page: Int = 1) async throws -> [FoodItem] {
        let key = "\(FoodSearch.key(query))#\(page)"
        if let hit = lock.withLock({ cache[key] }) { return hit }
        async let usda = FoodDataCentral.search(query, page: page, pageSize: usdaPageSize)
        let off: Result<[FoodItem], Error>
        do { off = .success(try await OpenFoodFacts.search(query, page: page, limit: offPageSize)) }
        catch { off = .failure(error) }
        let fdc = await usda
        try Task.checkCancellation()

        switch off {
        case .failure(let error) where fdc.isEmpty:
            throw error
        case .failure:
            // Half an answer is worth showing but not worth keeping.
            return merge([], fdc, query: query)
        case .success(let items):
            let merged = merge(items, fdc, query: query)
            if !merged.isEmpty {
                lock.withLock {
                    if cache.count >= 60 { cache.removeAll() }
                    cache[key] = merged
                }
            }
            return merged
        }
    }

    /// This session's answers, so backspacing to a word already searched
    /// shows its results at once.
    private static let lock = NSLock()
    private static var cache: [String: [FoodItem]] = [:]

    /// A later page tacked onto what's already showing: the rows on screen
    /// keep their order, new foods (ranked among themselves) go after, and
    /// names already listed are skipped.
    static func append(_ next: [FoodItem], to shown: [FoodItem]) -> [FoodItem] {
        var seen = Set(shown.map { FoodSearch.key($0.n) })
        return shown + next.filter { seen.insert(FoodSearch.key($0.n)).inserted }
    }

    /// Both lists interleaved (so ties don't always favour one source),
    /// one entry per name, then ranked.
    static func merge(_ a: [FoodItem], _ b: [FoodItem], query: String) -> [FoodItem] {
        var seen = Set<String>()
        var mixed: [FoodItem] = []
        for i in 0..<max(a.count, b.count) {
            for item in [i < a.count ? a[i] : nil, i < b.count ? b[i] : nil].compactMap({ $0 })
            where seen.insert(FoodSearch.key(item.n)).inserted {
                mixed.append(item)
            }
        }
        return FoodSearch.rank(mixed, query: query, name: \.n)
    }
}

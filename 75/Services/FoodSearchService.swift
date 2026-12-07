import Foundation

/// Online food search: Open Food Facts and USDA FoodData Central queried
/// together, merged, and ranked as one list by `FoodSearch`.
enum FoodSearchService {
    /// Results for what was typed. Throws only when Open Food Facts failed
    /// and USDA had nothing either — one source down is not an error.
    static func search(_ query: String) async throws -> [FoodItem] {
        async let usda = FoodDataCentral.search(query)
        let off: Result<[FoodItem], Error>
        do { off = .success(try await OpenFoodFacts.search(query)) }
        catch { off = .failure(error) }
        let fdc = await usda
        try Task.checkCancellation()

        switch off {
        case .failure(let error) where fdc.isEmpty:
            throw error
        case .failure:
            return merge([], fdc, query: query)
        case .success(let items):
            return merge(items, fdc, query: query)
        }
    }

    /// Both lists interleaved (so ties don't always favour one source),
    /// one entry per name, then ranked.
    static func merge(_ a: [FoodItem], _ b: [FoodItem], query: String) -> [FoodItem] {
        var seen = Set<String>()
        var mixed: [FoodItem] = []
        for i in 0..<max(a.count, b.count) {
            for item in [i < a.count ? a[i] : nil, i < b.count ? b[i] : nil].compactMap({ $0 })
            where seen.insert(item.n.lowercased()).inserted {
                mixed.append(item)
            }
        }
        return FoodSearch.rank(mixed, query: query, name: \.n)
    }
}

#if DEBUG
import SwiftUI

/// Made-up arrangements of real recipes, to design and test with:
/// `-openDiscover -sampleDiscover`. Never in a release build.
@MainActor
enum DiscoverSample {
    static let isOn = CommandLine.arguments.contains("-sampleDiscover")
    /// No feed at all, to see what Discover says then.
    static let isEmpty = CommandLine.arguments.contains("-emptyDiscover")
    /// Opens the app on Discover.
    static let opens = CommandLine.arguments.contains("-openDiscover")

    static let feed: DiscoverFeed = {
        let now = Date()
        func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }
        let real = (RecipeCatalog.bundled()?.ideas ?? []).filter { ["Skinnytaste", "Well Plated", "Downshiftology"].contains($0.sourceName ?? "") }
        var items = real.prefix(10).enumerated().map { i, idea in
            DiscoverItem(id: "recipe-\(i)", kind: .recipe, title: idea.title, source: idea.sourceName ?? "", platform: "site", url: idea.sourceURL ?? "",
                         image: idea.imageURL, publishedAt: ago(Double(i) * 9 + 3), minutes: idea.minutes, servings: 4, ingredients: idea.ingredients,
                         partialIngredients: idea.partialIngredients,
                         nutrition: .init(calories: idea.calories.map(Double.init), protein: idea.protein.map(Double.init), carbs: 38, fat: 11,
                                          saturatedFat: i % 2 == 0 ? 2 : 7, fiber: i % 2 == 0 ? 9 : nil),
                         crockPot: idea.crockPot, tags: idea.tags)
        }
        let videos = [("2mBhR_qPHRQ", 630_796), ("0npZBzpDyI4", 4_653_882)].enumerated().map { i, video in
            DiscoverItem(id: "video-\(i)", kind: .video, title: i == 0 ? "Paper Towel Hack" : "I Tried The World's Best Buffets",
                         source: "Joshua Weissman", platform: "youtube", url: "https://www.youtube.com/shorts/\(video.0)",
                         image: "https://i.ytimg.com/vi/\(video.0)/hqdefault.jpg", publishedAt: ago(Double(20 + i * 30)),
                         videoID: video.0, views: video.1, tags: ["high protein"])
        }
        let place = DiscoverItem(id: "place-0", kind: .restaurant, title: "Sample: Grilled Chicken Protein Bowl", source: "Brand Eating", platform: "news",
                                 url: "https://www.brandeating.com/", publishedAt: ago(5), chain: "Chipotle")
        if items.count > 2 { items.insert(videos[0], at: 1); items.insert(place, at: 3); items.append(videos[1]) }
        return DiscoverFeed(generatedAt: ago(1), items: items)
    }()

    static let goals = BloodWorkGoals(sample: [.init(goal: .cholesterol, text: "LDL 142", date: Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 3))!)])
}

extension BloodWorkGoals {
    init(sample readings: [Reading]) { self.readings = readings }
}
#endif

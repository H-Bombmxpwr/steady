import SwiftData
import SwiftUI

/// The app's side of sharing: recipes finished in the share sheet go into the
/// library, and ones still waiting are pointed out.
@MainActor
final class SharedRecipes: ObservableObject {
    static let shared = SharedRecipes()
    enum Notice: Equatable { case added(String), waiting(Int) }
    @Published var notice: Notice?
    /// Waiting ones already pointed out, so opening the app doesn't nag.
    private var mentioned: Set<String> = []

    func collect(into context: ModelContext, inbox: RecipeInbox = .shared) {
        publishSettings(from: context)
        let items = inbox.items()
        var added: [String] = []
        for item in items {
            guard let draft = item.finished else { continue }
            // If the app stopped between saving one and clearing it out of the
            // inbox, it's already here.
            let uid = draft.id.uuidString
            let here = (try? context.fetchCount(FetchDescriptor<SavedMeal>(predicate: #Predicate { $0.uidRaw == uid }))) ?? 0
            if here == 0 {
                let meal = draft.makeSavedMeal()
                meal.uidRaw = uid
                context.insert(meal)
                // Not saved: it stays in the inbox for next time.
                do { try context.save() } catch { context.delete(meal); continue }
                added.append(meal.name)
            }
            inbox.remove(item.id)
        }
        let waiting = items.filter { $0.finished == nil }
        if !added.isEmpty {
            notice = .added(added.count == 1 ? added[0] : "\(added.count) recipes")
        } else if waiting.contains(where: { !mentioned.contains($0.id) }) {
            notice = .waiting(waiting.count)
        }
        mentioned.formUnion(waiting.map(\.id))
    }

    func publishSettings(from context: ModelContext) {
        let plan = try? context.fetch(FetchDescriptor<Plan>(sortBy: [SortDescriptor(\.createdAt)])).first
        if let plan { SharedSettings.books = plan.recipeBooks((try? context.fetch(FetchDescriptor<SavedMeal>())) ?? []) }
        SharedSettings.publish(restrictions: plan.map { FoodRestrictions(plan: $0) }, units: plan?.foodPlanning.unitSystem)
    }
}

extension FoodRestrictions {
    init(plan: Plan) {
        self.init(avoid: plan.dislikedFoods, allergies: plan.foodPlanning.allergies, diets: plan.foodPlanning.diets)
    }
}

struct SharedRecipeBanner: ViewModifier {
    @ObservedObject private var shared = SharedRecipes.shared
    @Query(sort: \Plan.createdAt) private var plans: [Plan]
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @State private var showingLibrary = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let notice = shared.notice, !plans.isEmpty {
                    Button {
                        shared.notice = nil
                        showingLibrary = true
                    } label: {
                        Label(text(notice), systemImage: "book.closed.fill")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                            .padding(.horizontal, 16).padding(.vertical, 12)
                            .background(.regularMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(Theme.hairline))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                    .accessibilityHint("Opens your recipes")
                    .accessibilityIdentifier("shared.banner")
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: notice) {
                        try? await Task.sleep(for: .seconds(8))
                        if !Task.isCancelled { withAnimation { shared.notice = nil } }
                    }
                }
            }
            .animation(.spring(duration: 0.35), value: shared.notice)
            .sheet(isPresented: $showingLibrary) {
                if let plan = plans.first, let profile = profiles.first {
                    NavigationStack { RecipeLibraryView(plan: plan, profile: profile) }.themedRoot()
                }
            }
    }

    private func text(_ notice: SharedRecipes.Notice) -> String {
        switch notice {
        case .added(let name): return "Added \(name) to your recipes"
        case .waiting(let count): return count == 1 ? "1 shared recipe to review" : "\(count) shared recipes to review"
        }
    }
}

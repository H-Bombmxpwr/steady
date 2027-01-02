import Foundation

/// What Settings → AI & Estimates shows: every prompt Steady sends.
extension AIFoodEstimator {
    /// A human-readable preview of one prompt the app can send, with the
    /// parts you enter shown as ‹placeholders›. Built from the same guidance
    /// and schema constants the live calls use, so what's shown here can't
    /// drift from what's actually sent.
    struct PromptInfo: Identifiable {
        let id: String
        let title: String
        let whenUsed: String       // when this call fires
        let sends: String          // what leaves the device
        let grounded: Bool         // runs with Google Search grounding
        var onPhone = false        // Apple's on-device model
        let template: String       // the prompt, user input as ‹placeholders›

        var groundingNote: String {
            grounded
                ? "Runs with Google Search so numbers can be checked against real published data (green “Looked up” badge). Falls back to a plain estimate if search is unavailable."
                : "A plain model call — no web search."
        }
    }

    /// Stands in for the meal you pick, where a prompt needs real numbers.
    private static let exampleLunch = MealBrief(label: "Lunch", calories: 600, carbGrams: 60, proteinGrams: 45, fatGrams: 20,
                                                role: nil, minutesBeforeSession: nil)

    /// Every prompt the app sends, in the order they appear in the app, with
    /// user-entered text replaced by ‹placeholders›.
    static var promptCatalog: [PromptInfo] {
        [
            PromptInfo(
                id: "describe-on-phone",
                title: "Describe Your Meal, on this phone",
                whenUsed: "When you've turned on Describe meals on this phone, or Gemini can't answer.",
                sends: "Nothing to an AI service. Foods that aren't in your own log are looked up by name in Open Food Facts and USDA.",
                grounded: false,
                onPhone: true,
                template: LocalMealEstimator.modelInstructions + "\n\n‹your meal description›"
            ),
            PromptInfo(
                id: "describe",
                title: "Describe Your Meal, with Gemini",
                whenUsed: "When you type or dictate a meal and tap Build My Meal, unless you've turned on Describe meals on this phone.",
                sends: "Only the meal text you entered.",
                grounded: true,
                template: """
                Break this meal description into separate food items and estimate the \
                full nutrition of each. \(nutritionGuidance)
                List EVERY distinct component or ingredient as its own item — never \
                merge two ingredients into one line. Oils, butter, cheeses, sauces, \
                and dressings each get their own item (feta and cream cheese are two \
                items; olive oil is never folded into the vegetables it's on). If the \
                user names an ingredient, it must appear as its own item. The \
                exception is something bought ready-made from a restaurant, store or \
                brand, like a slice of pizza or a burger: keep that as ONE item with \
                the whole item's numbers, and list only extras added to it.
                Meal: "‹your meal description›"
                Respond with only JSON:
                {"items": [{"name": "<short item name>", \
                "assumed": "<short: the exact portion you assumed for this item>", \
                \(nutritionSchema)}], \
                "assumed": "<one short sentence: overall assumptions about the meal>"}
                """),
            PromptInfo(
                id: "photo",
                title: "Photo of Food",
                whenUsed: "When you snap or pick a photo of a plate.",
                sends: "The food photo (downscaled) plus any notes you add.",
                grounded: true,
                template: """
                Identify every distinct food in this photo and estimate the full \
                nutrition of each from the portions shown. \(nutritionGuidance)
                List EVERY distinct component as its own item — never merge two \
                foods into one line; sauces, dressings, sides, and drinks each get \
                their own item. A slice of pizza, a burger or a sandwich is ONE item \
                with the whole item's numbers.
                The user adds: "‹your notes, if any›".
                Respond with only JSON:
                {"items": [{"name": "<short item name>", \
                "assumed": "<short: what you identified and the portion you assumed>", \
                \(nutritionSchema)}], \
                "assumed": "<one short sentence: overall assumptions about the plate>"}
                If there is no food in the photo, use {"items": []}.
                [the photo is attached alongside this text]
                """),
            PromptInfo(
                id: "recipe",
                title: "Recipe from a video",
                whenUsed: "When you import a YouTube link.",
                sends: "Only the link you pasted (the model watches the video itself).",
                grounded: true,
                template: """
                The user pasted a link to a recipe. Read the page (or watch the \
                video and read its description and top comments) to get the \
                ingredient list and quantities as precisely as you can, then \
                break the FULL recipe into its ingredients and estimate the \
                nutrition of each. \(nutritionGuidance)
                List EVERY ingredient as its own item. Base each item on the \
                amount used in the WHOLE recipe. Also report how many servings \
                the whole recipe makes.
                Link: ‹the link you pasted›
                Respond with only JSON:
                {"title": "<recipe name>", \
                "servings": <integer servings the whole recipe yields>, \
                "items": [{"name": "<ingredient>", \
                "assumed": "<the amount used in the whole recipe>", \
                \(nutritionSchema)}], \
                "assumed": "<one short sentence: overall assumptions>", \
                "note": "<if the link couldn't be read, why; else empty>"}
                """),
            PromptInfo(
                id: "estimate",
                title: "Estimate Nutrition",
                whenUsed: "“Estimate with AI” on a custom food or “Look up … online” in food search.",
                sends: "Only the food name you entered.",
                grounded: true,
                template: """
                Estimate the full nutrition for one typical serving of: "‹food name›". \
                \(nutritionGuidance)
                Respond with only JSON:
                {"food": {"name": "<short food name>", \(nutritionSchema)}, \
                "assumed": "<one short sentence: exactly what food and serving size you assumed>"}
                """),
            PromptInfo(
                id: "protein",
                title: "Fill in Missing Protein",
                whenUsed: "When a database entry has no protein value.",
                sends: "Only the food name.",
                grounded: false,
                template: """
                Estimate the protein content of this food: "‹food name›".
                Respond with only JSON:
                {"protein_grams_per_100g": <number, grams of protein per 100 grams>, \
                "assumed": "<short phrase: what food you assumed this is>"}
                """),
            PromptInfo(
                id: "day",
                title: "Summarize My Day",
                whenUsed: "The end-of-day review with swap suggestions.",
                sends: "Your calorie and protein targets and a list of what you ate that day (names and nutrition) — never anything identifying (lab numbers only if you turned that on).",
                grounded: false,
                template: """
                You are a supportive nutrition coach reviewing one day of eating. \
                Be specific and practical, never preachy. Suggestions must be food \
                SUBSTITUTIONS into what was actually eaten (swap X for Y in that \
                meal), not generic advice.
                Targets: ‹calorie target› cal, ‹protein target› g protein.
                Eaten (total ‹totals for the day›):
                ‹each food you logged today, one per line›
                Respond with only JSON:
                {"headline": "<one sentence verdict on the day>", \
                "wins": ["<1-3 short things that went well>"], \
                "suggestions": [{"issue": "<what to improve, tied to a specific food eaten>", \
                "swap": "<the concrete substitution and roughly what it saves or adds>"}]}
                Give 2-4 suggestions.
                """),
            PromptInfo(
                id: "plan",
                title: "Plan Meals",
                whenUsed: "When you tap Plan with AI, or ask for a Cook or Buy idea for one meal.",
                sends: "Each picked meal's date, label and calorie/macro target; how often you cook; work-lunch setup; your stores, exclusions, allergies and diet; dishes you rated; and recipe titles from the bundled catalog. Never your weight, logs, health data or location.",
                grounded: false,
                template: """
                You plan meal prep for someone using a fitness app.
                THE MEALS TO FILL — each has its own target; size one portion to it:
                ‹each meal: date, label, calories, protein, carbs, fat›
                COOKING — ‹how many recipes per meal, and which meals each batch feeds›
                FOOD — ‹diet, allergies, exclusions, stores›
                ‹dishes you loved or don't want again›
                Reply with recipes (ingredients as bought, steps, nutrition per portion)                 and a schedule. The app checks every reply against your restrictions,                 portions, and storage before you review it.
                """),
            PromptInfo(
                id: "restaurants",
                title: "Eat Out",
                whenUsed: "When you search for a meal at restaurants in an area.",
                sends: "The area you typed (or a neighbourhood name worked out once from your location), the meal's target, and your exclusions. Not your grocery stores.",
                grounded: true,
                template: """
                Find ‹n› good ‹meal› options on the menus of real restaurants in or                 near ‹area›… say how to order each so the numbers hold, whether the                 numbers are the restaurant's published ones or an estimate, and the                 menu page you found it on.
                """),
            PromptInfo(
                id: "restaurant-menu",
                title: "What Fits at One Restaurant",
                whenUsed: "When you tap Look up what fits for one of your restaurants.",
                sends: "The restaurant's name and town, the meal's target, and your diet, allergies and exclusions. Never blood results, its street address or your location.",
                grounded: true,
                template: RestaurantMenus.menuPrompt(place: Restaurant(name: "‹restaurant›", area: "‹town›"), brief: exampleLunch,
                                                     restrictions: .init(avoid: ["‹foods you avoid›"], allergies: ["‹your allergies›"], diets: ["‹your diet›"]))),
            PromptInfo(
                id: "restaurant-item",
                title: "New Menu Item",
                whenUsed: "When you tap Look up nutrition and a lighter order on something new at a chain.",
                sends: "The headline and the chain's name, the meal's target, and your diet, allergies and exclusions. Never blood results.",
                grounded: true,
                template: RestaurantMenus.orderPrompt(title: "‹headline›", chain: "‹chain›", brief: exampleLunch,
                                                      restrictions: .init(avoid: ["‹foods you avoid›"], allergies: ["‹your allergies›"], diets: ["‹your diet›"]))),
            PromptInfo(
                id: "recipe-import",
                title: "Import recipe",
                whenUsed: "When you import a recipe from a link or pasted text, or share one to Steady.",
                sends: "The recipe's text: what you pasted, the page's recipe, or the post's caption. If the answer has gaps it may be sent once more to fix them.",
                grounded: false,
                template: RecipeImporter.prompt(.init(text: "‹recipe text›"), mode: .keep, restrictions: .init(avoid: [], allergies: [], diets: []), system: SharedSettings.units)),
            PromptInfo(
                id: "recipe-create",
                title: "Create with AI",
                whenUsed: "When you describe a dish under Create with AI.",
                sends: "What you typed, and your allergies, diet and foods you avoid.",
                grounded: false,
                template: RecipeImporter.prompt(.init(text: "‹your description›"), mode: .create,
                                                restrictions: .init(avoid: ["‹foods you avoid›"], allergies: ["‹your allergies›"], diets: ["‹your diet›"]), system: SharedSettings.units)),
            PromptInfo(
                id: "prices",
                title: "Estimate Grocery Prices",
                whenUsed: "Only when you tap Estimate prices on the grocery list.",
                sends: "Your store names and the items still to buy with amounts.",
                grounded: true,
                template: """
                Estimate typical current grocery prices at these stores… for enough                 whole packages to cover each amount. These are estimates; don't claim stock.
                """),
        ]
    }
}

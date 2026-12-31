import PhotosUI
import SwiftUI
import SwiftData

/// Add food to a specific meal of the day. Gemini ("Describe Your Meal") is
/// the headline path; database search, barcode, food photos, and manual
/// entry back it up. Offline? Custom Food still works — just type the numbers.
struct FoodSearchView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    /// The day being logged to. Nil when picking foods for a recipe.
    private var day: DayLog?
    /// Picking for a recipe: foods go here, and nothing is written to a day,
    /// Health or the widgets.
    private var onPick: (([FoodLog]) -> Void)?
    /// What picked foods go into.
    private var place = "recipe"

    @State private var meal: Meal
    @State private var quickFoods: [FoodLog] = []
    /// Every custom food you've made, newest first — saved automatically by
    /// having been logged, and kept here long after it leaves Recent.
    @State private var myFoods: [FoodLog] = []
    @State private var showAllMyFoods = false
    /// Distinct foods from your whole log, for matching while you search.
    @State private var historyFoods: [FoodLog] = []
    /// The ones matching what's typed. Worked out once per keystroke, not
    /// three times per redraw over the whole log.
    @State private var localMatches: [FoodLog] = []
    /// A food from your log being logged again at a different amount.
    @State private var relogRequest: RelogRequest?
    /// A saved meal being renamed.
    @State private var renaming: SavedMeal?
    @State private var renameText = ""
    @Query(sort: \SavedMeal.createdAt, order: .reverse) private var allSavedMeals: [SavedMeal]
    /// Recipes a meal plan generated stay out of Saved Meals until kept.
    private var savedMeals: [SavedMeal] { allSavedMeals.filter { $0.inLibrary && !$0.isReference } }
    @Query(sort: \PreparedBatch.preparedAt, order: .reverse) private var batches: [PreparedBatch]
    @Query(sort: \Plan.createdAt) private var plans: [Plan]
    @Query private var assignments: [MealAssignment]
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @State private var query = ""
    @State private var results: [FoodItem] = []
    @State private var searching = false
    @State private var searchFailed = false
    @State private var searchErrorText = ""
    @State private var searchTask: Task<Void, Never>?
    /// Online results paging: the last page fetched, and whether another
    /// is worth asking for.
    @State private var resultsPage = 1
    @State private var canLoadMore = false
    @State private var loadingMore = false
    @State private var showKeySetup = false
    @State private var portionItem: FoodItem?
    @State private var showScanner = false
    @State private var showDescribe = false
    @State private var searchActive = false
    /// Foods added this visit. Single foods keep the screen open so a meal
    /// can be built one search at a time; Done closes it.
    @State private var addedThisVisit: [String] = []
    @State private var addedBanner: String?
    @State private var bannerTask: Task<Void, Never>?
    @State private var customRequest: CustomFoodRequest?
    @State private var scanned: FoodItem?
    @State private var scanError: String?
    @State private var missedCode: String?
    /// Entering a barcode's food again, once the portion sheet has gone.
    @State private var redo: CustomFoodRequest?
    @State private var problem: String?
    @State private var looking = false
    @State private var loggingPlanned: MealAssignment?

    // Photo-of-food (Gemini vision)
    @State private var showFoodCamera = false
    @State private var capturedPlate: CapturedPlate?
    /// Held until the camera sheet has finished closing — presenting the
    /// review sheet while the camera is still on its way out is a race.
    @State private var pendingPlate: CapturedPlate?

    // Recipe-from-a-link (Gemini URL/video reading)
    @State private var showRecipeLink = false

    // A saved meal being logged — how many servings is a question, not an
    // assumption, once meals can be whole recipes.
    @State private var savedMealToLog: SavedMeal?
    /// Just imported, and logged once its sheet has closed.
    @State private var savedForLog: SavedMeal?

    // When the food was eaten. Logging is always behind eating, and the plan
    // reads the log's clock time, so this is asked here once and stamped on
    // everything this screen adds — rather than being corrected food by food
    // afterwards.
    /// nil = the selected meal's usual time (from your meal schedule), so
    /// switching meals moves it along. Set by "Just now" or the wheel.
    @State private var pickedTime: Date?
    /// The override came from the "Just now" button, not the wheel.
    @State private var pickedIsNow = false
    @State private var showTimePicker = false
    /// Where this day's plan has each meal, worked out once on opening.
    @State private var plannedMinutes: [Meal: Int] = [:]

    init(day: DayLog, meal: Meal = .suggested()) {
        self.day = day
        _meal = State(initialValue: meal)
    }

    /// The same menu, for building a recipe.
    init(searchingFor name: String = "", addingTo place: String = "recipe", onPick: @escaping ([FoodLog]) -> Void) {
        self.onPick = onPick
        self.place = place
        _meal = State(initialValue: .suggested())
        _query = State(initialValue: name)
    }

    private var isPicking: Bool { onPick != nil }
    private var date: Date { day?.date ?? Date() }
    /// Finishes "Add to …".
    private var destination: String { isPicking ? place : meal.label }

    private var eatenAt: Date { pickedTime ?? usualTime(for: meal) }

    private func usualMinutes(for meal: Meal) -> Int {
        plans.first?.mealSlot(for: meal)?.minutesOfDay ?? meal.typicalMinutesOfDay
    }

    /// The day's plan has this meal somewhere other than its usual time.
    private var planMovedMeal: Bool { plannedMinutes[meal].map { $0 != usualMinutes(for: meal) } ?? false }

    /// Where the Day Plan has this meal, then its slot in your own schedule
    /// ("my usual meal times"), then the built-in hour, on this log's day.
    private func usualTime(for meal: Meal) -> Date {
        let cal = Calendar.current
        let minutes = plannedMinutes[meal] ?? usualMinutes(for: meal)
        return cal.date(bySettingHour: minutes / 60, minute: minutes % 60,
                        second: 0, of: cal.startOfDay(for: date)) ?? date
    }

    private var isToday: Bool { Calendar.current.isDateInToday(date) }

    private var plannedDish: MealAssignment? {
        guard !isPicking else { return nil }
        return assignments.first {
            $0.status == .planned && $0.meal == meal && Calendar.current.isDate($0.date, inSameDayAs: date)
                && !$0.occurrenceKey.hasPrefix("now-")
        }
    }

    var body: some View {
        PanelList {
            // ===== Running total while building a meal one food at a time
            if isPicking, !addedThisVisit.isEmpty {
                Section {
                    Label("Added to the recipe: \(addedThisVisit.joined(separator: ", "))", systemImage: "checkmark.circle.fill")
                        .font(.subheadline).foregroundStyle(Theme.foodTint)
                }
            } else if let day, !addedThisVisit.isEmpty {
                let soFar = day.foods(for: meal)
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(Theme.foodTint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(meal.label) so far")
                                .font(.subheadline.bold())
                            Text("\(soFar.count) item\(soFar.count == 1 ? "" : "s") · \(soFar.reduce(0) { $0 + $1.calories }) cal · \(soFar.reduce(0) { $0 + $1.proteinGrams }) g protein")
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                        }
                    }
                }
            }

            // ===== Fastest paths, one compact row right under the search bar
            if query.isEmpty {
                Section {
                    HStack(spacing: 8) {
                        Button { showDescribe = true } label: {
                            quickTile(icon: "sparkles", title: "Describe", tint: Theme.accent)
                        }
                        Button { showFoodCamera = true } label: {
                            quickTile(icon: "camera.viewfinder", title: "Photo", tint: Theme.photoTint)
                        }
                        Button { showScanner = true } label: {
                            quickTile(icon: "barcode.viewfinder", title: "Barcode", tint: Theme.foodTint)
                        }
                    }
                    .buttonStyle(.pressable)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }

            // ===== What the day plan says this meal is
            if query.isEmpty, let planned = plannedDish {
                Section {
                    Button { loggingPlanned = planned } label: {
                        HStack(spacing: 10) {
                            FoodImage(url: planned.imageURL, cornerRadius: 8, tint: Theme.foodTint)
                                .frame(width: 38, height: 38)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(planned.title).foregroundStyle(Color.primary).lineLimit(2)
                                Text(planned.portionLine).font(.caption).foregroundStyle(Color.secondary)
                            }
                            Spacer()
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("food.planned")
                } header: {
                    SectionHeader(icon: "list.bullet.clipboard.fill", title: "Planned", tint: Theme.accent)
                }
            }

            // ===== Which meal, and when. Once a search is under way the
            // results get the room.
            if query.isEmpty, !isPicking { loggingToSection }

            if query.isEmpty {
                // ===== Recent first: the fastest log is the one you've done before
                if !quickFoods.isEmpty {
                    Section {
                        ForEach(quickFoods, id: \.persistentModelID) { f in
                            foodRow(f, showStar: true)
                        }
                    } header: {
                        SectionHeader(icon: "clock.arrow.circlepath", title: "Recent", tint: Theme.warn)
                    } footer: {
                        Text("Tap ⊕ to \(isPicking ? "add" : "log") the same amount again, or tap the food to change how much. Star one to keep it at the top.")
                    }
                }

                // ===== Leftovers: food already made, not promised elsewhere
                if !isPicking, let plan = plans.first {
                    let store = FoodPlanningStore(context: context, plan: plan)
                    let ready = batches.filter { $0.finishedAt == nil && !$0.isEmpty }
                        .map { ($0, store.freePortions(in: $0)) }
                        .filter { $0.1 >= 0.25 }
                    if !ready.isEmpty {
                        Section {
                            ForEach(ready, id: \.0.uid) { batch, free in
                                Button {
                                    logLeftover(batch, store: store)
                                } label: {
                                    HStack(spacing: 8) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(batch.title).lineLimit(1).foregroundStyle(Color.primary)
                                            Text("1 portion · \(batch.perServing.calories) cal · \(QuantityFormatter.servings(free)) left\(batch.fridgePortions < 1 ? " (frozen)" : "")")
                                                .font(.caption).foregroundStyle(Color.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "plus.circle.fill").foregroundStyle(Theme.accent)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.borderless)
                            }
                        } header: {
                            SectionHeader(icon: "refrigerator.fill", title: "Ready to Eat", tint: Theme.supplementTint)
                        } footer: {
                            Text("Leftovers you made. Logging one takes a portion out of the batch.")
                        }
                    }
                }

                // ===== Saved meals: whole combos, one tap
                if !savedMeals.isEmpty {
                    Section {
                        ForEach(savedMeals) { saved in
                            savedRow(saved)
                            .contextMenu {
                                if !isPicking {
                                    Button {
                                        savedMealToLog = saved
                                    } label: {
                                        Label("Portion or batch size…", systemImage: "slider.horizontal.3")
                                    }
                                }
                                Button {
                                    renameText = saved.name
                                    renaming = saved
                                } label: {
                                    Label("Rename…", systemImage: "pencil")
                                }
                            }
                            .swipeActions(edge: .leading) {
                                Button {
                                    renameText = saved.name
                                    renaming = saved
                                } label: {
                                    Label("Rename", systemImage: "pencil")
                                }
                                .tint(Theme.foodTint)
                            }
                        }
                        .onDelete(perform: isPicking ? nil : { idx in
                            idx.map { savedMeals[$0] }.forEach { context.delete($0) }
                            try? context.save()
                        })
                        if !isPicking, let plan = plans.first, let profile = profiles.first {
                            NavigationLink {
                                RecipeLibraryView(plan: plan, profile: profile)
                            } label: {
                                Label("All saved meals & recipes", icon: "book.closed")
                                    .font(.subheadline)
                            }
                        }
                    } header: {
                        SectionHeader(icon: "bookmark.fill", title: "Saved Meals", tint: Theme.accent)
                    } footer: {
                        Text(isPicking ? "Tap a meal to add one serving of each food in it. You can change the amounts in the \(place)." : "Tap a meal to say how much you're having — all of it, half, a percentage — or ⊕ to log one serving straight away. Swipe right to rename, left to remove.")
                    }
                }

                // ===== My Foods: custom foods, auto-saved
                if !myFoods.isEmpty {
                    Section {
                        ForEach(showAllMyFoods ? myFoods : Array(myFoods.prefix(5)), id: \.persistentModelID) { f in
                            foodRow(f, showStar: false)
                        }
                        if myFoods.count > 5 {
                            Button(showAllMyFoods ? "Show fewer" : "Show all \(myFoods.count)") {
                                withAnimation { showAllMyFoods.toggle() }
                            }
                            .font(.subheadline)
                        }
                    } header: {
                        SectionHeader(icon: "square.and.pencil", title: "My Foods", tint: Theme.foodTint)
                    } footer: {
                        Text("Custom foods you've made. They show up in search too.")
                    }
                }

                // ===== Smaller fallbacks
                Section {
                    if !isPicking {
                        Button { showRecipeLink = true } label: {
                            Label("Recipe from a Link", icon: "link")
                        }
                    }
                    Button { searchActive = true } label: {
                        Label("Search the Database", systemImage: "magnifyingglass")
                    }
                    Button {
                        customRequest = CustomFoodRequest(name: "", autoEstimate: false)
                    } label: {
                        Label("Custom Food", systemImage: "square.and.pencil")
                    }
                } header: {
                    SectionHeader(icon: "tray.full.fill", title: isPicking ? "Other ways to add" : "Other ways to log")
                } footer: {
                    Text("""
                    Search covers ~3M crowd-sourced products (Open Food Facts) plus USDA FoodData Central — generic foods with household servings, US brands and classic fast food. No internet? Custom Food takes manual numbers.

                    Food colors are calorie density, Noom-style: 🟢 green = under 1 cal per gram (eat freely) · 🟠 orange = 1–2.4 (moderate) · 🔴 red = over 2.4 (calorie-dense — small portions add up fast).
                    """)
                }
            } else {
                let keepers = query.count >= 2 ? Array(savedMeals.filter { $0.matches(search: query) }.prefix(6)) : []
                if !keepers.isEmpty {
                    Section {
                        ForEach(keepers) { savedRow($0) }
                    } header: {
                        SectionHeader(icon: "bookmark.fill", title: "Saved Meals", tint: Theme.accent)
                    }
                }
                let mine = localMatches
                if !mine.isEmpty {
                    Section {
                        ForEach(mine, id: \.persistentModelID) { f in
                            foodRow(f, showStar: false)
                        }
                    } header: {
                        SectionHeader(icon: "person.crop.circle", title: "Your Foods", tint: Theme.foodTint)
                    }
                }
                Section {
                    if lookupOnlineFirst {
                        lookupOnlineRow
                    }
                    if searching && results.isEmpty {
                        HStack {
                            Text("Searching…").foregroundStyle(Color.secondary)
                            Spacer()
                            ProgressView()
                        }
                    } else if searchFailed {
                        Text(searchErrorText)
                            .foregroundStyle(Color.secondary)
                        Button {
                            runSearch(immediately: true)
                        } label: {
                            Label("Try Again", systemImage: "arrow.clockwise")
                        }
                    } else if results.isEmpty && !searching && query.count >= 3 {
                        Text("No matches.").foregroundStyle(Color.secondary)
                    }
                    ForEach(results) { item in
                        Button { portionItem = item } label: {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(item.densityBucket?.color ?? Color.secondary)
                                    .frame(width: 9, height: 9)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name).lineLimit(2).foregroundStyle(Color.primary)
                                    Text(subtitle(for: item))
                                        .font(.caption)
                                        .foregroundStyle(Color.secondary)
                                }
                            }
                        }
                    }
                    if canLoadMore && !results.isEmpty {
                        Button {
                            loadMore()
                        } label: {
                            HStack {
                                Label("Load more results", systemImage: "arrow.down.circle")
                                if loadingMore {
                                    Spacer()
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(loadingMore)
                    }
                    if query.count >= 3 && !lookupOnlineFirst {
                        lookupOnlineRow
                    }
                } footer: {
                    Text("Crowd-sourced data, so check anything that looks off. Missing protein is filled in automatically on the portion screen.")
                }
            }
        }
        .themedForm()
        .navigationTitle(isPicking ? "Food search" : isToday
                         ? "Add Food"
                         : "Add Food · \(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))")
        .searchable(text: $query, isPresented: $searchActive,
                    placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Search foods (e.g. chicken breast)")
        .onChange(of: query) { _, _ in matchHistory(); runSearch() }
        .toolbar {
            if isPicking {
                ToolbarItem(placement: .confirmationAction) {
                    Button(addedThisVisit.isEmpty ? "Close" : "Done (\(addedThisVisit.count))") { dismiss() }
                        .bold()
                        .accessibilityIdentifier("food.search.done")
                }
            } else if !addedThisVisit.isEmpty {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done (\(addedThisVisit.count))") { dismiss() }
                        .bold()
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let addedBanner {
                Label(addedBanner, systemImage: "checkmark.circle.fill")
                    .font(.subheadline.bold())
                    .lineLimit(1)
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(Theme.foodTint))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onAppear {
            if let day, plannedMinutes.isEmpty, let plan = plans.first, let profile = profiles.first {
                plannedMinutes = plan.plannedMealMinutes(on: day, profile: profile)
            }
            loadQuickFoods()
            // Opened with a name to look for.
            if !query.isEmpty, results.isEmpty, !searching { matchHistory(); runSearch(immediately: true) }
        }
        .sheet(item: $loggingPlanned) { planned in
            if let plan = plans.first { LogPlannedMealSheet(assignment: planned, plan: plan).themedRoot() }
        }
        .sheet(isPresented: $showKeySetup) {
            NavigationStack {
                AISettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showKeySetup = false }
                        }
                    }
            }
        }
        .sheet(item: $portionItem) { item in
            PortionSheet(item: item, source: item.src ?? "off", mealLabel: destination) { log in
                addAndStay(log)
            }
        }
        .sheet(item: $relogRequest) { req in
            PortionSheet(item: req.item, source: req.source, mealLabel: destination) { log in
                addAndStay(log)
            }
        }
        .alert("Rename Meal", isPresented: Binding(get: { renaming != nil },
                                                   set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Save") {
                let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                if let saved = renaming, !trimmed.isEmpty {
                    saved.name = trimmed
                    try? context.save()
                }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .sheet(item: $savedMealToLog) { saved in
            SavedMealServingsSheet(saved: saved, mealLabel: destination) { servings in
                logSavedMeal(saved, servings: servings)
            }
            .themedRoot()
        }
        .sheet(isPresented: $showScanner) {
            NavigationStack {
                ZStack {
                    BarcodeScannerView { code in
                        showScanner = false
                        Task { await lookup(code) }
                    }
                    .ignoresSafeArea()
                    if looking { ProgressView().controlSize(.large) }
                }
                .navigationTitle("Scan Barcode")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showScanner = false }
                    }
                }
            }
            .themedRoot()
        }
        .sheet(item: $scanned, onDismiss: {
            customRequest = redo ?? customRequest
            redo = nil
        }) { item in
            PortionSheet(item: item, source: "barcode", mealLabel: destination, onWrong: {
                redo = CustomFoodRequest(barcode: missedCode, scanLabel: false, name: item.name)
                scanned = nil
            }) { log in
                scanned = nil
                addAndStay(log)
            }
        }
        .sheet(isPresented: $showDescribe) {
            DescribeMealView(mealLabel: destination) { logs in
                addAndStay(logs)
            }
            .themedRoot()
        }
        .sheet(item: $customRequest) { req in
            CustomFoodSheet(request: req, mealLabel: destination) { log in
                addAndStay(log)
            }
        }
        .sheet(isPresented: $showFoodCamera, onDismiss: {
            if let plate = pendingPlate {
                pendingPlate = nil
                capturedPlate = plate
            }
        }) {
            CameraCaptureView { image in
                pendingPlate = CapturedPlate(image: image)
                showFoodCamera = false
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showRecipeLink, onDismiss: {
            // Saved: now, how much of it?
            savedMealToLog = savedForLog
            savedForLog = nil
        }) {
            if let plan = plans.first {
                RecipeSheet(start: .paste, plan: plan, saveTitle: "Save & Log") { savedForLog = $0 }.themedRoot()
            }
        }
        .sheet(item: $capturedPlate) { plate in
            // Photo goes through the same itemized review as Describe —
            // per-component items, portion steppers, editable numbers.
            DescribeMealView(mealLabel: destination, photo: plate.image) { logs in
                addAndStay(logs)
            }
            .themedRoot()
        }
        // A miss offers the ways on, rather than an OK that leads nowhere.
        .confirmationDialog("No nutrition for that barcode", isPresented: Binding(
            get: { scanError != nil }, set: { if !$0 { scanError = nil } }), titleVisibility: .visible) {
            Button("Photograph the label") { customRequest = CustomFoodRequest(barcode: missedCode, scanLabel: true) }
            Button("Type it in") { customRequest = CustomFoodRequest(barcode: missedCode, scanLabel: false) }
            Button("Search by name") { searchActive = true }
            Button("Scan again") { showScanner = true }
        } message: {
            Text(scanError ?? "")
        }
        .alert("That didn't work", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(problem ?? "")
        }
    }

    /// Meal chips on one scrolling line, and the time on one row beneath.
    @ViewBuilder
    private var loggingToSection: some View {
        Section {
            ScrollViewReader { scroll in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Meal.allCases) { m in
                            Button {
                                withAnimation(.snappy(duration: 0.2)) { meal = m }
                                Haptics.selection()
                            } label: {
                                Label(m.label, icon: m.icon)
                                    .font(.subheadline.weight(meal == m ? .semibold : .regular))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .foregroundStyle(meal == m ? Color.black.opacity(0.85) : .primary)
                                    .background(Capsule().fill(meal == m ? m.color : Theme.surface))
                                    .overlay(Capsule().strokeBorder(meal == m ? .clear : Theme.hairline))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(meal == m ? .isSelected : [])
                            .id(m)
                        }
                    }
                }
                .onAppear { scroll.scrollTo(meal, anchor: .center) }
                .onChange(of: meal) { _, m in withAnimation { scroll.scrollTo(m, anchor: .center) } }
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
        .listSectionSpacing(8)

        Section {
            HStack(spacing: 10) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showTimePicker.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "clock").foregroundStyle(Theme.foodTint)
                        Text(timeLabel).foregroundStyle(Color.primary)
                        Image(icon: showTimePicker ? "chevron.up" : "chevron.down")
                            .font(.caption2)
                            .foregroundStyle(Theme.textDim)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Eaten at \(timeLabel)")
                .accessibilityIdentifier("food.time.toggle")

                // Usual time is the default; eating it right now is one tap.
                if isToday && !pickedIsNow {
                    Button("Just now") {
                        withAnimation(.easeInOut(duration: 0.2)) { pickedTime = Date(); pickedIsNow = true }
                        Haptics.selection()
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("food.time.now")
                }
                if pickedTime != nil {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { pickedTime = nil; pickedIsNow = false }
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Back to the usual \(meal.label.lowercased()) time")
                }
            }

            if showTimePicker {
                DatePicker("Eaten at",
                           selection: Binding(get: { eatenAt },
                                              set: { pickedTime = $0; pickedIsNow = false }),
                           displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                Text(timeFooter).font(.caption).foregroundStyle(Color.secondary)
            }
        }
    }

    private func add(_ log: FoodLog) {
        day?.addFood(log, meal: meal, at: eatenAt)
        log.timeIsDefault = pickedTime == nil
    }

    /// Logs one food and stays put, cleared for the next search.
    private func addAndStay(_ log: FoodLog) { addAndStay([log]) }

    /// However it got here, logging leaves you on the same screen: the total
    /// at the top moves, and Done is there when the meal is.
    private func addAndStay(_ logs: [FoodLog], as title: String? = nil) {
        guard let first = logs.first else { return }
        if let onPick {
            onPick(logs)
            didAdd(title ?? (logs.count == 1 ? first.name : "\(logs.count) items"), names: logs.map(\.name))
            return
        }
        logs.forEach { add($0) }
        didAdd(title ?? (logs.count == 1 ? first.name : "\(logs.count) items"), names: logs.map(\.name))
    }

    private func didAdd(_ title: String, names: [String]) {
        if let day {
            try? context.save()
            WidgetSnapshot.refreshTotals(from: day)
        }
        Keyboard.dismiss()
        addedThisVisit += names
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        query = ""
        results = []
        loadQuickFoods()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
            addedBanner = "Added \(title)"
        }
        bannerTask?.cancel()
        bannerTask = Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation { addedBanner = nil }
        }
    }

    private var timeLabel: String {
        let clock = eatenAt.formatted(date: .omitted, time: .shortened)
        if pickedIsNow { return "Just now · \(clock)" }
        if pickedTime == nil { return "\(planMovedMeal ? "From your Day Plan" : "Usual") · \(clock)" }
        return clock
    }

    private var timeFooter: String {
        if pickedTime == nil, planMovedMeal {
            return "Your Day Plan moved \(meal.label.lowercased()) on this day, so it's logged there. Eating it now? Tap Just now, or set the time you actually ate."
        }
        if pickedTime == nil {
            return "Logged at your usual \(meal.label.lowercased()) time. Eating it now? Tap Just now — or set the time you actually ate."
        }
        return "Everything you add here is logged at \(eatenAt.formatted(date: .omitted, time: .shortened))."
    }

    /// Shared look for the three headline buttons.
    private func quickTile(icon: String, title: String, tint: Color) -> some View {
        VStack(spacing: 4) {
            Image(icon: icon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(tint)
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .panel(radius: 14)
        .contentShape(Rectangle())
    }

    // MARK: Quick log (favorites + recents)

    /// Starred foods first, then the most recent distinct foods, 10 total.
    /// Also builds My Foods (every custom food) and the search history.
    private func loadQuickFoods() {
        var descriptor = FetchDescriptor<FoodLog>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        descriptor.fetchLimit = 1500
        let all = (try? context.fetch(descriptor)) ?? []

        var seen = Set<String>()
        var distinct: [FoodLog] = []
        var favorites: [FoodLog] = []
        var recents: [FoodLog] = []
        var mine: [FoodLog] = []
        let favoriteNames = Set(all.filter(\.favorite).map { $0.name.lowercased() })
        for f in all {
            let key = f.name.lowercased().trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, f.calories > 0, !seen.contains(key) else { continue }
            seen.insert(key)
            distinct.append(f)
            if f.source == "custom" { mine.append(f) }
            if favoriteNames.contains(key) {
                f.favorite = true    // surface the star on the newest instance
                favorites.append(f)
            } else {
                recents.append(f)
            }
        }
        quickFoods = favorites + recents.prefix(max(0, 10 - favorites.count))
        myFoods = mine
        historyFoods = distinct
    }

    /// Foods from your own log (favorites, recents, custom foods) matching
    /// every word of what's typed, best first — same matching as search.
    private func matchHistory() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { localMatches = []; return }
        localMatches = Array(FoodSearch.rank(historyFoods, query: q, requireAll: true, name: \.name).prefix(6))
    }

    /// A saved meal: tap the name to say how much, ⊕ to log one serving.
    private func savedRow(_ saved: SavedMeal) -> some View {
        HStack(spacing: 8) {
            // Tapping the meal asks how much: half the meal is as common as
            // all of it.
            Button {
                // In a recipe the amount is changed there.
                if isPicking { logSavedMeal(saved) } else { savedMealToLog = saved }
            } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(saved.name).lineLimit(1).foregroundStyle(Color.primary)
                            if saved.isRecipe {
                                Image(icon: "book.closed.fill")
                                    .font(.caption2)
                                    .foregroundStyle(Theme.foodTint)
                            }
                        }
                        Text(([saved.books.joined(separator: ", ")].filter { !$0.isEmpty } + [saved.servingSummary]).joined(separator: " · "))
                            .lineLimit(1)
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            // ⊕ is the one-tap path: one serving, logged.
            Button {
                logSavedMeal(saved)
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Theme.accent)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("\(isPicking ? "Add" : "Log") one serving of \(saved.name)")
        }
    }

    /// One food from your log: tap the name to pick an amount, ⊕ to log the
    /// same amount again.
    @ViewBuilder
    private func foodRow(_ f: FoodLog, showStar: Bool) -> some View {
        HStack(spacing: 10) {
            if showStar {
                Button {
                    toggleFavorite(f)
                } label: {
                    Image(icon: f.favorite ? "star.fill" : "star")
                        .foregroundStyle(f.favorite ? Theme.warn : Color.secondary)
                }
                .buttonStyle(.borderless)
            }
            Button {
                relogRequest = RelogRequest(item: FoodItem(log: f), source: f.source)
            } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.name).lineLimit(1).foregroundStyle(Color.primary)
                        Text(recentSubtitle(f))
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            Button {
                relog(f)
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Theme.accent)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(isPicking ? "Add \(f.name)" : "Log \(f.name) again")
        }
    }

    private func recentSubtitle(_ f: FoodLog) -> String {
        var parts = ["\(f.calories) cal", "\(f.proteinGrams) g protein"]
        if let g = f.grams, g > 0 {
            parts.append(FoodMeasure.kind(of: f.name) == .meat
                         ? "\(FoodMeasure.format((g / FoodMeasure.gramsPerOunce * 2).rounded() / 2)) oz"
                         : "\(Int(g.rounded())) g")
        }
        return parts.joined(separator: " · ")
    }

    /// Stars/unstars every logged instance of this food by name, so the
    /// pin survives whichever copy gets fetched next time.
    private func toggleFavorite(_ food: FoodLog) {
        let key = food.name.lowercased()
        let newValue = !food.favorite
        // Every copy, not whichever thousand the store returned first.
        let name = food.name
        let descriptor = FetchDescriptor<FoodLog>(predicate: #Predicate { $0.name.localizedStandardContains(name) })
        for f in (try? context.fetch(descriptor)) ?? [] where f.name.lowercased() == key {
            f.favorite = newValue
        }
        try? context.save()
        loadQuickFoods()
    }

    /// Logs a saved meal into the selected meal. `servings` is the number of
    /// servings being eaten, which for a recipe is usually not the batch.
    private func logSavedMeal(_ saved: SavedMeal, servings: Double = 1) {
        addAndStay(saved.makeLogs(servings: servings, meal: nil), as: saved.name)
    }

    /// One portion of leftovers, through the planning bridge so the batch
    /// goes down with it and Undo (from the meal) can put it back.
    private func logLeftover(_ batch: PreparedBatch, store: FoodPlanningStore) {
        do {
            let a = try store.assign(store.choice(for: batch), date: date, meal: meal,
                                     occurrenceKey: "now-\(UUID().uuidString.prefix(8))", label: meal.label, resync: false)
            let op = try store.log(a, meal: meal, at: eatenAt)
            day?.foods.filter { $0.planningOpID == op }.forEach { $0.timeIsDefault = pickedTime == nil }
            didAdd(batch.title, names: [batch.title])
        } catch {
            // The search error line isn't on screen here, so this went unseen.
            problem = error.localizedDescription
        }
    }

    /// Logs a fresh copy of a previous food into the selected meal.
    private func relog(_ f: FoodLog) {
        addAndStay(FoodLog(name: f.name,
                           calories: f.calories,
                           proteinGrams: f.proteinGrams,
                           grams: f.grams,
                           source: f.source,
                           density: f.density,
                           facts: f.facts))
    }

    private func subtitle(for item: FoodItem) -> String {
        var text = "\(Int(item.c)) cal · "
        text += item.proteinKnown ? "\(item.p.formatted()) g protein" : "protein: auto-estimated"
        text += " per 100 g"
        if let pd = item.pd, let pg = item.pg {
            text += "  ·  \(pd) = \(Int(pg)) g"
        }
        return text
    }

    /// Debounced live search — waits for a typing pause, then queries OFF.
    private func runSearch(immediately: Bool = false) {
        searchTask?.cancel()
        searchFailed = false
        resultsPage = 1
        canLoadMore = false
        loadingMore = false
        guard query.count >= 3 else {
            results = []
            searching = false
            return
        }
        searching = true
        let q = query
        searchTask = Task {
            if !immediately {
                try? await Task.sleep(nanoseconds: 550_000_000)
                guard !Task.isCancelled else { return }
            }
            do {
                let items = try await FoodSearchService.search(q)
                guard !Task.isCancelled else { return }
                results = items
                canLoadMore = !items.isEmpty
            } catch {
                guard !Task.isCancelled else { return }
                results = []
                searchFailed = true
                searchErrorText = error.localizedDescription
            }
            searching = false
        }
    }

    /// Fewer than 3 foods match every word — likely a restaurant item
    /// (Dave's Hot Chicken slider) the databases don't carry, so the online
    /// lookup goes above the results instead of under them.
    private var lookupOnlineFirst: Bool {
        guard query.count >= 3, !searching else { return false }
        let names = results.map(\.n) + localMatches.map(\.name)
        return FoodSearch.fullMatchCount(names, query: query) { $0 } < 3
    }

    /// Sends only the search text to Gemini (search-grounded: it uses the
    /// restaurant's or brand's published nutrition), then opens the usual
    /// review screen. With no key, goes to key setup instead.
    private var lookupOnlineRow: some View {
        Button {
            if AIFoodEstimator.apiKey.isEmpty {
                showKeySetup = true
            } else {
                customRequest = CustomFoodRequest(name: query, autoEstimate: true)
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Label("Look up “\(query)” online", systemImage: "globe")
                    .lineLimit(1)
                Text(AIFoodEstimator.apiKey.isEmpty
                     ? "Add a Gemini key to look up restaurant and brand nutrition"
                     : "Uses the restaurant's or brand's published nutrition")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }
        }
    }

    /// The next page from both sources, added under what's showing — rows
    /// already on screen don't move.
    private func loadMore() {
        guard !loadingMore, canLoadMore else { return }
        loadingMore = true
        let q = query
        let next = resultsPage + 1
        searchTask = Task {
            let page = (try? await FoodSearchService.search(q, page: next)) ?? []
            guard !Task.isCancelled, q == query else { return }
            let combined = FoodSearchService.append(page, to: results)
            canLoadMore = combined.count > results.count
            results = combined
            resultsPage = next
            loadingMore = false
        }
    }

    private func lookup(_ code: String) async {
        missedCode = code
        looking = true
        defer { looking = false }
        do {
            if let item = try await BarcodeLookup.find(code) {
                scanned = item
            } else {
                scanError = "It isn't in Open Food Facts or USDA's list. Photograph the label once and Steady will know it next time."
            }
        } catch {
            scanError = "Couldn't reach the food databases. Photographing the label works without a connection."
        }
    }
}

/// Item-driven request for the custom-food sheet (item sheets always see
/// fresh values; isPresented sheets can capture stale state).
private struct CustomFoodRequest: Identifiable {
    let id = UUID()
    var name: String
    var calories = 0
    var protein = 0
    var grams: Double?
    var facts = NutritionFacts()
    var density: String?
    var assumed = ""
    var autoEstimate = false
    /// The scanned code to remember this food by.
    var barcode: String?
    var scanLabel = false

    init(barcode: String?, scanLabel: Bool, name: String = "") {
        self.name = name
        self.barcode = barcode
        self.scanLabel = scanLabel
    }

    init(name: String, autoEstimate: Bool) {
        self.name = name
        self.autoEstimate = autoEstimate
    }

}

/// A food from the log, headed back through the portion sheet.
private struct RelogRequest: Identifiable {
    let id = UUID()
    let item: FoodItem
    let source: String
}

/// Identifiable wrapper so the photo-review sheet always sees a fresh image.
private struct CapturedPlate: Identifiable {
    let id = UUID()
    let image: UIImage
}

// MARK: - Portion picker

/// How much of one food. Opens on a single serving whenever the food has one
/// ("1 tortilla", not 100 g), and measures in whatever you measure that food
/// in — grams, ounces, or cups — remembering the choice per food, and for
/// meat and grains across the kind.
struct PortionSheet: View {
    @Environment(\.dismiss) private var dismiss
    let item: FoodItem
    var source: String = "off"
    var mealLabel: String = "Today"
    /// Offered for a scanned product whose numbers don't match its label.
    var onWrong: (() -> Void)?
    let onAdd: (FoodLog) -> Void

    private let serving: FoodMeasure.Serving?
    private let cup: (grams: Double, guessed: Bool)?
    private let units: [FoodUnit]

    @State private var unit: FoodUnit
    @State private var amount: Double

    // When the source has no protein value, Gemini fills it in automatically.
    @State private var aiProteinPer100g: Double?
    @State private var aiAssumed = ""
    @State private var aiFetching = false

    init(item: FoodItem, source: String = "off", mealLabel: String = "Today",
         onWrong: (() -> Void)? = nil, onAdd: @escaping (FoodLog) -> Void) {
        self.onWrong = onWrong
        self.item = item
        self.source = source
        self.mealLabel = mealLabel
        self.onAdd = onAdd

        let serving: FoodMeasure.Serving?
        if item.servingOnly {
            serving = FoodMeasure.Serving(label: "1 serving", grams: item.pg ?? 100, guessed: false)
        } else if item.pd == "Your usual", let g = item.pg {
            serving = FoodMeasure.Serving(label: "Your usual (\(Int(g.rounded())) g)", grams: g, guessed: false)
        } else {
            serving = FoodMeasure.serving(name: item.name, description: item.pd, grams: item.pg)
        }
        self.serving = serving
        let cup = item.servingOnly ? nil
            : FoodMeasure.gramsPerCup(name: item.name, description: item.pd, servingGrams: serving?.grams)
        self.cup = cup

        var units: [FoodUnit] = []
        if serving != nil { units.append(.serving) }
        if !item.servingOnly { units += [.grams, .ounces] }
        if cup != nil { units.append(.cups) }
        self.units = units

        // Remembered unit if it still applies; else a serving; else grams.
        let start = FoodMeasure.rememberedUnit(for: item.name).flatMap { units.contains($0) ? $0 : nil }
            ?? (serving != nil ? .serving : .grams)
        _unit = State(initialValue: start)
        _amount = State(initialValue: Self.defaultAmount(start, serving: serving, item: item))
    }

    private static func defaultAmount(_ unit: FoodUnit, serving: FoodMeasure.Serving?, item: FoodItem) -> Double {
        switch unit {
        case .serving, .cups: return 1
        case .grams: return (serving?.grams ?? 100).rounded()
        case .ounces:
            // A serving in ounces when there is one; meat defaults to 4 oz.
            if let g = serving?.grams { return max(0.5, (g / FoodMeasure.gramsPerOunce * 2).rounded() / 2) }
            return FoodMeasure.kind(of: item.name) == .meat ? 4 : 3.5
        }
    }

    private func grams(of amount: Double, in unit: FoodUnit) -> Double {
        switch unit {
        case .serving: return amount * (serving?.grams ?? 100)
        case .grams: return amount
        case .ounces: return amount * FoodMeasure.gramsPerOunce
        case .cups: return amount * (cup?.grams ?? 240)
        }
    }

    private var effectiveGrams: Double { grams(of: amount, in: unit) }

    /// Switching units keeps the same amount of food, rounded to the new
    /// unit's step so the stepper still lands on sensible numbers.
    private func switchUnit(to new: FoodUnit) {
        let g = effectiveGrams
        let raw: Double
        switch new {
        case .serving: raw = g / (serving?.grams ?? 100)
        case .grams: raw = g
        case .ounces: raw = g / FoodMeasure.gramsPerOunce
        case .cups: raw = g / (cup?.grams ?? 240)
        }
        let snapped = (raw / new.step).rounded() * new.step
        amount = min(new.range.upperBound, max(new.range.lowerBound, snapped))
        unit = new
    }

    private var effectiveProtein: Int {
        if item.proteinKnown { return item.protein(grams: effectiveGrams) }
        if let per100 = aiProteinPer100g {
            return Int((per100 * effectiveGrams / 100).rounded())
        }
        return 0
    }

    private var unitName: String {
        switch unit {
        case .serving: return amount == 1 ? "serving" : "servings"
        case .grams: return "g"
        case .ounces: return "oz"
        case .cups: return amount == 1 ? "cup" : "cups"
        }
    }

    var body: some View {
        NavigationStack {
            PanelForm {
                Section {
                    Text(item.name).font(.headline)
                    if let d = item.densityBucket, !item.servingOnly {
                        HStack(spacing: 8) {
                            Circle().fill(d.color).frame(width: 10, height: 10)
                            Text(d.label)
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                        }
                    }
                }
                Section {
                    if units.count > 1 {
                        TextTabs("Measure in", selection: Binding(get: { unit }, set: { switchUnit(to: $0) }),
                                 options: units.map { ($0, $0.label) })
                        .accessibilityIdentifier("portion.unit")
                    }
                    HStack(spacing: 10) {
                        TextField("Amount", value: $amount,
                                  format: .number.precision(.fractionLength(0...2)))
                            .keyboardType(.decimalPad)
                            .font(.title3.monospacedDigit().weight(.semibold))
                            .frame(width: 80)
                            .accessibilityIdentifier("portion.amount")
                        Text(unitName).foregroundStyle(Color.secondary)
                        Spacer()
                        Stepper("Amount", value: $amount, in: unit.range, step: unit.step)
                            .labelsHidden()
                    }
                    if unit == .serving || unit == .cups {
                        HStack(spacing: 8) {
                            ForEach([0.5, 1, 1.5, 2], id: \.self) { v in
                                Button {
                                    amount = v
                                } label: {
                                    Text(v == 0.5 ? "½" : v == 1.5 ? "1½" : FoodMeasure.format(v))
                                        .font(.caption.bold())
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 30)
                                        .background(Capsule().fill(Theme.foodTint.opacity(amount == v ? 0.35 : 0.15)))
                                        .foregroundStyle(Theme.foodTint)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                } header: {
                    Text("Amount")
                } footer: {
                    Text(amountFooter)
                }
                Section {
                    HStack {
                        Text("Calories")
                        Spacer()
                        Text("\(item.calories(grams: effectiveGrams)) cal").bold()
                    }
                    HStack {
                        Text("Protein")
                        Spacer()
                        if aiFetching {
                            ProgressView()
                        } else {
                            if !item.proteinKnown && aiProteinPer100g != nil {
                                Text("est.")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(Capsule().fill(Theme.accent.opacity(0.2)))
                                    .foregroundStyle(Theme.accent)
                            }
                            Text("\(effectiveProtein) g").bold()
                        }
                    }
                    NutritionFactsRows(facts: item.facts(grams: effectiveGrams), compact: true)
                    if !aiAssumed.isEmpty {
                        Text("Assumed: \(aiAssumed)")
                            .font(.footnote)
                            .foregroundStyle(Color.secondary)
                    }
                }
                Button("Add to \(mealLabel)") {
                    FoodMeasure.remember(unit, for: item.name)
                    onAdd(FoodLog(name: item.name,
                                  calories: item.calories(grams: effectiveGrams),
                                  proteinGrams: effectiveProtein,
                                  // A serving-only food has no real weight.
                                  grams: item.servingOnly ? nil : effectiveGrams,
                                  source: source,
                                  density: item.densityBucket?.rawValue,
                                  facts: item.facts(grams: effectiveGrams)))
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(amount <= 0)
                if let onWrong {
                    Button("Doesn't match the label? Enter it yourself", action: onWrong)
                        .font(.footnote)
                }
            }
            .themedForm()
            .keyboardDoneButton()
            .navigationTitle("Portion")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                guard !item.proteinKnown, AIFoodEstimator.isOn, !AIFoodEstimator.apiKey.isEmpty else { return }
                aiFetching = true
                if let est = try? await AIFoodEstimator.proteinPer100g(food: item.name) {
                    aiProteinPer100g = est.gramsPer100g
                    aiAssumed = est.assumed
                }
                aiFetching = false
            }
        }
        .themedRoot()
        .presentationDetents([.medium, .large])
    }

    private var amountFooter: String {
        let g = Int(effectiveGrams.rounded())
        switch unit {
        case .serving:
            guard let serving else { return "" }
            if item.servingOnly { return "½ is half of what you logged." }
            return "1 serving = \(serving.label)\(serving.guessed ? " — a typical size; switch to g or oz to be exact." : ".") That's \(g) g."
        case .grams:
            return "\(FoodMeasure.format(effectiveGrams / FoodMeasure.gramsPerOunce)) oz."
        case .ounces:
            return "\(g) g."
        case .cups:
            guard let cup else { return "" }
            return "\(g) g\(cup.guessed ? " — 1 cup ≈ \(Int(cup.grams)) g for this kind of food; weigh it for an exact number." : ".")"
        }
    }
}

// MARK: - Custom food

private struct CustomFoodSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onAdd: (FoodLog) -> Void
    private let autoEstimate: Bool
    private let mealLabel: String
    private let barcode: String?
    private let scanLabel: Bool
    @State private var showCamera = false
    @State private var labelPhoto: PhotosPickerItem?
    @State private var readingLabel = false
    @State private var labelNote: String?

    @State private var name: String
    @State private var calories = 0
    @State private var protein = 0
    @State private var proteinUnknown = false

    // Carried along from AI estimates (manual entries leave these empty).
    @State private var grams: Double?
    @State private var facts = NutritionFacts()
    @State private var density: String?

    @State private var estimating = false
    @State private var estimateError: String?
    @State private var estimated = false
    @State private var assumedText = ""
    /// Where the numbers came from (nil until an estimate runs).
    @State private var origin: AIFoodEstimator.Origin?
    /// Portion multiplier vs the assumed serving — stepping it rescales
    /// calories, protein, grams, and the full panel in place (by ratio, so
    /// it composes with manual edits).
    @State private var servings = 1.0

    /// `autoEstimate` runs the AI fill immediately — used when a search had
    /// no Open Food Facts match and the user asked AI to take over. Photo
    /// recognition passes pre-computed values in instead.
    init(request: CustomFoodRequest, mealLabel: String = "Today",
         onAdd: @escaping (FoodLog) -> Void) {
        self.onAdd = onAdd
        self.mealLabel = mealLabel
        self.autoEstimate = request.autoEstimate && !request.name.isEmpty
        barcode = request.barcode
        scanLabel = request.scanLabel
        _name = State(initialValue: request.name)
        _calories = State(initialValue: request.calories)
        _protein = State(initialValue: request.protein)
        _grams = State(initialValue: request.grams)
        _facts = State(initialValue: request.facts)
        _density = State(initialValue: request.density)
        _assumedText = State(initialValue: request.assumed)
    }

    var body: some View {
        NavigationStack {
            PanelForm {
                TextField("Name", text: $name)
                    .accessibilityIdentifier("custom.name")
                Section {
                    if CameraCaptureView.cameraAvailable {
                        Button { showCamera = true } label: { Label("Photograph Nutrition Label", systemImage: "text.viewfinder") }
                    }
                    PhotosPicker(selection: $labelPhoto, matching: .images) {
                        Label("Label from Photos", systemImage: "photo")
                    }
                    if readingLabel { HStack { Text("Reading…").foregroundStyle(.secondary); Spacer(); ProgressView() } }
                    if let labelNote { Text(labelNote).font(.footnote).foregroundStyle(.secondary) }
                } footer: {
                    Text("Read on your phone. The photo isn't sent anywhere or kept.")
                }
                Section {
                    Button {
                        Task { await estimate() }
                    } label: {
                        HStack {
                            Label("Estimate Nutrition", systemImage: "sparkles")
                            if estimating { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || estimating)
                    if let err = estimateError {
                        Text(err).font(.footnote).foregroundStyle(.red)
                    }
                    if !assumedText.isEmpty {
                        HStack(alignment: .top) {
                            Text("Assumed: \(assumedText)")
                                .font(.footnote)
                                .foregroundStyle(Color.secondary)
                            Spacer()
                            if let origin { GroundingBadge(origin: origin) }
                        }
                    }
                } footer: {
                    Text(AIFoodEstimator.apiKey.isEmpty
                         ? "Add an API key in Settings → Food → AI & Estimates to auto-fill the full nutrition panel from the name."
                         : estimated
                            ? "Estimated for one typical serving — if that's not what you meant, refine the name and estimate again."
                            : "Estimates one typical serving: calories, protein, fats, sodium, and more.")
                }
                if calories > 0 {
                    Stepper(value: $servings, in: 0.25...10, step: 0.25) {
                        HStack(spacing: 6) {
                            Text("Portion")
                            Spacer()
                            Text("\(servings.formatted())×\(grams.map { " · \(Int($0)) g" } ?? "")")
                                .foregroundStyle(Color.secondary)
                        }
                    }
                    .onChange(of: servings) { old, new in
                        guard old > 0 else { return }
                        let f = new / old
                        calories = Int((Double(calories) * f).rounded())
                        if !proteinUnknown { protein = Int((Double(protein) * f).rounded()) }
                        grams = grams.map { $0 * f }
                        facts = facts.scaled(by: f)
                    }
                }
                HStack {
                    Text("Calories")
                    Spacer()
                    TextField("0", value: $calories, format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                }
                Toggle("Protein unknown", isOn: $proteinUnknown)
                if !proteinUnknown {
                    HStack {
                        Text("Protein (g)")
                        Spacer()
                        TextField("0", value: $protein, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }
                }
                gramsRow("Carbs (g)", $facts.carbsGrams)
                gramsRow("Fat (g)", $facts.fatGrams)
                if facts != NutritionFacts() {
                    Section("Full Nutrition") {
                        NutritionFactsRows(facts: facts, compact: true)
                    }
                }
                Button("Add to \(mealLabel)") {
                    let log = FoodLog(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                      calories: calories,
                                      proteinGrams: proteinUnknown ? 0 : protein,
                                      grams: grams,
                                      source: "custom",
                                      density: density,
                                      facts: facts)
                    if let barcode { BarcodeLookup.remember(FoodItem(log: log, servings: servings), for: barcode) }
                    onAdd(log)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || calories <= 0)
            }
            .themedForm()
            .keyboardDoneButton()
            .navigationTitle("Custom Food")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                if autoEstimate { await estimate() }
                if scanLabel, CameraCaptureView.cameraAvailable { showCamera = true }
            }
            .sheet(isPresented: $showCamera) {
                CameraCaptureView { image in
                    showCamera = false
                    Task { await readLabel(image) }
                }
                .ignoresSafeArea()
            }
            .onChange(of: labelPhoto) { _, picked in
                guard let picked else { return }
                Task {
                    guard let data = try? await picked.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
                        labelNote = "That photo couldn't be opened."
                        return
                    }
                    await readLabel(image)
                    labelPhoto = nil
                }
            }
        }
        .themedRoot()
        .presentationDetents([.medium, .large])
    }

    private func gramsRow(_ label: String, _ value: Binding<Double>) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("0", value: value, format: .number.precision(.fractionLength(0...1)))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 90)
        }
    }

    private func readLabel(_ image: UIImage) async {
        readingLabel = true
        defer { readingLabel = false }
        guard let label = await NutritionLabelReader.read(image) else {
            labelNote = "Couldn't find a nutrition label in that. Fill the frame with it, straight on and well lit."
            return
        }
        calories = label.calories
        protein = Int((label.protein ?? 0).rounded())
        proteinUnknown = label.protein == nil
        grams = label.grams
        facts = label.facts
        density = grams.flatMap { $0 > 0 ? FoodDensity(caloriesPer100g: Double(calories) / $0 * 100)?.rawValue : nil }
        servings = 1
        assumedText = ""
        labelNote = (label.per100g ? "Filled in for 100 g. Set Portion to what you're having. " : "Filled in for one serving. ")
            + (label.looksOff ? "The calories and macros don't quite add up, so check them against the label." : "Give it a glance against the label.")
        Haptics.success()
    }

    private func estimate() async {
        estimating = true
        estimateError = nil
        defer { estimating = false }
        do {
            let result = try await MealEstimates.food(name)
            calories = result.calories
            protein = result.proteinGrams
            proteinUnknown = false
            grams = result.grams
            facts = result.facts
            density = result.density
            estimated = true
            servings = 1
            assumedText = result.assumed
            origin = result.origin
        } catch {
            estimateError = error.localizedDescription
        }
    }
}


// MARK: - Servings

/// How much of a saved meal is actually being eaten.
///
/// A meal snapshotted from a day's log is one serving and barely needs this
/// screen. A batch is a different object: the stored numbers are the whole
/// tray, and logging it without asking would put four dinners into one
/// evening. Everything scales together — calories, protein, and the full
/// micronutrient panel — so the iron and fiber in a third of a pot of chili
/// are a third of the pot's.
///
/// Two ways in, because meal prep is logged both ways in real life: the tray
/// you cut into four is *servings*, and the container you ate half of is a
/// *percentage*. Neither should require arithmetic, and the yield itself is
/// editable here — a recipe that said four but really fed six is a correction,
/// not a reason to re-import anything.
struct SavedMealServingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let saved: SavedMeal
    let mealLabel: String
    let onLog: (Double) -> Void

    private enum Mode: String, CaseIterable, Identifiable {
        case servings, percent
        var id: String { rawValue }
        var label: String { self == .servings ? "Servings" : "% of batch" }
    }

    @State private var mode: Mode = .servings
    @State private var servings: Double = 1
    @State private var percent: Double = 25
    @State private var editingYield = false

    /// The single source of truth: whichever control is on screen resolves to
    /// a number of servings, and everything below is scaled from that.
    private var loggedServings: Double {
        mode == .servings ? servings : saved.servings(forPercent: percent)
    }

    private var factor: Double { saved.factor(forServings: loggedServings) }
    private var calories: Int { Int((Double(saved.totalCalories) * factor).rounded()) }
    private var protein: Int { Int((Double(saved.totalProtein) * factor).rounded()) }
    private var facts: NutritionFacts { saved.totalFacts.scaled(by: factor) }

    /// Servings left in the batch after this portion, when there's a yield
    /// worth tracking — the actual question on a Wednesday.
    private var remaining: Double { max(0, saved.servings - loggedServings) }

    var body: some View {
        NavigationStack {
            PanelForm {
                // --- What this batch is
                Section {
                    TextField("Name", text: Binding(get: { saved.name }, set: { saved.name = $0 }))
                        .font(.headline)
                        .textInputAutocapitalization(.words)
                        .accessibilityIdentifier("savedMeal.name")
                    HStack {
                        Text(saved.servings > 1 ? "The batch" : "The whole meal")
                        Spacer()
                        Text("\(saved.totalCalories) cal · \(saved.totalProtein) g protein")
                            .foregroundStyle(Color.secondary)
                    }
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { editingYield.toggle() }
                    } label: {
                        HStack {
                            Text("Makes").foregroundStyle(Color.primary)
                            Spacer()
                            Text("\(saved.servings.formatted()) serving\(saved.servings == 1 ? "" : "s") · \(saved.caloriesPerServing) cal each")
                                .foregroundStyle(Color.secondary)
                            Image(icon: editingYield ? "chevron.up" : "chevron.down")
                                .font(.caption2)
                                .foregroundStyle(Theme.textDim)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if editingYield {
                        Stepper(value: Binding(get: { saved.servings },
                                               set: { saved.setServings($0) }),
                                in: 1...48, step: 1) {
                            HStack {
                                Text("Servings in the batch")
                                Spacer()
                                Text(saved.servings.formatted()).foregroundStyle(Color.secondary)
                            }
                        }
                        Text("This changes the size of one serving, here and wherever this meal is logged.")
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                    }
                }

                // --- How much of it
                Section {
                    TextTabs("How to measure", selection: $mode, label: \.label)

                    if mode == .servings {
                        Stepper(value: $servings,
                                in: 0.25...max(1, saved.servings * 2), step: 0.25) {
                            HStack {
                                Text("Eating")
                                Spacer()
                                Text("\(servings.formatted()) serving\(servings == 1 ? "" : "s")")
                                    .foregroundStyle(Color.secondary)
                            }
                        }
                        // The fractions people actually eat, without hunting
                        // the stepper for eight taps.
                        HStack(spacing: 8) {
                            fractionButton("¼", of: 0.25)
                            fractionButton("⅓", of: 1.0 / 3)
                            fractionButton("½", of: 0.5)
                            fractionButton("All", of: 1)
                        }
                        .padding(.vertical, 2)
                    } else {
                        Stepper(value: $percent, in: 5...200, step: 5) {
                            HStack {
                                Text("Eating")
                                Spacer()
                                Text("\(Int(percent))% of the batch")
                                    .foregroundStyle(Color.secondary)
                            }
                        }
                        HStack(spacing: 8) {
                            percentButton(10)
                            percentButton(25)
                            percentButton(50)
                            percentButton(100)
                        }
                        .padding(.vertical, 2)
                    }

                    HStack {
                        Text("That's")
                        Spacer()
                        Text("\(calories) cal · \(protein) g protein")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.foodTint)
                    }
                    HStack {
                        Text(mode == .servings ? "Which is" : "About")
                        Spacer()
                        Text(mode == .servings
                             ? "\(Int(saved.percent(forServings: servings).rounded()))% of the batch"
                             : "\(loggedServings.formatted(.number.precision(.fractionLength(0...2)))) serving\(loggedServings == 1 ? "" : "s")")
                            .foregroundStyle(Color.secondary)
                    }
                } header: {
                    Text("How Much")
                } footer: {
                    Text(remaining > 0
                         ? "\(remaining.formatted(.number.precision(.fractionLength(0...2)))) serving\(remaining == 1 ? "" : "s") left in the batch after this — about \(Int((Double(saved.totalCalories) * (remaining / max(0.25, saved.servings))).rounded())) cal still in the fridge."
                         : "That's the whole batch.")
                }

                // --- What's in it
                Section {
                    ForEach(saved.orderedItems) { item in
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name).lineLimit(2)
                                if let g = item.grams, g > 0 {
                                    Text("\(Int((g * factor).rounded())) g")
                                        .font(.caption)
                                        .foregroundStyle(Color.secondary)
                                }
                            }
                            Spacer()
                            Text("\(Int((Double(item.calories) * factor).rounded())) cal")
                                .foregroundStyle(Color.secondary)
                        }
                    }
                } header: {
                    Text("In This Portion")
                }

                Section("Nutrition — This Portion") {
                    NutritionFactsRows(facts: facts, compact: true)
                }

                if let source = saved.sourceURL, let link = URL(string: source), !source.isEmpty {
                    Section {
                        Link(destination: link) {
                            Label("Open the recipe", icon: "link")
                        }
                    }
                }

                Section {
                    Button {
                        if saved.name.trimmingCharacters(in: .whitespaces).isEmpty { saved.name = "Saved meal" }
                        try? saved.modelContext?.save()
                        onLog(loggedServings)
                        dismiss()
                    } label: {
                        Text("Log to \(mealLabel) — \(calories) cal")
                            .bold()
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(calories <= 0)
                }
            }
            .themedForm()
            .navigationTitle("How Much?")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { servings = min(1, saved.servings) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func fractionButton(_ title: String, of share: Double) -> some View {
        let value = (saved.servings * share * 4).rounded() / 4
        return Button {
            servings = max(0.25, value)
        } label: {
            Text(title)
                .font(.caption.bold())
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(Capsule().fill(Theme.foodTint.opacity(0.15)))
                .foregroundStyle(Theme.foodTint)
        }
        .buttonStyle(.plain)
    }

    private func percentButton(_ value: Double) -> some View {
        Button {
            percent = value
        } label: {
            Text("\(Int(value))%")
                .font(.caption.bold())
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(Capsule().fill(Theme.foodTint.opacity(0.15)))
                .foregroundStyle(Theme.foodTint)
        }
        .buttonStyle(.plain)
    }
}

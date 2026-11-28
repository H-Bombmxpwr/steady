# Steady

**A private, local-first iOS nutrition & fitness tracker — an adaptive calorie budget if you're losing weight, training-driven fuelling if you're training for something.**

`iOS 18.0+` · `SwiftUI` · `SwiftData` · `WidgetKit` · `HealthKit` · `WeatherKit` · `Local-first` · `No external dependencies`

Steady started life as a 75 Hard tracker and grew into a general weight-loss app built on proven methods: an adaptive calorie budget, high-protein targets, real workout programming, and consistency mechanics — all on-device. It now ships **three modes**: the original weight-loss experience, an **athlete mode** built around imported training plans, carb periodization, and sweat-rate hydration, and a **general-health mode** for people tracking food quality, movement, and blood work without chasing a number in either direction.

📖 **[Full documentation →](https://h-bombmxpwr.github.io/steady/)** — feature guides, how the adaptive budget works, AI setup, and support.

> The Xcode project is still named `75`, and the bundle ID / App Group are unchanged so existing data persists. Product scope and the work log live in [`.scratch/fitness-tracker/`](.scratch/fitness-tracker/).

---

## Contents

- [Highlights](#highlights)
- [Features](#features)
  - [Modes](#modes)
  - [Plan & adaptive budget](#plan--adaptive-budget)
  - [Food logging](#food-logging)
  - [Meal planning & prep](#meal-planning--prep)
  - [AI (Gemini)](#ai-gemini)
  - [Workouts & fueling](#workouts--fueling)
  - [Athlete mode](#athlete-mode)
  - [Cycle tracking (opt-in, locked, device-only)](#cycle-tracking-opt-in-locked-device-only)
  - [Coaching & insights](#coaching--insights)
  - [Other tracking](#other-tracking)
  - [Streak](#streak)
  - [Stats](#stats)
  - [Blood work (opt-in)](#blood-work-opt-in)
  - [Integrations](#integrations)
  - [Privacy, security & design](#privacy-security--design)
- [Tech stack](#tech-stack)
- [Architecture](#architecture)
- [Getting started](#getting-started)

---

## Highlights

- 🍽️ **AI food logging** — describe a meal, photograph a plate, or **paste a recipe link** and Gemini itemizes every ingredient with a full nutrition panel.
- 📉 **Adaptive budget** — learns your real burn rate from intake vs. your weight trend, instead of trusting a textbook formula.
- 🏋️ **Workout fueling** — carbs-per-hour, pre/post, and fluids for a session; training days add their burn back to the budget.
- 🚴 **Athlete mode** — imports your plan from **TrainingPeaks**, periodizes carbs to each day's training load, and sets hydration from **your own measured sweat rate** scaled to the local heat index.
- 🤝 **Friends** — invite friends who use Steady, see each other's goal rings and streaks, send cheers and nudges, and compete on a weekly leaderboard or in challenges. Works across all three modes; opt-in, over iCloud sharing, and never shares amounts or weight.
- 🔒 **Local-first & private** — data lives in an App Group container; progress photos and the **cycle log** sit behind Face ID and never touch the Photos app or HealthKit.
- 🎨 **Themed everywhere** — five accent palettes, matching app icons, and widgets that follow your palette.

---

## Features

### Modes

Setup's first question is **Weight Loss, Athlete, or General Health**, because almost everything downstream depends on the answer — the dashboard (`DashboardView` / `AthleteDashboardView` / `GeneralHealthDashboardView`), how targets are computed, and which steps onboarding even shows. Stored on `UserProfile.mode`; switchable in Settings without losing history.

| | Weight Loss | Athlete | General Health |
|---|---|---|---|
| Dashboard leads with | Weight trend + today's budget | Today's session + its fuel | Today + how well you ate it |
| Calories | Maintenance − deficit from pace | Maintenance **+** the day's training | Maintenance (+ training-day fuel) |
| Macros | Protein target only | Carbs/protein/fat periodized to load | Protein target only |
| Hydration | Flat daily goal | Measured sweat rate × heat index | Flat daily goal |
| Plan shape | Weekly weekday grid | Dated sessions (imported or manual) | Weekly weekday grid |
| Health metrics | Add-on toggle | Add-on toggle | Built in |

**General health is both**: a mode of its own, and an add-on toggle (`UserProfile.generalHealth`) that surfaces fiber / sodium / added sugar and blood work on the other two dashboards. `UserProfile.showsGeneralHealth` is the one thing the views ask. Only weight-loss mode runs a deficit — `CalorieEngine.targets` zeroes the pace for anything else, so a pace left behind by a mode switch can't quietly keep cutting.

### Plan & adaptive budget

- **Onboarding** branches on the mode. Weight loss: mode → profile → goal weight + pace → budget preview → training days → hydration → *(cycle)* → blood work → AI key → privacy. Athlete: mode → profile → training + maintenance → TrainingPeaks → training days → sweat & weather → hydration → *(cycle)* → blood work → AI key → privacy. General health: mode → profile → baseline weight + streak style → training days → hydration → *(cycle)* → blood work → AI key → privacy. The cycle step appears only when the profile makes it relevant. ("Prefer not to say" uses the male/female midpoint in the BMR math.)
- **Adaptive budget**: recomputes from your latest weight; goals (weight, pace, protein, water) are editable anytime without breaking history.
- **Adaptive TDEE** *(on by default)*: after 14+ logged days and 14+ days of weigh-ins, it compares what you actually ate against how your weight trend moved (3,500 kcal/lb) and learns your real burn rate — blended with the formula (trust grows with logging; formula keeps a 20% anchor; observed value clamped to sane bounds). Settings shows learned vs. formula so the budget never changes silently.
- **Weight trend**: EWMA-smoothed line over daily weigh-ins (each day a dot), goal line + label, projected goal date, and a *Hide goal line* toggle that re-fits the axis to your data.

### Food logging

Logged into **meals** (breakfast, snacks, lunch, dinner, dessert; time-of-day default) with whole-day totals. Six ways in — **Gemini-first**:

| Path | What it does |
|---|---|
| **Describe Your Meal** | Type or **dictate**; Gemini itemizes every component separately, with a per-item portion assumption. |
| **Photo of Food** | Reads a plate into separate items via Gemini vision. |
| **Recipe from a Link** | Paste a recipe website or YouTube URL; reads the ingredients (and video description/comments) into items, with a **servings** stepper. |
| **Barcode scan** | Crosshair reticle, reads only inside the frame. |
| **Database search** | Live Open Food Facts (~3M products, US-first, relevance-ranked, retried + cached). |
| **Saved Meals / Quick Log / Custom** | Re-log a whole saved combo, a starred/recent food, or enter numbers by hand. |

- **Full nutrition panel** on every food — carbs, fats (sat/trans), cholesterol, sodium, fiber, sugars (incl. added), potassium, calcium, iron.
- **Portion steppers** everywhere — scale a portion and every stat follows; no rebuilding the meal.
- **Grounding badge** — estimates run with Google Search, so named restaurants/brands are checked against published nutrition; a green *Looked up* vs. orange *Best guess* badge shows which answered.
- **Calorie-density colors** (🟢 <1 cal/g · 🟠 1–2.4 · 🔴 >2.4), computed locally from kcal ÷ grams — tag foods everywhere.
- **Nutrition Report** grades the day Noom-style: macro split, FDA "keep under" limits, "get enough" goals, density mix, per-meal breakdown.
- **Fully editable** — tap any logged food to fix its name, meal, portion, or any nutrient in place; swipe to delete; every change saves immediately.

### Meal planning & prep

> **Steady replaces EatRight.** EatRight (the separate meal-prep app) is being retired. Everything it did — recipes, weekly planning, batch cooking, prep and thaw reminders, grocery lists with store routing and aisle notes, price estimates, recipe discovery, ratings, and the Lock Screen shopping list — now lives in Steady, built on Steady's own targets, logging, and design. EatRight had no real users, so nothing is migrated from it; only its ideas came across.

Planning adds to food logging without changing it: someone who only logs food sees one extra menu on Day Plan and nothing else.

- **Choose a meal** from Day Plan — *Ready* (leftovers and saved meals), *Cook* (full recipes filtered by time and work-lunch setup), *Buy* (grocery-store meals), or *Eat out* (real menus near a typed area or your location once). **Add to lunch** plans it; **Log** records it. Planning never counts as eating.
- **Plan meals** for any dates and meals — three work lunches or a whole week. Pick recipes yourself (no AI, works offline) or let the AI draft them against each meal's own Steady target, then review portions, cooking time, groceries, and anything it couldn't satisfy before saving. Allergies and exclusions are checked locally and block a meal rather than warn.
- **Prep** — cooking sessions are derived from what's planned and how often you cook; *Finished cooking* records the real yield and time; portions eaten beyond the fridge window go to the freezer with a thaw reminder; work lunches get a packing reminder. Prepared food is inventory, not intake.
- **Log meal** turns a planned portion into ordinary, editable FoodLogs exactly once, takes it out of the batch, and can be undone. "Someone else ate this" reduces leftovers without touching your nutrition.
- **Groceries** — one list from everything still to be made or bought, minus what you have (including partial amounts) and what you've bought. Purchases are kept as history, so a changed plan shows the difference. Optional store routing, aisle notes, price estimates (labeled with their basis, never presented as complete when they aren't), a Home Screen widget, and a Lock Screen list while you shop.
- **Saved meals & recipes** — one library for quick-log meals and full recipes, plus *Discover* (a bundled catalog of real, sourced recipes) and import from a link or pasted text. Ratings steer future plans.

### AI (Gemini)

- Powers Describe / Photo / Recipe logging, "Estimate Nutrition," missing-protein fill-in, *What Should I Eat?*, and *Summarize My Day*.
- **Bring your own key (optional)** — a shared key is bundled so it works out of the box; add your own free key during onboarding or in **Settings → AI & Estimates**. A built-in guide links straight to Google AI Studio and walks through creating, formatting, and pasting a key.
- **Transparent** — the AI settings screen lists exactly what's sent, and shows the verbatim prompt for every feature with your input rendered as `‹placeholders›`.
- **Private** — only food text/photos and pasted links leave the device (to Google). Weight, progress photos, and everything else stay local.

### Workouts & fueling

- **Exercise database** (873 exercises with instructions, free-exercise-db), a workout builder with per-exercise sets × reps × weight targets, **set-by-set logging** with progressive-overload history, and starter templates (StrongLifts 5×5, PPL, Couch-to-5K).
- **Weekly schedule** built from your presets, with **EventKit calendar sync** (local, no server). *All Workouts* keeps a searchable, alphabetized list one tap away.
- **Fueling engine** *(local, no AI)* — from a workout's type, intensity, duration, and your weight it computes carbs/hr during, a pre-load, recovery carbs + protein, and fluids/sodium. Use the **Fuel Calculator** on demand, or let a **Today's Fuel** card surface it for scheduled workouts.
- **Training-day nutrition** — a scheduled workout's estimated burn is added back to that day's calorie budget, and the sessions' fluid guidance is added to the water target, so eating and drinking the fuel doesn't read as "over."
- **Week's Fuel** — a day-by-day map of the next seven days from the training schedule: what's planned, carbs during long sessions, recovery protein, and each day's budget adjustments. The same guidance appears on any day's detail page, so eating can be planned from the calendar.

### Athlete mode

- **TrainingPeaks import** *(iCalendar feed)* — paste the private calendar-sync URL from TrainingPeaks and planned sessions land as dated workouts. Category is inferred from the sport, intensity from TSS-per-hour (100 TSS ≈ 1 h at threshold) with a keyword fallback. Re-syncing reconciles: moved sessions update in place, deleted ones are removed, hand-entered ones are never touched. Read-only, one direction, no OAuth. Offline `.ics` import too.
- **Dated plan beats the weekly grid** — `Plan.sessions(on:)` prefers imported/dated sessions over the recurring weekday schedule for any day it covers, so a cancelled Thursday stops adding calories to Thursday.
- **Sweat testing** — the standard field protocol (weigh before, log fluid, towel off, weigh after) turned into a personal sweat rate. Implausible tests are excluded, recent and similar sessions weighted higher, and the rate is rescaled by metabolic demand (`WorkoutCategory.metEstimate`) so a hard-ride number isn't applied whole to a mobility session. Salt loss self-reported on a 3-point scale (400/900/1500 mg per litre).
- **Weather-aware hydration** *(WeatherKit)* — NWS heat index drives a fluid and sodium multiplier; carbs never move with the weather. Capped at 34 oz/hr (absorbable ceiling), with the shortfall called out. Manual temp/humidity entry when location is off. Location is requested only on explicit opt-in, never from a view's `.task`.
- **Carb periodization** — the day's `TrainingLoad` (rest → extreme, from TSS or duration × intensity) sets carbs at 3.5–9 g/kg and protein at 1.6–2.0 g/kg; fat takes the remainder above a 0.7 g/kg floor.
- **Maintenance-plus-training calories, without double-counting** — `CalorieEngine.maintenanceTDEE` strips training out of the baseline (subtracting observed training burn from the learned TDEE, or using `ActivityLevel.nonExerciseFactor` on the formula path) before each day's sessions are added back. A body-composition block is capped at 1 lb/week.

### General health mode

- **No deficit, by construction** — the calorie target is maintenance (adaptive TDEE included), with training-day fuel added on top the same way weight-loss mode does it. Setup never asks for a goal weight, and Settings replaces the pace picker with a note.
- **Dashboard** — today's rings, then the health metrics (fiber / sodium / added sugar + latest panel), a **Movement** card (minutes today, minutes and active days over 7, against the 150-min/week guideline as context rather than a target), cycle and fasting if enabled, then weight as a trend and the streak.
- **Everything else is shared** — stats, calendar, photos, and workouts are the same tabs, and `-seedHealth` fills an empty store with a month of plausible data for it.

### Cycle tracking *(opt-in, locked, device-only)*

- Offered at setup only when the profile makes it relevant — suggested for a female profile, **asked as a real question** for "prefer not to say" rather than assumed.
- Phase detection (menstrual / follicular / ovulatory / luteal) with cycle length learned from logged history; implausible gaps (<21 or >45 days) ignored as missed logs, 28-day default until there's enough to learn from.
- Luteal phase applies a small (5%) fluid bump — the one phase effect concrete enough to move a number. Everything else is framed as context, not prescription.
- **Locked behind Face ID / PIN** via `ProtectedArea.cycle`, alongside progress photos, re-locking whenever the app backgrounds. The locked dashboard card leaks nothing — no phase, no day count. Never written to HealthKit, never included in an AI request, erasable in one action.

### Coaching & insights

- **What Should I Eat?** — Gemini suggests three realistic options that fit what's *left* of today's calories and target the protein gap (lab-aware; skips what you already ate); each logs in one tap.
- **Summarize My Day / Week in Review** — the coach reviews what you ate and suggests concrete substitutions (weekly version finds repeating patterns).
- **Patterns** *(on-device)* — correlation mining over 90 days: drinks vs. next-morning scale, short sleep vs. appetite, salty days vs. water weight, workout-day eating, weekends vs. weekdays. Nothing leaves the device.
- **Month in Review** — a Wrapped-style poster for any month, shareable as an image.

### Other tracking

- **Water** (bottle-size step), **weight**, **alcohol** in standard drinks (~98 cal each), **supplements** (daily/weekly with reminders), **body measurements** (waist/hips/chest/arm/thigh).
- **Fasting window** *(opt-in)* — no extra logging; your last food starts the clock, the first food of the day ends it. Dashboard card + eating-window history.

### Daily goals & friends

- **Choose your goals** (Settings → Daily Goals): calories, protein, water, progress photo, workout. Only the ones that are on count toward the daily score, streak, and calendar.
- **Friends** (opt-in, dashboard card): CloudKit zone sharing with invite links, mutual via a public-database handshake; cheers/nudges/challenge invites as CloudKit query-subscription pushes; leaderboard and challenges scored as each person's daily % of their *own* goals, so modes compare fairly. See [docs/friends.md](docs/friends.md) for the one-time CloudKit index setup.

### Streak

- The streak counts a day when you **meet at least one goal** by default. Switch to **all goals** or **log anything** at onboarding or in Settings.
- Recomputed from data every time, so **backfilling a missed day** (Calendar → that day → log anything) reconnects it retroactively.

### Stats

- **Body**: weight + trend + goal, water, workout minutes by type, steps & sleep (Health), measurements.
- **Food**: calories vs. budget, protein, calorie-density mix, fiber vs. 28 g, sodium vs. 2,300 mg, alcohol, eating window.
- Every series across **Today / 7D / 30D / 90D / YTD / All / custom range**.

### Blood work (opt-in)

- Log LDL, HDL, triglycerides, fasting glucose, A1C. With the toggle on, day summaries weight swaps toward improving those markers and the nutrition report tightens the relevant limits — framed as prep for the doctor, **never medical advice**. Only the bare numbers (nothing identifying) steer requests; panels chart over time.

### Integrations

- **Apple Health (two-way)** — writes weight/water/nutrition/workouts; reads steps, sleep, and external weigh-ins (Garmin / Watch / smart scales flow in via Health).
- **Workout import** — anything written to Health (Watch, Garmin Connect, Strava…) imports into the day log once (UUID remembered), mapped to categories, counting toward minutes and the streak.
- **Widgets** — small / medium / large home screen + lock-screen (circular, rectangular, inline). The large widget shows calories, protein, water, **weight, carbs, and workout**. Widgets follow the in-app accent palette and offer one-tap water logging.
- **Siri shortcuts** — "log water," "log a meal" (spoken, itemized, totals read back), "open today."
- **Live Activity** *(optional)* — remaining calories, protein, and water on the Lock Screen / Dynamic Island.
- **Notifications** — morning weigh-in, hydration nudges (with a log-water action), workout reminders, a smart streak-at-risk guard, supplement reminders.

### Privacy, security & design

- **Face ID protects progress photos** (app entry is open) with an optional **backup PIN** (salted hash in the Keychain). Photos live in the app's Documents, invisible to the Photos app unless you export them.
- **Themed launch & app-switcher cover** — branded Steady screens, not a lock screen.
- **Photo timelapse** — builds an MP4 from progress photos on-device.
- **Themes & brand** — five accent palettes + light/dark/system, applied live; matching app icons (light & dark per palette); per-domain card tints; the native Liquid Glass tab bar on iOS 26.
- **Micro-interactions** — colored shadows, spring-settling rings/bars, and haptics on key taps and confirmations.
- **Backup export** — a single JSON with embedded photos. All data persists across rebuilds (same bundle ID) in the App Group container.

---

## Tech stack

| Area | Choice |
|---|---|
| Min OS / UI | iOS 18.0+, SwiftUI |
| Persistence | SwiftData in an App Group container (shared with widgets) |
| Frameworks | WidgetKit, HealthKit, EventKit, AVFoundation, Vision, LocalAuthentication, AppIntents |
| AI | Google Gemini (text + vision + `url_context`), Google Search grounding |
| Dependencies | None required |
| Photos | `Documents/Photos` (local, Face ID-gated) |

---

## Architecture

```
Shared/        SwiftData models, CalorieEngine, FuelingEngine, Persistence,
               WidgetSnapshot — compiled into BOTH app + widget
Widgets/       WidgetKit extension (home + lock screen, interactive logging)
75/
  App/         Entry point, photo lock (Face ID + PIN), launch/privacy
               screens, Theme (colors, cards, haptics, button styles)
  Resources/   Exercises.json (free-exercise-db), Secrets.plist (git-ignored)
  Services/    FoodPlanning/ — planning core: FoodPlanningStore (every
               planned/cooked/bought/eaten mutation, incl. the logging bridge),
               GroceryPlanner, PrepPlanner, CookSplit, MealPlannerAI,
               RecipeDiscovery, FoodNotifications, FoodBackup
               Backup, FoodDatabase (Open Food Facts), ExerciseDatabase,
               AIFoodEstimator (Gemini), HealthKit, InsightsEngine
               (on-device patterns), Notifications, CalendarSync, Timelapse
  Views/
    Onboarding/  Multi-step plan setup (incl. optional AI key step)
    Dashboard/   Rings, trend chart, streak, fuel card, tab bar (+ Settings)
    Stats/       Time-range charts for every tracked series
    Day/         Day detail logging + workout form
    Food/        Search, portion picker, describe/photo/recipe, barcode;
                 Planning/ — plan meals, review, groceries, prep, recipes
    Calendar/    Custom month grid history
    Photos/      Gallery, viewer, compare, timelapse (Face ID gated)
    Workouts/    Builder, exercise picker + history, templates, schedule, fuel
    Settings/    Goals, targets, AI & estimates, supplements, notifications,
                 Health, appearance, backup, erase
.scratch/      Local issue tracker: PRD + implementation issues
```

> **Widget memory:** the widget target only compiles `Shared/` + `Widgets/` and never opens SwiftData at render — it reads a small precomputed `WidgetSnapshot` from the App Group, so it stays under the ~30 MB widget memory cap.

---

## Documentation site

The user docs in [`docs/`](docs/) are Markdown, built with **Sphinx** (MyST parser, and a small in-repo theme in `docs/_themes/steady`) and published to GitHub Pages at <https://h-bombmxpwr.github.io/steady/> by [`.github/workflows/docs.yml`](.github/workflows/docs.yml) on every push to `main` that touches `docs/`.

```bash
python3 -m venv .venv && .venv/bin/pip install -r docs/requirements.txt
.venv/bin/sphinx-build -W -b html docs docs/_build/html   # -W: warnings (broken links) fail
open docs/_build/html/index.html
```

New page: add `docs/<name>.md` and list it in the `toctree` at the bottom of `docs/index.md`. Link between pages as `[text](other-page.md)` or `[text](other-page.md#a-heading)`.

## Getting started

1. **Open** `75.xcodeproj` in Xcode 16+.
2. **Gemini key** *(optional)* — a shared key is bundled. To use your own, either paste one in **Settings → AI & Estimates** at runtime, or create `75/Resources/Secrets.plist` (git-ignored) with a `GeminiAPIKey` string. Free keys: [aistudio.google.com/apikey](https://aistudio.google.com/apikey).
3. **First device build** — let Xcode register the App Group + HealthKit capabilities (automatic signing).
4. **Run on device.** Free provisioning = 7-day installs; the paid Apple Developer Program ≈ 12-month installs and unlocks TestFlight.

### TestFlight

Set the destination to **Any iOS Device**, then **Product → Archive → Distribute → App Store Connect**. Testers install via the **TestFlight** app (email invite or a public link). See [`.scratch/fitness-tracker/testflight-what-to-test.md`](.scratch/fitness-tracker/testflight-what-to-test.md) for ready-to-paste beta notes.

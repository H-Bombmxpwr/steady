---
title: Workouts & fueling
summary: Building workouts, scheduling your week, and eating around training.
---

# Workouts & fueling

## Building workouts

Build workouts first, then put them on your week.

**Create a workout** with a name, type (strength, cardio, sports, mobility, other), default duration, and whether it's outdoors. Then open it and add exercises from the built-in database — **873 exercises with instructions**, searchable by name, muscle group, and equipment.

Each exercise carries **target sets × reps × weight**, and can have its own rest time.

**Starter templates**: StrongLifts 5×5, Push/Pull/Legs, and Couch-to-5K. You can edit them.

**All Workouts** lists your workouts alphabetically, with search.

## Logging sets

Log a workout and its exercises are filled in from your targets, with last time's numbers beside each set.

- **Tick a set** when it's done. That starts your rest.
- **Rest timer.** The countdown shows in the workout, on the Lock Screen, and in the Dynamic Island, with buttons to add 15 seconds or skip. A notification says when it's over. Set your usual rest, or turn off starting it by itself, under **Settings → Training & Health → Lifting**.
- **Supersets.** In an exercise's **⋯** menu, choose **Superset with…** to join it to the next one. They're labelled A1, A2, and so on, and the rest comes after the last of them. You can set them up in a saved workout too.
- **Leave and come back.** A workout you've started is kept if you close it or the app. Opening it again picks up where you left off, and **Start Over** clears it.
- **Unticked sets.** If you've ticked some and not others, Steady asks whether to log all of them or only the ticked ones.

## Progress on each lift

**Workouts → Lifts** lists every exercise you've logged sets of. Open one for charts of its estimated one-rep max, top set, and volume, with every past session below.

The estimate is weight × (1 + reps ÷ 30), known as the Epley formula, from sets of 12 reps or fewer. Use it to compare sessions.

Coming from Strong or Hevy? [Bring your history](integrations.md#history-from-other-apps).

## The weekly schedule

Put any workout on a day and time and it becomes part of your week. Choose **Just one day** instead to add it to a single date. The schedule drives several things at once:

- **Rest days vs. training days.** Workouts only count toward your daily goals on scheduled days. Other days are rest days, with no workout reminder.
- **Your calorie and water targets** for that day (below).
- **Workout reminders**, if you've enabled notifications.
- **Calendar sync.** One tap writes your schedule into your iPhone calendar as weekly repeating events, using EventKit — locally, no server. Re-run it after you change the schedule.

## The calendar

The **Calendar** tab shows a month or a week, with each day's workouts, how much of your goals you met, and training time for each week. The week view adds up workouts, time done, and time to go.

- Tap **+** on a day to add a workout to that day only, add one that repeats every week, or make it a rest day.
- Hold and drag a workout to another day, or use its menu to edit, move, or skip it. Anything with the three-line mark can be dragged.
- Tap a day to see what's on it, and **Open Day** for its full log.

You can plan up to four months ahead. Workouts from [Intervals.icu](integrations.md#intervalsicu), a training calendar, or a [coach](friends.md#coaching) show here too.

## The fueling engine

This works out what to eat and drink around a session from its type, intensity, and duration, and your current bodyweight. It runs on your phone.

The guidance follows mainstream endurance nutrition (ACSM and ISSN ranges):

| What | Guidance |
|---|---|
| **Carbs during** | Roughly 30–60 g/hr for sessions of 1–2.5 hours, scaling up toward ~90 g/hr beyond that. None under an hour. |
| **Fluids** | 16–24 oz/hr depending on intensity |
| **Sodium** | 300–700 mg/hr on long or hard endurance days |
| **Before** | A light carb top-up ahead of endurance work; a smaller one before lifting |
| **After** | About 1 g/kg bodyweight in carbs to refill glycogen, plus ~0.3 g/kg protein for repair |

**Mid-workout carbs only matter for cardio and sports that run long.** For strength training, mobility, and anything under an hour, the guidance covers only before and after.

> This is general guidance. Adjust it to how you feel.

## Your own sweat rate

*Athlete mode, and any mode with a training plan linked.* The fluid numbers above are population averages, and measured sweat rates vary from roughly **0.3 to 2.4 litres an hour** between people doing the same session. A test gives your own.

**The protocol** takes one session and a scale:

1. Weigh yourself right before — dry, minimal kit, after the bathroom.
2. Train as normal. Twenty minutes minimum; an hour is better.
3. Track everything you drink.
4. Towel off and weigh again, in the same clothes.

Your rate is the weight you lost, plus what you drank, divided by the time.

Log it from a workout's menu on the Day Plan (**Take a sweat test**), or under **Settings → Training & Health → Sweat Rate**. From then on your fluid and sodium targets come from your own numbers instead of a table. Steady weights recent tests more heavily, scales between session types (a rate measured on a hard ride isn't applied whole to a stretching session), and ignores a test with an impossible result, such as one from a mistyped weight.

It also flags **how salty your sweat is** from the white-crust-on-your-kit question. Sweat sodium runs from roughly 200 to 2000 mg per litre, and across a long hot day that difference is several grams.

A second test in different weather makes the estimate more accurate.

## Heat and humidity

*Athlete mode, and any mode with a training plan linked.* With weather-aware fueling on, Steady works out the **heat index** — apparent temperature, once humidity stops sweat evaporating — and scales your fluid and sodium with it.

Carbs don't move with the weather; only what you drink does.

At a dangerous heat index, Steady warns you and suggests moving the session, because drinking more doesn't make it safe. In the cold, it reminds you to drink on a schedule, because thirst drops more than fluid loss does.

Fluid advice is capped at about what a person can absorb, 34 oz an hour. If you lose more than that, Steady says so and tells you to make up the rest afterwards.

## Logging fuel during a workout

*Athlete mode.* Tap **Add fuel** under a session on the dashboard or in the day log, or tap the session on the Day Plan and choose it there.

- **Gel**, **Chews**, and **Drink mix** log one serving in a tap. They start with typical label values: 25, 24, and 21 g of carbs. Tap a logged one to change it, and the button uses your numbers from then on.
- **Your own numbers** takes a name, carbs, sodium, and calories from the label, for one serving. Each one you add stays in the list to tap next time, so you can keep several brands.
- Anything else you've used during a workout is listed below them. **Search or scan a food** opens the usual food search and barcode scanner.
- The top of the screen shows the carbs you've taken against the session's target, such as *45 of 90 g carbs*, with sodium and calories.

Fuel counts in the day's calories, carbs, and sodium. It isn't part of any meal: the day log lists it under **During workouts**. The Day Plan already leaves room for the session's carbs, so logging them doesn't make your meals smaller. If you switch modes later, what you logged stays.

## Where fueling shows up

**Today's Fuel card** appears on the dashboard on days with a scheduled workout. It shows carbs-per-hour at a glance for each session; tap one for the full before/during/after breakdown.

**Any day's detail page** shows the same guidance for that date.

**Week's Fuel** (Workouts tab) maps the **next seven days** in one screen: what's scheduled each day, carbs during the long sessions, recovery protein, each day's budget adjustment, and which days are rest days.

**Fuel Calculator** gives the same guidance for any type, intensity, and duration you enter, without changing your schedule.

## Training-day nutrition

A scheduled workout changes that day's targets automatically:

- **Calories go up** by the session's estimated burn.
- **Water goes up** by the session's fluid guidance.

Both adjustments show on the day, labeled — *"+450 cal · +20 oz water added to today's budget for training"* .

You can turn this off in Settings if you'd rather hold one flat budget every day.

## Workouts from other apps

Anything written to Apple Health imports automatically — Apple Watch, Garmin Connect, Strava, and anything else that syncs there. Each session imports **once** (Steady remembers the identifier), gets mapped to a workout category, and counts toward your minutes and your streak.

See [Integrations](integrations.md).

{.next}
Next: [Race training →](race-training.md)

---
title: Your calorie budget
summary: How Steady sets your daily calories, adjusts them from your results, and charts your weight.
---

# Your calorie budget

{.lede}
Where your daily calorie number comes from, how Steady corrects it from your own results, and why the weight chart shows a trend instead of your actual weigh-ins.

## The starting estimate

With no logs yet, Steady uses a standard formula:

1. **Mifflin-St Jeor** turns your age, height, weight, and sex into a **basal metabolic rate** — what you'd burn lying in bed all day.
2. Your **activity level** multiplies that into a **total daily energy expenditure (TDEE)** — what you burn living your life.
3. Your **goal pace** subtracts from it. Losing a pound a week means a deficit of roughly 500 calories a day, since a pound of fat stores about 3,500 calories.

That gives your daily budget. It's an estimate, and it can be off by several hundred calories either way.

## Adaptive TDEE

Once you have **14 or more days of logged food** and **14 or more days of weigh-ins**, Steady compares the formula with your results:

> If you averaged 2,100 calories a day and your weight trend dropped 1.2 lb over that stretch, then you actually burned about 2,100 + (1.2 × 3,500 ÷ days) per day — no matter what the formula predicted.

It compares that observed burn against the formula's guess and blends the two:

- **Trust grows with logging.** The more consistently you log, the more weight the observed number carries.
- **The formula keeps a 20% anchor.** Even with months of data, the equation never drops out entirely. This limits the effect of a stretch of incomplete logging.
- **The observed value is clamped** to a plausible range, so one unusual week (a salty holiday, an illness, a broken scale) has a limited effect.

Settings shows the learned value and the formula value side by side, so you can see how far they differ. You can also turn the adjustment off.

### Why it needs two weeks

Weight moves for reasons that have nothing to do with fat: sodium, carbohydrate stores, hydration, and hormones can swing the scale several pounds in either direction inside a single week. Over two weeks or more, those swings mostly cancel out and the underlying trend shows through. Three days of data would mostly measure water.

## The weight trend

Steady charts two things: your **actual weigh-ins** as individual dots with a thin connecting line, and a thicker **trend line** that smooths them.

The trend uses an exponentially weighted moving average — recent weigh-ins count more than older ones, and a single one moves the line only a little. This is the number Steady uses for everything: your headline weight, the adaptive TDEE math, and your projected goal date.

Other things on the chart:

- **Goal line** with its label, plus a *Hide goal line* toggle. Hiding it re-fits the vertical axis to just your own data, which makes changes easier to see when the goal is far away.
- **Projected goal date**, extrapolated from your current trend rather than your intended pace.

## Protein, water, and training days

Your budget is three numbers, not one:

- **Calories** — from the math above.
- **Protein** — set high, because protein helps keep muscle in a deficit and is filling for its calories.
- **Water** — your hydration goal, logged in whatever bottle size you set.

On days with a **scheduled workout**, Steady adjusts both the calorie and water targets upward to cover the session, so eating and drinking what training requires doesn't read as going over. That math is explained in [Workouts & fueling](workouts-and-fueling.md).

(your-own-carbs-fat-and-days)=
## Your own carbs, fat, and days

**Settings → Goals & Targets → Carbs, fat & goals by day** works in every mode:

- **Carbs and fat** are worked out for you until you set your own. Set one, and the other takes the calories that are left.
- **Net carbs** counts carbs less fiber toward your carb goal.
- **Any day of the week** can differ, in calories, protein, carbs, or fat. Calories are a change from your usual budget, such as +300 on Saturdays, so the budget Steady learns from your weight keeps working underneath. A cut stops at 1,500 calories for men, 1,200 for women, and 1,350 if you haven't said.

Extra calories on some days slow your weekly progress unless you take them off others, so the screen shows what your changes average out to. These goals count in your streak, stats, widgets, and Day Plan.

## Changing your goals

Everything is editable at any time in **Settings** — goal weight, pace, protein target, water target. Changing a goal **never rewrites what you logged**. Past days are scored against your current goals, so a change can move old scores and your streak.

## The streak

You choose what keeps the streak going: **I meet at least one goal** (the default), **I meet all my goals** (every one of them), or **I log anything** (any food, water, weight, workout, or photo). Switch during setup or in Settings.

Either way the streak is **recomputed from your data every time**, never stored as a counter. That means backfilling works: open the Calendar tab, tap a day you missed, log anything, and the streak reconnects retroactively.

{.next}
Next: [Food logging →](food-logging.md)

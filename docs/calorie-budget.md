---
title: Your calorie budget
summary: How Steady sets your daily calories, adjusts them from your results, and charts your weight.
---

# Your calorie budget

## The starting estimate

With no logs yet, Steady uses a standard formula:

1. **Mifflin-St Jeor** turns your age, height, weight, and sex into a **basal metabolic rate** — what you burn at rest.
2. Your **activity level** multiplies that into what you burn in a normal day **without exercise**: your maintenance on a rest day.
3. Your **goal pace** subtracts from it. Losing a pound a week means a deficit of roughly 500 calories a day, since a pound of fat stores about 3,500 calories.

That gives your budget for a rest day. **Each workout then adds what it burns**, on the day you do it, so exercise is counted once. It's an estimate, and it can be off by several hundred calories either way.

## Adaptive TDEE

Once you have **14 or more days of logged food** and **14 or more days of weigh-ins**, Steady compares the formula with your results:

> If you averaged 2,100 calories a day and your weight trend dropped 1.2 lb over that stretch, then you burned about 2,100 + (1.2 × 3,500 ÷ days) per day.

It blends that with the formula's guess:

- **Trust grows with logging.** The more consistently you log, the more weight the observed number carries.
- **The formula keeps at least 20% of the weight.** This limits the effect of a stretch of incomplete logging.
- **The observed value is clamped** to a plausible range, so one unusual week (a salty holiday, an illness, a broken scale) has a limited effect.

Settings shows the learned value and the formula value side by side. You can also turn the adjustment off.

### Why it needs two weeks

Weight also moves for reasons other than fat: sodium, carbohydrate stores, hydration, and hormones can swing the scale several pounds in either direction inside a single week. Over two weeks or more, those swings mostly cancel out and the trend shows through.

## The weight trend

Steady charts two things: your **actual weigh-ins** as individual dots with a thin connecting line, and a thicker **trend line** that smooths them.

The trend uses an exponentially weighted moving average — recent weigh-ins count more than older ones, and a single one moves the line only a little. Steady uses it for your headline weight, the adaptive TDEE math, and your projected goal date.

Other things on the chart:

- **Goal line** with its label, plus a *Hide goal line* toggle. Hiding it re-fits the vertical axis to just your own data, which makes changes easier to see when the goal is far away.
- **Projected goal date**, from [the outlook](#outlook) below: what you burn and what your budget lets you eat.

(outlook)=
## The outlook

In weight loss mode, the **Calendar** tab has an **Outlook**: what you could weigh from now until your goal if you hold your goals. It gives a likely date with a range, a chart, and the end of each month. Tap a day ahead to see that day.

It assumes you eat your budget, and allows for burning less as you get lighter. What you burn comes from the standard formula at first. After about two weeks of food and weigh-ins it comes from your own results, and the range narrows the more days you log. It's an estimate, and real weeks go up and down.

## Protein, water, and training days

Your budget has three numbers:

- **Calories** — from the math above.
- **Protein** — set high, because protein helps keep muscle in a deficit and is filling for its calories.
- **Water** — your hydration goal, logged in whatever bottle size you set.

On days with a **workout**, planned or only logged, Steady adjusts both the calorie and water targets upward to cover it, so eating and drinking what training requires doesn't read as going over. Turn **Fuel training days** off and your usual exercise is averaged into every day instead. That math is explained in [Workouts & fueling](workouts-and-fueling.md).

(your-own-carbs-fat-and-days)=
## Your own carbs, fat, and days

**Settings → Goals & Targets → Carbs, fat & goals by day** works in every mode:

- **Carbs and fat** are worked out for you until you set your own. Set one, and the other takes the calories that are left.
- **Net carbs** counts carbs less fiber toward your carb goal.
- **Any day of the week** can differ, in calories, protein, carbs, or fat. Calories are a change from your usual budget, such as +300 on Saturdays, so the budget Steady learns from your weight keeps working underneath. A cut stops at 1,500 calories for men, 1,200 for women, and 1,350 if you haven't said.

Extra calories on some days slow your weekly progress unless you take them off others, so the screen shows what your changes average out to. These goals count in your streak, stats, widgets, and Day Plan.

## Changing your goals

Everything is editable at any time in **Settings** — goal weight, pace, protein target, water target. A change applies from today. Finished days keep the targets they had, so old scores and your streak stay put. If you add or remove a workout on a past day, that day's calories still follow.

Close to a race, athlete mode puts any deficit aside. See [Race training](race-training.md#food).

(starting-over)=
## Starting over

**Settings → Goals & Targets → Start date** moves day one, for a new year or a new push, and sets new goals to go with it. Everything you've logged stays.

- **Day one** can be in the past, today, or up to a year ahead. Days before it keep the goals they had. Set one ahead, such as January 1, and your goals stay as they are until that day, then the new ones take over by themselves. Meals you plan past it already use the new goals. Open the same screen to change or cancel it.
- **Starting weight** is your weigh-in nearest that day, or type one. Progress is measured from there.
- **Goal weight and pace** show the calories and protein they'd give you before you save. If you typed in your own calorie budget, you choose whether the pace replaces it.
- **The streak** can start over from day one or keep going. Badges you've earned stay either way.

**Getting ready for something?** Add a wedding, a trip, or a race and its date. Steady picks the gentlest pace that reaches your goal in time. If that isn't realistic, it says so, picks the pace that gets you as far as is sensible (no more than about 1% of your weight a week), and shows what you could weigh by then. You can pick another pace. Your dashboard counts down to the day.

From December 26 to January 15, a card on the dashboard offers to start the new year at day one. **Not this year** puts it away until the next.

## The streak

You choose what keeps the streak going: **I meet at least one goal** (the default), **I meet all my goals** (every one of them), or **I log anything** (any food, water, weight, workout, or photo). Switch during setup or in Settings.

The streak is worked out from your log, so you can fill in a missed day: open the Calendar tab, tap the day, and log something.

{.next}
Next: [Food logging →](food-logging.md)

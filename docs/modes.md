---
title: Modes
summary: Weight loss, athlete, or general health — three dashboards, three sets of targets.
---

# Modes

{.lede}
Steady has three modes. Each has its own dashboard and its own way of working out targets.

## The question at setup

The first screen of setup asks what you're here for. Your answer decides your dashboard, how your targets are worked out, and which questions the rest of setup asks.

You can switch modes later in **Settings → Mode** without losing anything you've logged.

| | Weight Loss | Athlete | General Health |
|---|---|---|---|
| **Dashboard opens on** | Today's budget and your weight trend | Today's session and the fuel for it | What you ate today |
| **Calories** | Maintenance minus a deficit set by your pace | Maintenance **plus** the day's training | Maintenance, plus training-day fuel |
| **Macros** | A protein target; calories do the rest | Carbs, protein, and fat periodized to the day's load | A protein target; calories do the rest |
| **Hydration** | A flat daily goal | Your measured sweat rate, scaled to the weather | A flat daily goal |
| **Weight** | Shown first | Watched for under-fuelling | Shown as a trend |
| **Fueling (carbs per hour, sodium)** | Once you link a training plan | Always | Once you link a training plan |
| **Plan** | A weekly grid of workout days | Dated sessions, imported or entered | A weekly grid, if you want one |
| **Health metrics** | Optional add-on | Optional add-on | Built in |

## Weight loss mode

The default: an adaptive calorie budget, a smoothed weight trend, a streak, and a goal date. See [Your calorie budget](calorie-budget.md).

## Athlete mode

**Today's session leads.** Imported from a [training calendar](integrations.md#training-calendars), or entered by hand, with carbs-per-hour, fluid, sodium, and estimated burn on the card itself. Tap it to see it on the Day Plan with the meals around it, or hold it for the full before/during/after breakdown.

**Fitness and form.** The **Fitness & Form** card weighs six weeks of your training against the last one and says what that means today: go hard, hold steady, or take it easy. It looks at the week you've planned, and at your resting heart rate and heart rate variability when a watch records them. It's worked out on your phone from the workouts in your log, needs about three weeks of them, and never changes your plan.

**Calories start at maintenance and add the training on top.** A rest day and a five-hour day need different amounts. To avoid counting training twice, the maintenance figure has training stripped out of it, so each day's sessions can be added back individually.

**Carbs are periodized to the day's load.** Not a fixed macro split — the ISSN and ACSM bands run from about 3.5 g/kg on a rest day to 9 g/kg on a very big one, and the day's classification comes from its TSS when your plan publishes one, or its duration and intensity when it doesn't.

**Protein holds steady** at 1.6–2.0 g/kg, higher on hard days and higher again if you're running a deliberate deficit. **Fat has a floor** — going too low costs hormones and fat-soluble vitamin absorption, so calories give way before fat does.

**Hydration comes from your own sweat rate** once you've run a test, scaled to the local heat index. See [Workouts & fueling](workouts-and-fueling.md#your-own-sweat-rate).

### Eating at maintenance

Athlete mode defaults to **eat at maintenance**, because a deficit makes under-fuelling during training more likely.

If you want a body-composition block, turn it off and set a pace — but Steady caps the deficit at **1 lb/week** whatever you ask for, and raises your protein target to 2.0 g/kg. Steeper than that and performance and lean mass go before fat does.

The weight card also watches for this: a sustained drop during a hard training block gets called out, because it usually means under-fuelling before it means progress.

## General health mode

For tracking what you eat and how you move without a weight goal or a training plan.

**No deficit.** Your calorie target sits at maintenance, worked out the same adaptive way as everywhere else, with training-day fuel added on top if you log a session. There is no goal weight, and setup never asks for one.

**The day is the dashboard.** Calories, protein, and water up top; then **fiber, sodium, and added sugar** against sensible daily marks, with your latest blood panel underneath.

**Movement without a training plan.** Minutes today, minutes across the last seven days, and how many of those days you moved at all — shown against the usual 150-minutes-a-week guideline for context. It isn't a goal.

**Weight is still there**, as a smoothed trend near the bottom of the dashboard.

Cycle tracking and fasting sit on this dashboard too, if you've switched them on.

## The general-health add-on

The same health metrics are available as a switch in the other two modes. Turn on **Track general health** and whichever dashboard you picked also surfaces fiber, sodium, and added sugar, with blood-work tracking alongside.

It's always on in general-health mode. Change it any time in **Settings → Mode**.

## Cycle tracking

Optional, off unless you ask for it, and offered at setup only when your profile makes it relevant or says *prefer not to say*.

Log the first day of a period and Steady works out where you are: **menstrual, follicular, ovulatory, or luteal**. It learns your cycle length from your own history (recent cycles weighted more heavily, implausible gaps ignored as missed logs) and falls back to a 28-day default until it has two or three to learn from.

It adds:

- **Context for your weight.** A rise in the luteal week is usually water, and the app says so.
- **A small hydration nudge.** Core temperature runs a touch higher in the luteal phase, so you sweat sooner. This is the only phase effect that changes a target.
- **Phase notes.** Research on cycle phase and performance is mixed, and people vary more than the average effect, so these are context and not advice.

### Privacy

Cycle data is held to a stricter standard than anything else in the app:

- **Locked behind Face ID**, with your backup PIN as the fallback, alongside your progress photos. It re-locks every time the app leaves the foreground, and the dashboard card shows nothing but the word "Locked" until you unlock it .
- **Stored only on this device.** No feature sends it anywhere. A [backup](your-data.md#backup-and-restore) you make includes it.
- **Never written to Apple Health**, even with Health sync switched on.
- **Never included in an AI request.**
- **Switchable off, and erasable for good**, in Settings.

{.next}
Next: [Getting started →](getting-started.md)

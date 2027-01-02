---
title: Integrations
summary: Apple Health, Intervals.icu, Strava, Garmin, training calendars, weather, widgets, Siri shortcuts, Live Activity, notifications, and calendar sync.
---

# Integrations

These are set up in **Settings → Connections**, unless a section says otherwise. What comes in shows on the [Day Plan](meal-planning.md).

## Intervals.icu

[Intervals.icu](https://intervals.icu) is a free training site that collects workouts from Garmin, Wahoo, Polar, and others, plans new ones, and works out how fit and how tired you are. It's optional. It has its own page in **Settings → Connections → Intervals.icu**, with two ways to connect:

- **Calendar link.** Copy your calendar's iCal link on the Intervals.icu website (it starts with `https://intervals.icu/api/cal/` and ends in `.ics`) and paste it in. Your planned workouts come in and stay up to date. Anyone with that link can see your calendar, so keep it to yourself. It only covers the calendar, and isn't an API key.
- **Full connection.** Also brings finished workouts and their maps, fitness and fatigue, sleep and recovery, and can send your workouts there. It replaces the calendar link. It appears once Intervals.icu has approved Steady's sign-in.

Connecting only reads; nothing is sent there unless you turn it on. It works alongside training calendars: a session that's in both shows and counts once.

### Planned workouts

The next six weeks of its calendar land on your Day Plan with their length, load, distance, and steps, which fueling is worked out from. Sessions you move or delete there follow here.

**Getting your training plan in:**

1. Make a free account at intervals.icu and connect your watch's account in its settings, so past training counts.
2. Open its calendar and add a plan from the library, build workouts, or drop in the workout files your coach sent.
3. Give each workout a sport and a length.
4. Pull down to refresh in Steady.

Already have the plan in another app? Connect that as a training calendar, then turn on **Include my other training calendars** to copy the week ahead to Intervals.icu.

### Fitness and form

Steady works out its own [Fitness & Form](modes.md) from your workouts. While Intervals.icu is connected, its fitness and fatigue take over, because it can use power, heart rate, and years of history. Disconnect it, or go a couple of days without a sync, and Steady's own numbers return.

### Filling the gaps

- **Workouts** Apple Health doesn't have are added. One that arrives both ways is counted once.
- **Maps, heart rate, and splits** appear on workouts whose app didn't share them with Health. Strava's activities can't be read this way; Strava doesn't allow it.
- **Sleep, resting heart rate, heart rate variability, and weigh-ins** fill only days Health has none.

### Sending workouts to a Garmin

Turn on **Send my workouts** on the Intervals.icu page in Connections. The next seven days of workouts you planned in Steady go to your Intervals.icu calendar and follow every change, move, and skip. Then:

1. On intervals.icu, open Settings and connect Garmin.
2. Turn on **Upload planned workouts**.
3. Sync your watch with Garmin Connect.

Runs and rides arrive as steps with heart-rate zones. Strength workouts arrive as timed blocks with the exercises, sets, and weights in the notes. Delete one on Intervals.icu and Steady won't send it again. Sessions that came from Intervals.icu are never sent back.

**Send food, water and weight** is off unless you turn it on. It sends each day's calories, carbs, protein, fat, water, and weight.

Disconnecting takes back the upcoming workouts Steady sent and removes the upcoming ones it brought in. What you've done stays.

## Training calendars

Any app that gives you a calendar link works: look for *calendar sync*, *iCal*, or *subscribe* in its settings, then add the link under **Settings → Connections → Add a Training Calendar** with a name. You can connect several, and if two of them list the same session, it shows and counts once. Would rather stay offline? **Import a `.ics` file** instead.

Treat the link like a password: anyone holding it can read your training calendar.

### TrainingPeaks

TrainingPeaks has a link like this too, but **planned workouts come through it only for its paid Premium accounts**. A Basic account's link sends a "you need Premium" notice instead, which Steady keeps off your plan. [Intervals.icu](#intervalsicu) is free.

With Premium: on **app.trainingpeaks.com**, go to **Account Settings → Calendar Sync**, copy the whole URL, and add it with **TrainingPeaks** selected.

### What comes across

Each planned session brings its name, date, start time, duration, and TSS when your plan publishes one. From those Steady works out:

- **Type** — bike, run, swim, and rows map to cardio; gym and lifting to strength; yoga and mobility work to mobility. Type is what decides whether you need carbs *during* the session or only around it.
- **Intensity** — from TSS per hour where it exists (100 TSS is an hour at threshold, by definition), and from the coach's own vocabulary otherwise: *recovery* and *z2* read as easy, *threshold* and *vo2* read as hard. *Intervals* alone says nothing either way.

Rest days are skipped.

Each upcoming session also becomes a workout under **Workouts → All Workouts**, with its length, type, and your coach's notes, ready to log. Sessions that share a name share one workout. For strength sessions, lines in the notes such as *Back Squat 3x8 @ 185 lb* become exercises. Edit one and it's yours: syncing won't change or remove it.

**How long a workout is** comes from the workout itself where it says: a stated duration, its steps added up (repeats included), or words such as "3 min run / 1.5 min walk for 30 min". After that, the length or the start and end time on the calendar. When nothing says, the Day Plan shows **Length not given** and marks the number as a guess. Run and walk workouts are counted at what running and walking each burn.

### How it syncs

Steady refreshes at most once an hour while you're using it, plus whenever you tap **Sync** or pull down to refresh on the dashboard or Day Plan. It only reads; nothing you log is sent through a calendar link.

When it syncs again, moved sessions are updated and deleted ones are removed. **Anything you've changed yourself stays**: move a workout or edit its time, name, length, type, effort, or notes, and only the rest keeps following the calendar. If the calendar later moves a workout you moved, yours stays and the Day Plan says which day the calendar has. **Use the calendar's version**, in the workout's menu, takes your changes back. Sessions you added by hand stay as they are. A calendar link usually covers only the last few days and the next couple of weeks, so sessions that have scrolled off the back of it stay in your history. Disconnecting a calendar removes its upcoming sessions and keeps the past ones.

An imported plan **overrides your weekly workout days** for any day it covers, so the two can't double-count.

## History from other apps

**Settings → Privacy & Data → Import from Another App** reads files exported from:

| App | What comes in | Where to get the file |
|---|---|---|
| **Strong** | Workouts, with sets, reps, and weights | Settings → Export Strong Data |
| **Hevy** | The same, with supersets and set types | Profile → Settings → Export & Import Data |
| **MyFitnessPal** | Food by meal, exercise, and weigh-ins | Its export page emails a ZIP. This needs MyFitnessPal Premium. Tap the ZIP in Files to open it, then choose the files inside |

Steady shows what it found before adding anything. If a file doesn't say whether weights are pounds or kilograms, it asks. Anything already in your log is left alone and not added twice. You can undo an import until you leave the page.

The files are read on your phone and aren't sent anywhere.

## Weather

*Athlete mode.* Steady scales your fluid and sodium targets to the heat and humidity.

It uses **Apple's WeatherKit**, which gets an approximate location. Steady doesn't store it.

Steady asks for location only when you switch weather on, and only while the app is open. You can turn it off and type the temperature and humidity yourself.

## Apple Health

**Steady writes** the weight, water, nutrition, and workouts you log, so the rest of your Health ecosystem stays current. Nutrition is calories, protein, carbs, fat, saturated fat, fiber, sugar, cholesterol, sodium, potassium, calcium, and iron. Nutrients your foods don't list are left out.

**Steady reads** workouts, steps, sleep, body-weight entries, resting heart rate, heart rate variability, and, to fill in setup, your height, birth date, and sex. A **Garmin**, an **Apple Watch**, a **Withings scale**, or anything else that syncs into Apple Health shows up in Steady too.

Choose what to share in **iOS Settings → Privacy & Security → Health → Steady**. [Your data & privacy](your-data.md#apple-health) says when Health data leaves your phone.

### Workout import

Any workout written to Health imports into your day log, such as Apple Watch sessions, Garmin activities, and Strava rides.

Each one imports once, gets one of Steady's workout categories, and counts toward your minutes and your streak.

**Planned sessions check themselves off.** When an imported workout matches what your training plan had for that day (the same sport, at least half the planned length), that session is marked done, and the day switches to what you actually did: the real start time, length, calories, distance, and heart rate in place of the planned numbers. If you'd already checked it off, or both Garmin and Strava sent it, it still counts once. Delete an imported workout and it stays deleted. New workouts and weigh-ins come in as soon as Health has them, and Steady looks again whenever you open it or pull down to refresh on the dashboard or Day Plan.

### Your watch

Setup asks which watch you wear, and **Settings → Devices** changes it. Every watch reaches Steady through Apple Health; the choice decides what a refresh offers.

| Watch | How its data arrives |
|---|---|
| **Apple Watch** | By itself |
| **Garmin** | When Garmin Connect runs. A refresh offers **Sync Garmin**, which opens it |
| **Samsung Galaxy Watch** | Through Samsung Health, and only for watches Samsung supports on iPhone: up to Galaxy Watch3 and Active2. Newer ones need an Android phone. It may send little more than steps |
| **Another watch** | If its app can share with Apple Health |

If you set up Steady before it asked, it's set to Garmin, and the offer appears only if a Garmin has sent something.

### Strava and Garmin

Turn on Apple Health in **Settings → Connections**, then turn on sharing to Apple Health inside Strava or Garmin Connect. Steady shows the steps for each, under **Connections** and **Devices**, and lists what arrived in the last two weeks, which app it came from, and whether it was counted.

Strava only sends Health the activities recorded in Strava itself. A ride that reached Strava from a Garmin or Zwift has to come from that app, so connect it to Health directly.

**Garmin decides when it sends.** iOS doesn't let one app make another sync, so Steady can't force it. If a workout is late, tap **Sync Garmin** after a refresh (or **Open Garmin Connect to Sync** in Devices), let Garmin Connect finish, and come back: Steady reads what arrived.

### Maps and heart rate

Tap a recorded workout on the Day Plan or in the day's log for its route on a map, heart rate, elevation, and mile splits. How much you see depends on what the recording app shares with Health. Apple Watch includes the route. Garmin Connect may leave it out, and [Intervals.icu](#intervalsicu) can fill it in. Each recorded workout with a route also shows its shape beside its name. Steady reads these when you open them and doesn't keep a copy.

### Sleep and recovery

Sleep from Health shows on the dashboard and at the top of the Day Plan, against the nightly goal you set. The Day Plan ends with when to be in bed for a full night before the next day's first meal or session, and that works without a watch too. With nothing planned, it goes by when Health says you usually get up. If you've slept less than your goal this week, it's up to 45 minutes earlier. Steady can [remind you](#notifications) before it.

In athlete mode, resting heart rate and heart rate variability sit beside it, each against your own average for the past month. Steady points out a reading that's off your usual, but doesn't change your plan.

## Widgets

**Home screen** — small, medium, and large, plus Protein and Groceries widgets. **Lock screen** — circular, rectangular, and inline.

In **Settings → Appearance → Widgets** you pick what each size shows (calories, protein, water, carbs, workout, weight, sleep, or what's up next on the Day Plan) and which buttons it has, with a live preview. Leave *Match my daily goals* on and they follow the goals you track.

Widgets follow your accent palette and light or dark setting, and **Add water** logs without opening Steady.

iOS decides when widgets refresh. Opening the app updates them. If a widget goes stale or blank, remove it and add it back.

## Siri shortcuts

Four built in:

- *"Log water in Steady"*
- *"Log a meal in Steady"* — speak the meal, it gets itemized, and the totals are read back to you
- *"What's next in Steady?"* — the next meal or workout on your Day Plan
- *"Open today in Steady"*

The meal shortcut works like [Describe Your Meal](ai-features.md#described-meals): with Gemini, on the phone if you've chosen that, and without AI if you've turned it off.

## Live Activity

Optional, off by default. Turn it on in **Settings → Appearance** and your remaining calories, protein, and water live on the **Lock Screen and Dynamic Island**.

It refreshes when the app runs.

The [rest timer](workouts-and-fueling.md#logging-sets) has its own, which starts and ends with each rest.

## Notifications

These are all local, scheduled on your phone. Messages from [friends](friends.md) arrive through Apple's push service, encrypted.

| Notification | When |
|---|---|
| **Morning weigh-in** | A time you pick |
| **Hydration nudges** | Through the day, with a *log water* action right in the notification |
| **Workout reminders** | Before each session on your Day Plan, imported ones included; skipped ones stay quiet |
| **Bedtime** | 30 minutes before the bedtime above, or whatever you pick |
| **Streak at risk** | At an evening time you pick, if the day doesn't count toward your streak yet. It lists your own goals that are still open and how much is left, such as 40 g of protein or a progress photo |
| **Rest over** | When your rest between sets ends, if you've left the app |
| **Supplements** | On your daily or weekly schedule |

Reminders leave Notification Center once they're done: the weigh-in after you log your weight, water after you log some, a supplement after you check it off, and a workout after you finish or skip it.

The rest timer is set under **Training & Health**, and the others are individually switchable in **Settings → Notifications**.

## Calendar sync

**Settings → Connections → Show my plan in Calendar** keeps your plan in a calendar of its own, called **Steady**: the next three weeks of workouts and, if you like, a week of meals. It follows the Day Plan, so a session you move or skip moves or disappears there too.

iOS asks for full calendar access, because an app can't update its own events without it. Steady only reads and changes the calendar it made. Turning it off removes that calendar.

{.next}
Next: [Your data & privacy →](your-data.md)

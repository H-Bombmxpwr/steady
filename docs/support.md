---
title: Support & FAQ
summary: Common questions, troubleshooting, and how to send feedback.
---

# Support & FAQ

**Email:** [hunter.baisden@gmail.com](mailto:hunter.baisden@gmail.com)

If you're on the TestFlight beta, the fastest route is the TestFlight app itself — or take a screenshot, tap **Share → TestFlight**, and annotate what went wrong. That sends the screenshot along with your device model and iOS version, which usually saves a round trip.

## Getting started

**Do I need an account?**
No. There's no sign-up, no login, and no server. Open the app and start logging.

**Does it cost anything?**
No. There's no subscription and no ads.

**Is my data backed up anywhere?**
Not to a server of ours. Your log is included in your normal iPhone iCloud or Finder backup. You can also make a backup file, or have Steady save an encrypted one every day to a folder you choose. See [Backup and restore](your-data.md#backup-and-restore).

**I forgot my backup password.**
It can't be reset, and the file can't be opened without it. If Steady is still on your phone, make a new backup with a new password.

**Can I use kilograms, litres, or kilometres?**
Yes: **Settings → Goals & Targets → Units**.

**Can I use it on iPad?**
Not currently. Steady is iPhone-only, requiring iOS 18 or later.

## Food

**Describing or photographing a meal isn't working.**
These are optional [AI features](ai-features.md), and you can log the meal by search, barcode, or hand instead. To fix them:
Check **Settings → Food → AI & Estimates**. If you've pasted your own key, make sure it copied cleanly — a trailing space or a partial paste is the usual culprit. If you'd rather not use your own key, clear the field and the built-in one takes over.

**Estimates feel slow.**
Turn off *Higher accuracy* in **Settings → Food → AI & Estimates**. The default lighter model answers in about a second. The built-in key's limits are shared by everyone using Steady; with your own key, only your requests count.

**A described meal matched the wrong food.**
Tap the item to change it, or tap **Estimate with Gemini Instead** if you're happy to send the text to Google.

**The calories look wrong.**
Usually portion size. Tap the item and check its assumption — it'll say something like "assumed 2 cups, ~250 g." Edit the portion and every number rescales. Also check the grounding badge: *Best guess* deserves more scrutiny than *Looked up*.

The [adaptive budget](calorie-budget.md) compares what you log with your weight trend, so small errors in the same direction even out.

**A recipe link didn't work.**
Recipe websites and YouTube work best. For Instagram and TikTok, Steady reads the caption a public post shows in its link preview, which is sometimes missing or cut short. Copy the caption, or the pinned comment if the recipe is there, and paste it in; the link is kept.

**Steady isn't in the share sheet.**
Open Steady once after installing. Then tap **Share**, scroll the row of apps to the end, tap **More**, and add **Steady**. You can [pin it to the front](meal-planning.md#sharing-a-recipe-to-steady).

**A barcode won't scan.**
Steady only reads inside the crosshair frame, so line the barcode up within it. If the product isn't in Open Food Facts or USDA's list, [photograph its label](food-logging.md) — and consider adding it to Open Food Facts, which is a community database.

## Health and devices

**My steps or weigh-ins aren't showing up.**
Look at **Settings → Connections** first: it lists what arrived and from which app. Then check **iOS Settings → Privacy & Security → Health → Steady** and confirm the categories you want are switched on. It's easy to tap through that permission screen too quickly on first launch.

**My Garmin/Fitbit/Withings data isn't appearing.**
Steady reads these through Apple Health. Confirm your device's own app is syncing into Apple Health first — once it's in Health, Steady picks it up. Garmin sends new data when Garmin Connect runs, so open that app if something is late. Check that **Settings → Devices** has the right watch.

**My training calendar says I need TrainingPeaks Premium.**
TrainingPeaks only sends planned workouts through its calendar link for Premium accounts. Steady keeps that notice off your plan. [Intervals.icu](integrations.md#intervalsicu) is a free way to bring one in. If you have a link from a Premium account, use **Settings → Connections → TrainingPeaks → Replace the link**.

**A workout has no map.**
The app that recorded it didn't share the route with Apple Health. Connecting [Intervals.icu](integrations.md#intervalsicu) can fill it in, except for workouts that reached it from Strava.

**A workout I planned in Steady isn't on my Garmin.**
It goes by way of [Intervals.icu](integrations.md#sending-workouts-to-a-garmin). Check that **Send my workouts** is on in Steady, that **Upload planned workouts** is on in Intervals.icu's settings, and that it's within the next seven days. Then sync the watch.

**My workouts import twice.**
Steady merges copies of the same workout when it opens, going by when they happened. Open Steady once and check again. If there are still two, please report it, and say which apps recorded the workout.

## Widgets and notifications

**The widget is blank or out of date.**
Widgets refresh on a schedule iOS controls. Opening the app forces an update. If it stays blank, remove the widget and add it back. To change what a widget shows, go to **Settings → Appearance → Widgets**.

**I'm not getting notifications.**
Check **iOS Settings → Notifications → Steady** is allowed, then **Settings → Notifications** inside Steady for the individual toggles.

**Live Activity isn't showing.**
It's off by default — turn it on in **Settings → Appearance**. It refreshes when the app runs.

**Notifications still show the old app icon.**
After you change the icon, iOS keeps the old one on notifications for a while. Restarting your iPhone updates it.

**The rest timer doesn't show on the Lock Screen.**
Check that **Live Activities** is on under **iOS Settings → Apps → Steady**.

## Progress and streaks

**I missed a day — is my streak gone?**
You can fill it in: open the Calendar tab, tap the day you missed, and log something.

**My weight went up but I stuck to my budget.**
Usually water. Sodium, carbohydrates, hormones, and hydration move the scale several pounds in either direction, independent of fat. The smoothed trend line is less affected by this than single weigh-ins.

**The scale hasn't moved in two weeks.**
Check the trend line, and your measurements; weight can hold flat while your shape changes. If the trend is flat over 2–3 weeks and you're logging consistently, the adaptive budget will already be adjusting your burn rate. You can also lower your target pace in Settings.

## Privacy

**What leaves my phone?**
Your log stays on your phone. Some features contact an outside service and send only what they need: barcodes and food searches to Open Food Facts and USDA; food photos, recipe links, meal text, or food names to Google if you use the [optional AI features](ai-features.md) that need it; exercise photos when you open an exercise; and, if you turn on Friends, your Friends profile in your own iCloud. Never your progress photos, cycle log, or precise location. Your weight goes only to your own Intervals.icu account, and only if you turn that on. The full list, feature by feature, is on [Your data & privacy](your-data.md); the legal version is the [privacy policy](privacy-policy.md).

**Can anyone see my progress photos?**
They're stored inside the app, behind Face ID, and aren't in your Photos library unless you export one.

**How do I delete everything?**
Use **Erase All Data** in Settings, or delete the app. Turn Friends off first if you use it, and delete any backups you saved elsewhere.

## Reporting a bug

Useful bug reports usually have three things: what you did, what you expected, and what happened instead. A screenshot beats a description. If it involves specific data — a meal that estimated strangely, a workout that imported wrong — say which one.

Send it via TestFlight feedback or to [hunter.baisden@gmail.com](mailto:hunter.baisden@gmail.com).

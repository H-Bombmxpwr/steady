---
title: Your data & privacy
summary: Where everything you log lives, exactly what leaves your phone and when, and how to back up or erase it.
---

# Your data & privacy

{.lede}
Where everything you log lives, exactly what leaves your phone and when, how your most personal data is protected, and how to back it up or erase it.

## The short version

- **Everything you log stays on your iPhone.** There is no Steady account and no Steady server — nothing to sign in to, nothing to breach.
- **No analytics, no advertising, no tracking.** No analytics or ad SDKs, and no crash reporter phoning home.
- **A few features talk to outside services, only when you use them** — every one is listed below, with exactly what it sends.
- **Your weight, progress photos, Health data, and cycle log never leave your phone.**

## Where it lives

Everything — weight, food, water, workouts, sets, fasting, supplements, notes, sleep goal, photos, and settings — is stored in a **private container on your iPhone** that only Steady and its widgets can read. That's how the widgets show live numbers without a server.

It's included in your **normal iPhone backup** (iCloud or Finder) if you have that turned on, under Apple's control and Apple's privacy terms. It is *not* synced to iCloud by Steady itself — the only thing Steady puts in iCloud is the small, opt-in [Friends](#friends-and-icloud) profile.

## What leaves your phone, and when

| Feature | What's sent | To whom | When |
|---|---|---|---|
| AI food logging | The meal text, food photo, or recipe link you send; for reviews and coaching, food names and totals for the days reviewed; bare blood-work numbers if you've enabled them | Google (Gemini) | Only when you tap an AI feature |
| Meal ideas near you | A neighbourhood name such as "Ballard, Seattle" — never coordinates | Google (Gemini) | Only when you ask for ideas nearby |
| Barcode scan | The barcode number | Open Food Facts | When you scan |
| Food search | The words you search for | Open Food Facts | When you search the food database |
| Exercise photos | A request for that exercise's photo, like any web image | GitHub (free-exercise-db) | The first time you open an exercise; cached after |
| TrainingPeaks | A request to your private calendar link — nothing you log is uploaded | TrainingPeaks | When you sync, at most hourly |
| Weather | A coarse (kilometre-level) location | Apple WeatherKit | Athlete mode, if weather-aware fueling is on |
| Friends | Your Friends profile and messages — [details below](#friends-and-icloud) | Your iCloud (Apple CloudKit) | Only if you turn Friends on |
| Exports | Whatever you export | Wherever you send it | Only when you export |

**AI requests** go straight from your phone to Google. Steady's AI works out of the box with a built-in key; if you add your own free key in **Settings → AI & Estimates**, requests go under your own Google account instead. Either way nothing passes through a Steady server, and Google's handling is governed by the [Google APIs Terms](https://developers.google.com/terms) and [Privacy Policy](https://policies.google.com/privacy). More in [AI features](ai-features.md).

**Never sent anywhere, by any feature:** your weight or weight history, progress photos, Apple Health data (steps, sleep, workouts), your precise location, your cycle log, or any identifier tied to you.

## Apple Health

With your permission, Steady **reads** steps, sleep, weigh-ins, and workouts with their calories, distance, and heart rate (including from Apple Watch and Garmin), and **writes** the weight, water, nutrition, and workouts you log. All of it happens on your phone. Health data is never sent to Steady, never used for advertising, and never shared — not even with friends. Revoke access any time in the Health app under **Sources**.

## Friends and iCloud

Friends is off until you turn it on. When it's on:

**Stored in your own iCloud** (Apple CloudKit), shared read-only with people who accept your invite:

- the name and optional photo you chose,
- today's progress on the goals you track, as **percentages** (you can hide this),
- your streak (you can hide this),
- five weeks of daily scores, for the leaderboard and challenges.

**Workout challenges are the one exception to "percentages only".** While you're in one, and for a week after it ends, the people in it see exactly the numbers it compares — daily workout minutes, workout count, and weight × reps for the totals challenges, or only your heaviest sets of the chosen exercise for a lift PR. Nothing else.

**Cheers, nudges, and challenge invites** are stored in the app's iCloud public database, addressed to an anonymous iCloud identifier, so they can arrive as notifications. Only messages from your friends are ever shown to you.

**Never shared with friends:** calories, food, amounts, body weight, measurements, photos, Health data, or your cycle log.

**To stop sharing:** *Remove friend* ends sharing both ways with one person. **Friends → settings → Turn off Friends** deletes your profile from iCloud and ends all sharing at once. Do this *before* deleting the app — deleting Steady doesn't reach into iCloud, so a profile you leave on stays there until you turn Friends off (or delete Steady's data under **Settings → [your name] → iCloud → Manage Account Storage**).

## Progress photos

Photos you take in Steady are stored **inside the app's own container** — not your Photos library. They don't appear in your camera roll, don't sync to iCloud Photos, and aren't visible to any other app. One only leaves if you export it.

**Face ID protects them.** With photo privacy on (recommended, and offered during setup), the gallery needs Face ID. An optional **backup PIN** covers when Face ID fails — stored as a salted hash in the iOS Keychain, never as the PIN itself. The lock is on the gallery, not the whole app, so logging lunch never needs a Face ID prompt.

**Compare** puts any two photos side by side, and **Timelapse** builds a video from your photos **entirely on your phone** — no upload, no processing service.

**The app-switcher cover** shows a branded Steady screen instead of whatever you were looking at.

## Cycle tracking

Held to a stricter standard than everything else: stored **only on your phone**, never sent anywhere by any feature, **not written to Apple Health**, never included in anything sent for an AI estimate, and **locked behind Face ID** — it re-locks every time you leave the app.

## Backup and export

**Settings → Backup / Export** gives you a **single file with everything, photos included**. iOS hands you the share sheet and you choose where it goes. Once it leaves the app it's governed by wherever you sent it — treat it like what it is, a complete copy of your health log. AirDrop to your own Mac is a good habit; email is a worse one.

Your data survives app updates, because it lives in the app's container rather than the app itself.

## Erasing everything

- **Erase from Settings** wipes your log and leaves the app installed.
- **Delete the app** removes the container and everything in it.

Either way it's gone from your phone, and there's no server copy for anyone to recover. If you use Friends, turn it off first so your iCloud profile goes too — see [above](#friends-and-icloud).

The full legal version is the [privacy policy](privacy-policy.md).

{.next}
Next: [Support & FAQ →](support.md)

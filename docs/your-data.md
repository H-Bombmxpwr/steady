---
title: Your data & privacy
summary: Where everything you log lives, exactly what leaves your phone and when, and how to back up or erase it.
---

# Your data & privacy

{.lede}
Where everything you log lives, exactly what leaves your phone and when, how your most personal data is protected, and how to back it up or erase it.

## The short version

- **Everything you log stays on your iPhone.** There is no Steady account and no Steady server.
- **No analytics, no advertising, no tracking.** No analytics or ad SDKs, and no third-party crash reporter.
- **Some features talk to outside services** — every one is listed below, with what it sends and when. The AI ones are optional.
- **Your progress photos and cycle log are never sent anywhere.** Neither is your weight, unless you connect Intervals.icu and turn on sending it. The only other Health numbers that leave are the daily totals in a challenge with friends, and the time and distance of workouts a coach you accepted has set. A backup holds everything, and goes only where you save it.

## Where it lives

Everything — weight, food, water, workouts, sets, fasting, supplements, notes, sleep goal, photos, and settings — is stored in a **private container on your iPhone** that only Steady and its widgets can read. That's how the widgets show live numbers without a server.

It's included in your **normal iPhone backup** (iCloud or Finder) if you have that turned on, under Apple's control and Apple's privacy terms. Steady doesn't sync your log to iCloud. It puts something there only if you turn on [Friends](#friends-and-icloud), or choose an iCloud Drive folder for your [backups](#backup-and-restore).

## What leaves your phone, and when

| Feature | What's sent | To whom | When |
|---|---|---|---|
| Barcode scan | The barcode number | Open Food Facts, then USDA if it isn't there | When you scan |
| Nutrition label photo | Nothing; it's read on your phone | Nowhere | – |
| Food search | The words you search for | Open Food Facts, USDA | When you search the food database |
| Describe Your Meal, worked out on the phone | The names of the foods in it that aren't in your log; not the text you typed | Open Food Facts, USDA | When you tap Build My Meal |
| AI estimates and recipes *(optional)* | The meal text, food photo, food name, or recipe | Google (Gemini) | When you ask for one, and when a database food has no protein value. A meal you describe goes only if your phone [can't do it itself](ai-features.md#described-meals) or you ask for Gemini |
| AI meal ideas and plans *(optional)* | Meal targets, food preferences, and recipes you've planned, saved, or rated; for Eat out, an area name such as "Ballard, Seattle" (never coordinates) and foods logged today | Google (Gemini) | When you open or refresh ideas, or tap Plan with AI |
| AI reviews *(optional)* | Your targets, and food names and totals for the days reviewed | Google (Gemini) | When you ask for one |
| AI price estimates *(optional)* | Store names and items to buy | Google (Gemini) | When you tap Estimate prices |
| Exercise photos | A request for that exercise's photo, like any web image | GitHub (free-exercise-db) | The first time you open an exercise; cached after |
| Recipe ideas | A request for the recipe's page or picture, like any web visit | The recipe's own site | When you browse, refresh, or pick an idea |
| Training calendars | A request to your private calendar link — nothing you log is uploaded | The app that issued the link | When you sync, at most hourly |
| Intervals.icu | Requests for your own plan, activities, and recovery; only if you turn them on, the next week of workouts you planned, and each day's calories, carbs, protein, fat, water, and weight | Intervals.icu | Only if you connect it: at most hourly, on refresh, and after you change your plan |
| Weather | A coarse (kilometre-level) location | Apple WeatherKit | Athlete mode, if weather-aware fueling is on |
| Workout maps | The map area being shown, like any map — not the route itself | Apple Maps | When you open a recorded workout that has a route |
| Friends | Your Friends profile and messages — [details below](#friends-and-icloud) | Your iCloud (Apple CloudKit) | Only if you turn Friends on |
| Backups and exports | Whatever you back up or export | Wherever you save or send it | When you make one, or once a day if you turn on daily backups |
| Import from another app | Nothing; the file is read on your phone | Nowhere | – |

**AI requests** can be turned off with one switch, **Settings → Food → AI & Estimates → Use AI**. They go straight from your phone to Google, using a built-in key or your own. If you turn on *Lab-aware coaching*, Eat out ideas and reviews include the values you entered. Under the terms of Google's free service, it may use what's submitted to improve its products, and people may review it. [AI features](ai-features.md) covers when each request is sent, and [AI prompts](ai-prompts.md) has the full text of all of them.

**Never sent anywhere, by any feature:** progress photos, your sleep, your precise location, or your cycle log. **Steps and recorded workouts** from Apple Health stay on your phone except for the daily totals in a challenge, finished workouts you choose to share, and what a coach you accept can see. All three are under [Friends](#friends-and-icloud). **Your weight** goes only to Intervals.icu, and only if you turn on *Send food, water and weight*; that includes weigh-ins that came from Apple Health.

**What Intervals.icu sends back** (fitness, activities, sleep, and recovery) is kept on your phone, isn't used in AI requests, and is removed when you disconnect, apart from workouts and weigh-ins already in your log.

## Apple Health

With your permission, Steady **reads** steps, sleep, resting heart rate, heart rate variability, weigh-ins, and workouts with their calories, distance, heart rate, and route maps (including from Apple Watch and Garmin), and during setup your height, birth date, and sex, and **writes** the weight, water, nutrition, and workouts you log. Health data is never sent to us and never used for advertising. It leaves your phone in four ways, all up to you: a weigh-in going to your own Intervals.icu account, if you turn that on; the daily totals in a workout, steps, or miles challenge; the name, type, length, and distance of workouts, if you share finished ones or accept a coach; and any backup you save somewhere else. Revoke access any time in the Health app under **Sources**.

## Friends and iCloud

Friends is off until you turn it on. When it's on:

**Stored in your own iCloud** (Apple CloudKit), shared read-only with people who accept your invite:

- the name and optional photo you chose,
- today's progress on the goals you track, as **percentages** (you can hide this),
- your streak (you can hide this),
- five weeks of daily scores, for the leaderboard and challenges,
- anything you post, comment, or react to in the feed.

**Posts** are seen by all your friends, and stay for 90 days or until you delete them. A photo is redrawn first, which removes where and when it was taken. Your progress photos are never offered.

**Finished workouts** are shared only if you turn that on, and only from then on: each one's name, type, and length.

**A coach** sees nothing until you accept their offer. Then they see your training calendar, from four weeks back to six weeks ahead: each workout's name, type, time, and length, whether it was done, and your rest days. For workouts they set, they also see sets, reps, weights, time, distance, and how hard it felt if you say. This is encrypted so only the two of you can read it. It ends when either of you ends the coaching.

**Workout challenges share numbers, not percentages.** While you're in one, and for a week after it ends, the people in it see exactly the numbers it compares — daily workout minutes, workout count, and weight × reps for the totals challenges, or only your heaviest sets of the chosen exercise for a lift PR. Nothing else.

**Steps and miles challenges ask first.** Your daily steps (from Apple Health) or miles (from recorded workouts) are shared only if you start the challenge or tap **Join**, and only for its days. A challenge that repeats keeps sharing each round until you leave it.

**Workouts and training invites you send** hold the workout's name, length, exercises, sets, and reps, or the session's name, time, and length. Your weights and notes are left out unless you include them. Steady shows them only to the friends you picked, but they're kept in the same iCloud space all your friends can read, so don't put anything private in the name. Badges are shared one at a time, when you switch them on.

**Cheers, replies, nudges, and invites** are stored in the app's iCloud public database, addressed to an anonymous iCloud identifier, so they can arrive as notifications. Only messages from your friends are ever shown to you.

**Never shared with friends:** calories, food, amounts, body weight, measurements, progress photos, sleep, heart rate, routes, or your cycle log.

**To stop sharing:** *Remove friend* ends sharing both ways with one person. **Settings → Friends → Turn off Friends** deletes your profile from iCloud and ends all sharing at once. Do this *before* deleting the app — deleting Steady doesn't reach into iCloud, so a profile you leave on stays there until you turn Friends off (or delete Steady's data under **Settings → [your name] → iCloud → Manage Account Storage**).

## Progress photos

Photos you take in Steady are stored **inside the app's own container** — not your Photos library. They don't appear in your camera roll, don't sync to iCloud Photos, and aren't visible to any other app. One only leaves if you export it.

**Face ID protects them.** With photo privacy on (recommended, and offered during setup), the gallery needs Face ID. An optional **backup PIN** covers when Face ID fails — stored as a salted hash in the iOS Keychain, never as the PIN itself. The lock is on the gallery, not the whole app, so logging lunch never needs a Face ID prompt.

**Compare** puts any two photos side by side, and **Timelapse** builds a video from your photos **entirely on your phone** — no upload, no processing service.

**The app-switcher cover** shows a branded Steady screen instead of whatever you were looking at.

## Cycle tracking

Stored on your phone, never sent anywhere by any feature, **not written to Apple Health**, never included in anything sent for an AI estimate, and **locked behind Face ID** — it re-locks every time you leave the app. A [backup](#backup-and-restore) includes it, so give yours a password.

## Backup and restore

**Settings → Privacy & Data → Backup and Restore**.

**Back up now** makes one file with everything you've logged, your photos, and your settings. You choose where to save it. It's a complete copy of your health log, cycle log included, so keep it somewhere private.

- **With a password**, the file is encrypted (ChaCha20-Poly1305, with a key made from your password by 600,000 rounds of PBKDF2). Only the date it was made and the Steady version can be read without it. Nobody can open it without the password, and that includes you: it can't be reset.
- **Without one**, anyone who has the file can read it.

**Daily backups** save an encrypted file to a folder you choose, once a day when you open Steady. They always have a password, which this phone keeps in its Keychain. The newest five are kept. If the folder syncs, as iCloud Drive does, the encrypted file goes there too.

**Restore** replaces everything in Steady on this phone with the backup. It shows when the file was made first. Close and reopen Steady to finish. On a new phone, **Restore from a Backup…** is on the first screen of setup.

Your Gemini key and your Intervals.icu sign-in aren't in a backup. Turn those on again afterwards.

**Export as JSON…** gives you your log and photos as text, to read or use in another program. It can't be restored.

App updates don't affect your log.

## Erasing everything

- **Erase All Data** in Settings wipes your log and the copies Steady kept of it, stops daily backups, and leaves the app installed. If Intervals.icu is connected, it also takes back the workouts Steady sent and signs out.
- **Delete the app** removes the container and everything in it.

Either way it's gone from your phone, and there's no server copy. Backups you saved elsewhere stay there until you delete them. If you use Friends, turn it off first so your iCloud profile goes too — see [above](#friends-and-icloud).

The full legal version is the [privacy policy](privacy-policy.md).

{.next}
Next: [Support & FAQ →](support.md)

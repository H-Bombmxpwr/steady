---
title: Your data & privacy
summary: Where your log is stored, what leaves your phone and when, and how to back it up or erase it.
---

# Your data & privacy

## The short version

- **Everything you log stays on your iPhone.** There is no sign-up. Friends, if you turn it on, goes through Steady's server, encrypted so it can't be read there.
- **No analytics, no advertising, no tracking.** No analytics or ad SDKs, and no third-party crash reporter.
- **Some features talk to outside services**, listed below. The AI ones are optional.
- **Your progress photos and cycle log are never sent anywhere.** Neither is your weight, unless you connect Intervals.icu and turn on sending it. The only other Health numbers that leave are the daily totals in a challenge with friends, and for a coach you accepted, the time and distance of workouts they set, and your sleep if you turn that on. A backup holds everything, and goes only where you save it.

## Where it lives

Everything — weight, food, water, workouts, sets, fasting, supplements, notes, sleep you type in, sleep goal, photos, and settings — is stored in a **private container on your iPhone** that only Steady and its widgets can read.

It's included in your **normal iPhone backup** (iCloud or Finder) if you have that turned on, under Apple's control and Apple's privacy terms. Steady doesn't sync your log to iCloud. It puts something there only for [friends](#friends) who haven't updated yet, or if you choose an iCloud Drive folder for your [backups](#backup-and-restore).

## What leaves your phone, and when

| Feature | What's sent | To whom | When |
|---|---|---|---|
| Barcode scan | The barcode number | Open Food Facts, then USDA if it isn't there | When you scan |
| Nutrition label photo | Nothing; it's read on your phone | Nowhere | – |
| Food search | The words you search for | Open Food Facts, USDA | When you search the food database |
| Describe Your Meal, worked out on the phone (if you turn that on, or Gemini can't answer) | The names of the foods in it that aren't in your log; not the text you typed | Open Food Facts, USDA | When you tap Build My Meal |
| AI estimates and recipes *(optional)* | The meal text, food photo, food name, or recipe | Google (Gemini) | When you ask for one, and when a database food has no protein value. A meal you describe goes unless you [keep it on your phone](ai-features.md#described-meals) |
| AI meal ideas and plans *(optional)* | Meal targets, food preferences, and recipes you've planned, saved, or rated; for Eat out, an area name such as "Ballard, Seattle" (never coordinates) and foods logged today | Google (Gemini) | When you open or refresh ideas, or tap Plan with AI |
| AI reviews *(optional)* | Your targets, and food names and totals for the days reviewed | Google (Gemini) | When you ask for one |
| The shared AI key *(optional)* | A request for the key, with nothing about you or what you're asking | Steady's server | About once a day, when you use an AI feature without a key of your own |
| AI price estimates *(optional)* | Store names and items to buy | Google (Gemini) | When you tap Estimate prices |
| Exercise photos | A request for that exercise's photo, like any web image | GitHub (free-exercise-db) | The first time you open an exercise; cached after |
| Discover | A request for the list everyone gets, with nothing about you | Steady's server | When you open Discover |
| Discover's pictures and videos | A request for the picture or video, like any web visit | The recipe's own site; YouTube for videos | As you scroll |
| Recipe links | A request for the recipe's page, like any web visit | The recipe's own site, or Instagram, TikTok, or Facebook for a post | When you save a dish, and when you import or share a link |
| Your restaurants' menus *(optional)* | The restaurant's name and town, the meal's target, and your food preferences; never blood results | Google (Gemini) | When you tap to look one up |
| Training calendars | A request to your private calendar link — nothing you log is uploaded | The app that issued the link | When you sync, at most hourly |
| Intervals.icu | Requests for your own plan, activities, and recovery; only if you turn them on, the next week of workouts you planned, and each day's calories, carbs, protein, fat, water, and weight | Intervals.icu | Only if you connect it: at most hourly, on refresh, and after you change your plan |
| Weather | A coarse (kilometre-level) location | Apple WeatherKit | Athlete mode, if weather-aware fueling is on |
| Workout maps | The map area being shown, like any map — not the route itself | Apple Maps | When you open a recorded workout that has a route |
| Friends | Your Friends profile and messages, encrypted — [details below](#friends) | Steady's server, which can't read them; your iCloud for friends who haven't updated | Only if you turn Friends on |
| Backups and exports | Whatever you back up or export | Wherever you save or send it | When you make one, or once a day if you turn on daily backups |
| Import from another app | Nothing; the file is read on your phone | Nowhere | – |

**AI requests** can be turned off in **Settings → Food → AI & Estimates → Use AI**. They go straight from your phone to Google, using your own key or a shared one. The shared key comes from Steady's server, which never sees the requests themselves. If you turn on *Lab-aware coaching*, Eat out ideas and reviews include the values you entered. Under the terms of Google's free service, it may use what's submitted to improve its products, and people may review it. [AI features](ai-features.md) covers when each request is sent, and [AI prompts](ai-prompts.md) has the full text of all of them.

**Not sent by any feature:** progress photos, your precise location, or your cycle log. Your **sleep** goes only to a coach, if you turn that on. **Steps and recorded workouts** from Apple Health stay on your phone except for the daily totals in a challenge, finished workouts you choose to share, and what a coach you accept can see. All three are under [Friends](#friends). **Your weight** goes only to Intervals.icu, and only if you turn on *Send food, water and weight*; that includes weigh-ins that came from Apple Health.

**What Intervals.icu sends back** (fitness, activities, sleep, and recovery) is kept on your phone, isn't used in AI requests, and is removed when you disconnect, apart from workouts and weigh-ins already in your log, and nights your sleep goal has already counted. Turning that goal off removes those nights.

## Apple Health

With your permission, Steady **reads** steps, sleep, resting heart rate, heart rate variability, weigh-ins, and workouts with their calories, distance, heart rate, and route maps (including from Apple Watch and Garmin), and during setup your height, birth date, and sex, and **writes** the weight, water, nutrition, and workouts you log. Health data isn't sent to us or used for advertising. It leaves your phone in four ways, all up to you: a weigh-in going to your own Intervals.icu account, if you turn that on; the daily totals in a workout, steps, or miles challenge; the name, type, length, and distance of workouts, if you share finished ones or accept a coach, and your sleep if you turn that on for them; and any backup you save somewhere else. Revoke access any time in the Health app under **Sources**.

## Friends

Friends is off until you turn it on. When it's on:

**Kept on Steady's server, encrypted** so that only people you accept as friends can open it, not the server:

- the name and optional photo you chose,
- today's progress on the goals you track, as **percentages** (you can hide this),
- your streak (you can hide this),
- five weeks of daily scores, for the leaderboard and challenges,
- anything you post, comment, or react to in the feed.

**Posts** are seen by all your friends, and stay for 90 days or until you delete them. A photo is redrawn first, which removes where and when it was taken. Your progress photos are never offered.

**Finished workouts** are shared only if you turn that on, and only from then on: each one's name, type, and length.

**A coach** sees nothing until you accept their offer. Then they see your training calendar, from four weeks back to six weeks ahead: each workout's name, type, time, and length, whether it was done, and your rest days. For workouts they set, they also see sets, reps, weights, time, distance, and how hard it felt if you say. Planned meals, food eaten, and sleep are three more switches, all off until you turn them on. This is encrypted so only the two of you can read it. It ends when either of you ends the coaching.

**Workout challenges share numbers.** While you're in one, and for a week after it ends, the people in it see the numbers it compares — daily workout minutes, workout count, and weight × reps for the totals challenges, or only your heaviest sets of the chosen exercise for a lift PR.

**Steps and miles challenges ask first.** Your daily steps (from Apple Health) or miles (from recorded workouts) are shared only if you start the challenge or tap **Join**, and only for its days. A challenge that repeats keeps sharing each round until you leave it.

**Workouts and training invites you send** hold the workout's name, length, exercises, sets, and reps, or the session's name, time, and length. Your weights and notes are left out unless you include them. Only the friends you picked can open them. While some friends are still on iCloud, a copy is also kept there, where all of those friends could read it. Badges are shared only when you switch them on, one at a time or all new ones. Some carry a count, like recipes saved or weight lifted in the gym.

**Messages, photos, and nudges** are kept for 90 days, on the server and on your phone, then deleted. Older messages that came through iCloud stay on your phone until you turn Friends off.

**Never shared with friends:** calories, food, amounts, body weight, measurements, progress photos, sleep, heart rate, routes, or your cycle log. A coach is the one exception, for food and sleep, and only if you turn those on.

**What the server can see:** that you have an account, who your friends and groups are, and when and how often you send something, but not what. The [privacy policy](privacy-policy.md#friends) has the full list.

**To stop sharing:** *Remove friend* ends sharing both ways with one person. **Settings → Friends → Turn off Friends** deletes your account and everything you shared from the server, and your old profile from iCloud. Do this *before* deleting the app: deleting Steady alone doesn't.

## Progress photos

Photos you take in Steady are stored **inside the app's own container** — not your Photos library. They don't appear in your camera roll, don't sync to iCloud Photos, and aren't visible to any other app. One only leaves if you export it.

**Face ID protects them.** With photo privacy on (recommended, and offered during setup), the gallery needs Face ID. An optional **backup PIN** covers when Face ID fails. It's stored as a salted hash in the iOS Keychain. The lock covers the gallery and not the rest of the app.

**Compare** puts any two photos side by side, and **Timelapse** builds a video from your photos **entirely on your phone** — no upload, no processing service.

**The app-switcher cover** shows a branded Steady screen instead of whatever you were looking at.

## Cycle tracking

Stored on your phone and **locked behind Face ID**, which locks again when you leave the app. It isn't sent to Apple Health or in AI requests. A [backup](#backup-and-restore) includes it, so give yours a password.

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

Either way it's gone from your phone. Your log was never on a server. Backups you saved elsewhere stay there until you delete them. If you use Friends, turn it off first so what you shared goes too — see [above](#friends).

The full legal version is the [privacy policy](privacy-policy.md).

Questions: [support@hxr.life](mailto:support@hxr.life).

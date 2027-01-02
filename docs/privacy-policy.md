---
title: Privacy policy
summary: What Steady stores, what leaves your phone, and when.
---

# Privacy Policy — Steady

**Effective 31 December 2026**

Steady ("the app") is a personal health and fitness tracker for iPhone. Your log is stored on your device. The optional Friends feature uses a server of ours, which can't read what you share.

---

## The short version

- **Your log stays on your device.** The only thing that uses a server of ours is Friends, if you turn it on, and what you share there is encrypted so that we can't read it.
- **No sign-up, no analytics, no advertising, no tracking**, and no third-party analytics or ad SDKs are embedded in the app.
- A handful of features talk to outside services, and **only when you use them** — see [Optional network features](#optional-network-features).
- Friends is opt-in and **end-to-end encrypted**. See [Friends](#friends).
- Your Health data is never used for advertising and is never sold. It leaves your phone only if you choose to send your weight to your own Intervals.icu account, start or join a workout, steps, or miles challenge with friends, share finished workouts, accept a friend as your coach, or save a backup somewhere else.
- **Cycle tracking is never sent anywhere** — not to us, not to Apple Health, not to any AI feature. The one way it leaves your device is inside a backup you make. See [Cycle tracking](#cycle-tracking).

---

## What the app stores, and where

Everything you log — weight, food, water, workouts, fasting windows, supplements, notes, progress photos, and settings — is written to a private container on your device (an iOS App Group shared between the app and its widgets). It is included in your device's normal iCloud or Finder backup if you have that turned on, under Apple's control and Apple's privacy terms, not ours.

**Progress photos** are stored inside that private container and are protected by Face ID. They are not written to your Photos library unless you explicitly export one.

**Your Intervals.icu sign-in**, if you connect it, is stored in the iOS Keychain on this device and sent only to Intervals.icu.

**Your Gemini API key**, if you choose to add one, is stored in the app's own preferences on the device and is sent only to Google, only as the authentication header for your own requests.

To delete everything, use **Erase All Data** in Settings or delete the app. Turn Friends off first if you use it: that deletes what our server holds. Backups you saved elsewhere stay there until you remove them.

---

## Friends

Friends is off until you turn it on. It uses a server we run at steady.hxr.life, hosted by Railway in the United States.

**What we can't read.** Your name, photo, messages, pictures, posts, goals, streak, workouts, and anything you share with a coach are encrypted on your phone. Only the people you share them with hold the keys.

**What the server holds.** A random ID and public keys for you and each of your phones, whether each is an iPhone or Android, your list of friends, groups, and blocked people, read positions, notification choices and the notification address Apple or Google gave your phone, the encrypted items themselves, and the time, size, and kind of each. Requests also carry your IP address, which is used to limit abuse and is not stored with your account.

**Your keys** are made on your phone and kept in the iOS Keychain. If you use iCloud Keychain, Apple syncs them to your other devices, end-to-end encrypted.

**What friends see.** Your chosen name, an optional photo, today's progress as percentages on the goals you track, your streak, five weeks of daily scores, and what you post. While you take part in a workout challenge, and for seven days after, the people in it also see the figures it compares (daily workout minutes, workout count, and weight × reps, or your heaviest sets of one chosen exercise). Daily steps from Apple Health and daily miles from recorded workouts are shared only in a challenge on them that you start or tap **Join** on. Badges, sent workouts, and training invites are shared when you choose to. If you turn on sharing finished workouts, each one's name, type, and length is shared from then on. Location and time are removed from a photo before it's sent.

**Coaching.** A friend you accept as your coach sees your training calendar from four weeks back to six weeks ahead (each workout's name, type, time, length, and whether it was done, and rest days), and for workouts they set, the sets, reps, weights, time, distance, and how hard you said it felt. Planned meals, food eaten, and sleep are shared only if you turn on each one, only through our server, and only encrypted. It stops when you turn it off or either of you ends it.

**Never shared:** body weight, progress photos, cycle data, heart rate, or routes.

**Notifications.** Apple's push service, or Google's Firebase Cloud Messaging for a friend's Android phone, carries the signal that wakes the phone. The message inside stays encrypted, and your phone opens it.

**Reports and feedback.** If you report someone or write to us in the app, we receive what you send in readable form, and use it only to deal with that.

**How long.** Messages, photos, and posts are deleted after 90 days, and posts sooner if you delete them. Turning Friends off deletes your account and everything in it from the server at once. Copies in our hosting backups go as those expire. Deleting the app alone doesn't.

**Friends who haven't updated.** Until a friend from an older version updates, Steady keeps sharing with them the way it did, through Apple's CloudKit: your profile sits in your own iCloud account, readable by friends you accepted there, and messages to them go through the app's iCloud database, encrypted when their version supports it. Workouts and invites you send are readable by all your friends there. Food and sleep are never put in iCloud. We have no access to your iCloud.

We don't sell or share any of this, or use it for advertising.

---

## Apple Health

With your permission, Steady:

- **Reads** steps, sleep, resting heart rate, heart rate variability, body-weight entries, and workouts (with their calories, distance, heart rate, and route maps) so your stats, trends, and planned sessions reflect data from your devices — including third-party devices such as Garmin that sync into Apple Health.
- **During setup**, reads your height, birth date, and sex, so you don't have to type them.
- **Workout routes** are read only when a recorded workout is on screen, and Steady keeps no copy. Drawing the map asks Apple Maps for the area on screen, as any map does; the route itself stays on your phone.
- **Writes** the weight, water, nutrition, and workouts you log, so the rest of your Health ecosystem stays in sync.

Health data is read and written on your device, for the purpose of showing you your own statistics. **It is never used for advertising or marketing, never sold, and never disclosed to any third party**, with exceptions you control:

- In a workout challenge, or a steps or miles challenge you start or join, the friends in it see the daily totals it compares, encrypted so that only they can.
- If you share finished workouts or accept a coach, the workouts they can see include ones read from Apple Health. A coach sees your sleep only if you turn that on for them.
- If you connect Intervals.icu and turn on *Send food, water and weight*, weigh-ins, including ones read from Apple Health, go to your own account there.
- A backup holds everything in the app, including what was read from Apple Health, and goes to the place you save it.

 You can revoke access at any time in the Health app under Sources, or in iOS Settings under Privacy & Security → Health.

---

## Optional network features

Apart from the features below, the app makes no network requests:

### Optional AI features (Google Gemini)

Steady can be used without AI, and **Use AI** in Settings turns every AI request off. A meal you describe is sent to Gemini unless you turn on **Describe meals on this phone**, which needs Apple Intelligence. With that on, Apple's model splits the text into foods on the phone and the text isn't sent; foods that aren't in your log are looked up by name in the databases below.

When you use a feature that needs Gemini — describing a meal, photographing a plate, importing or sharing a recipe, opening meal ideas, or requesting a review of your eating — the content that feature needs is sent to Google's Gemini API: the meal text, image, or link; for reviews, your calorie and protein targets and the names and nutrition totals of the foods logged over the period reviewed; and, for reviews and restaurant ideas, only if you have enabled blood work, the bare marker values. When a food from the database has no protein value, its name is sent automatically to estimate one. Asking for restaurant ideas sends the names of foods logged that day and a neighbourhood name (for example, "Ballard, Seattle"), never coordinates — or whatever area you type instead.

**Meal planning.** When you ask the AI to plan meals or suggest something to cook or buy, it receives each chosen meal's date, label, and calorie and macro target, and any training near it; which mode you use; how often you cook and your work-lunch setup; your store names, exclusions, allergies, and diet; anything you type as a request; dishes you've planned, saved, or rated; and recipes from Discover. It never receives your weight, food log, Apple Health data, or location. The full text of every request is published in [AI prompts](ai-prompts.md). Importing a recipe, or sharing one to Steady, sends the recipe text or caption; for a YouTube video, the link. Create with AI sends what you typed, and your exclusions, allergies, and diet. Estimating grocery prices sends your store names and the items on your list. Planned meals, prepared food, purchases, and your stores' saved names and addresses stay on your device.

- Without a key of your own, the app uses a shared Gemini key. It gets that key from our server when an AI feature needs it, and asks again about once a day when you use one. The request contains no account, identifier, or anything you're asking; our server receives your IP address, as any website does. The key is stored in the iOS Keychain on your device. If you add your own Google Gemini API key in Settings, your key is used instead, requests are made under your own Google account, and ours is used only if Google rejects yours.
- Requests go directly from your device to Google. They do not pass through any server of ours, and we never see the contents.
- Google's handling of that data is governed by the [Google APIs Terms of Service](https://developers.google.com/terms) and the [Google Privacy Policy](https://policies.google.com/privacy).
- Under the [Gemini API terms](https://ai.google.dev/gemini-api/terms), Google may use content sent through its free service to improve its products, and human reviewers may read it after it is disconnected from the account and key.
- Apart from the missing-protein lookup, nothing is sent unless you use an AI feature. Your weight, progress photos, Apple Health data, Intervals.icu fitness and recovery data, and cycle data are never included.

### Barcode lookup and food search (Open Food Facts and USDA)

Scanning a barcode sends the numeric barcode, and searching the food database sends the words you search for, to the [Open Food Facts](https://world.openfoodfacts.org/) public database to retrieve nutrition information. No personal information, device identifier, or account is attached to the request.

Food searches, and barcodes Open Food Facts doesn't have, also go to the US Department of Agriculture's [FoodData Central](https://fdc.nal.usda.gov/). When a meal you describe is worked out on the phone, or Gemini is unavailable or turned off, the names of the foods in it are looked up in these same two databases.

Photos of nutrition labels are read on your phone. They aren't sent anywhere or kept.

### Exercise photos (GitHub)

Opening an exercise's instructions loads its demonstration photos from the public-domain [free-exercise-db](https://github.com/yuhonas/free-exercise-db) project, hosted on GitHub. As with any image on the web, GitHub receives the request for that exercise's picture. The photos are then kept on your device, and nothing you log is sent.

### Discover

Opening Discover downloads a list of recipes, videos, and restaurant news from our server. Everyone gets the same list. The request contains no account, identifier, or anything about you; our server receives your IP address, as any website does. Sorting the list for you, hiding what you can't or don't want to eat, and remembering what you've already seen all happen on your device.

- **Your restaurants, food preferences, and blood results are not sent to us.** If you let Discover use your blood results, they're compared with each dish on your device. You can turn that off in Discover at any time.
- **Pictures** load from the site each dish is from, which receives a request like any visit from a browser.
- **Videos** play in YouTube's own player, in its privacy-enhanced mode, and their details and pictures come from YouTube API Services. YouTube receives your IP address and what you play. Videos are covered by the [YouTube Terms of Service](https://www.youtube.com/t/terms) and the [Google Privacy Policy](https://policies.google.com/privacy). Unless **Reduce Motion** or Low Power Mode is on, a video starts when most of it is on screen, with sound unless you turn that off in Discover.
- **Looking up a restaurant's menu or a new item** happens only when you tap, and uses Google Gemini with Google Search. It sends the restaurant's name and the town you entered, or the headline and the chain, along with the meal's target, your exclusions, allergies, and diet. Blood results are not included.
- **Searching for places near you** uses Apple Maps, with your location once, when you tap.

### Recipe pages

Saving a recipe opens its own web page to read the ingredients. Importing or sharing a link opens that page the same way. For Instagram, TikTok, and Facebook posts, Steady reads the caption from the public page's link preview, without signing in. The site receives that request like any visit from a browser. Nothing about you or what you log is included.

**Sharing to Steady.** What you share is kept on your device until you save or remove it. The share sheet runs separately from the app, so the app keeps a copy of what it needs in the App Group they share: your Gemini key, whether AI is on, your allergies, diet and exclusions, your units, the names of your recipe books, and your theme. The copy of the key is removed when AI is turned off.

If a caption can't be read, Steady offers to open Snaplytics, a separate website, in your browser. Steady copies the post's link for you to paste and sends the site nothing itself. What you do there is covered by its own privacy policy.

### Training calendars

If you connect a calendar link from a training app, Steady fetches that URL over HTTPS to read your planned sessions.

- The link is a private calendar feed **you** get from that app. It is stored on your device and sent only to the service that issued it, as the address of the request.
- The request is a plain read. **Nothing you log in Steady is ever uploaded through it**, and there is no account linking and no token held by us.
- Steady refreshes at most once an hour while you're using it, plus whenever you tap Sync or pull to refresh.
- Disconnect it in Steady at any time, or regenerate the link in the other app so the old one stops working.
- You can skip the network path entirely by importing a downloaded `.ics` file instead.

### Intervals.icu

If you connect an Intervals.icu account, Steady talks to it directly from your device. Nothing passes through a server of ours.

- **Read from your account:** planned workouts, finished activities (with heart rate and route when Apple Health has none), fitness and fatigue, sleep, resting heart rate, heart rate variability, and weight.
- **Sent only if you turn on *Send my workouts*:** the workouts you've planned in Steady for the next seven days, with their notes. If you turn on *Include my other training calendars*, sessions from those are included.
- **Sent only if you turn on *Send food, water and weight*:** each day's calories, carbohydrates, protein, fat, water, and weight.
- What it returns is kept on your device to draw your charts and advice. It is not used in AI requests or sent anywhere else. Workouts imported from it are treated like any other workout: they count in your totals, and in whatever you share with friends or a coach.
- Steady refreshes at most once an hour while you're using it, when you pull to refresh, and shortly after your plan changes.
- Disconnecting removes the sign-in and the saved readings from your device, and the upcoming workouts Steady sent from your Intervals.icu calendar. Food, water, and weight already sent stay in your account there, where you can delete them.
- Intervals.icu handles your account under its own [terms and privacy policy](https://intervals.icu/privacy-policy/).

### Weather (Apple WeatherKit)

In athlete mode, if you leave weather-aware fueling on, Steady looks up the current temperature and humidity so your fluid and sodium targets match the conditions.

- The lookup goes to **Apple's** WeatherKit using a coarse (kilometre-accuracy) coordinate. Apple's handling of it is governed by the [Apple Privacy Policy](https://www.apple.com/legal/privacy/).
- Your location is used for that request. It is **not stored** by the app or sent to us.
- Steady asks for location when you switch weather on, and doesn't use it in the background.
- Turn it off and you can type the temperature and humidity yourself.

---

## Cycle tracking

If you turn cycle tracking on, it records dates, flow, symptoms, and notes:

- It is stored **only in the on-device container**. No feature sends it anywhere. A backup includes it, so that restoring brings it back; protect one with a password, and keep it somewhere private.
- It is **not written to Apple Health**, even when Health sync is switched on.
- It is **not included** in anything sent to Google Gemini.
- It is **locked behind Face ID** (with your backup PIN as the fallback), alongside your progress photos, and locks again when you leave the app. The dashboard card shows only "Locked" until you unlock it.
- You can switch tracking off at any time in Settings, and erase every logged cycle.

Steady only offers cycle tracking when your profile makes it relevant, and asks rather than assumes when your profile says "prefer not to say".

---

## Permissions the app asks for, and why

| Permission | Why |
| --- | --- |
| Apple Health | Read steps, sleep, resting heart rate, heart rate variability, weigh-ins, and workouts with their calories, distance, heart rate, and route maps; read your height, birth date, and sex to fill in setup; write your logged weight, water, nutrition, and workouts |
| Camera | Progress photos, barcode scanning, scanning a friend's invite code, reading nutrition labels, and food photos if you use AI estimates |
| Microphone & Speech Recognition | Dictating a meal description, if you use AI estimates |
| Face ID | Unlocking your private progress photos and, if you use it, your cycle log |
| Photos (add only) | Saving a progress photo to your library when you choose to export one |
| Calendar (full access) | Keeping a calendar named "Steady" in step with your plan, if you turn that on. iOS requires full access for an app to update its own events; Steady reads and changes only the calendar it created |
| Location (while using the app) | Looking up local temperature and humidity for athlete-mode hydration targets; finding restaurants or grocery stores near you when you ask. Never in the background, never stored (a store you choose keeps its name and address) |
| Notifications | Reminders you schedule yourself and the end of a rest between sets, all scheduled on your phone; if you use Friends, messages from friends, delivered by Apple's push service with their contents encrypted |

Each of these is optional. Denying one turns off only that feature.

---

## Exports and backups

You can back up or export your data as a file, and **you** choose where it goes. A backup holds everything in the app, including photos and the cycle log. With a password it is encrypted before it leaves the app; without one, or as a JSON export, anyone who has the file can read it.

If you turn on daily backups, the app saves an encrypted backup once a day to a folder you choose, and keeps the newest five. The password is stored in the iOS Keychain on this device. If that folder belongs to a cloud service such as iCloud Drive, the encrypted file is uploaded by that service.

Once a file leaves the app, it is governed by whatever service holds it, not by this policy. We never receive it.

Files you import from other apps are read on your device and sent nowhere.

---

## Children

Steady is not directed to children under 13, and we do not knowingly collect information from them.

---

## Changes to this policy

If this policy changes, the revised version will be posted at this URL with an updated effective date.

---

## Contact

Questions about this policy or about the app:

**[support@hxr.life](mailto:support@hxr.life)**

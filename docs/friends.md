---
title: Friends
summary: Add friends who use Steady and keep each other on track — rings, streaks, cheers, a weekly leaderboard, and challenges.
---

# Friends

{.lede}
Friends is opt-in. Nothing goes to iCloud until you turn it on, and friends only ever see how far along you are on your own goals — never what you ate, how much, or what you weigh.

## Your daily goals

Under **Settings → Goals & Targets** you choose which goals count: calories, protein, water, progress photo, workout (on days you've scheduled one), and supplements (on days one is due). Turn off the ones you don't care about. Your daily score, streak, calendar, and what friends see all count only the goals that are on. At least one goal always stays on.

## Adding friends

1. Open the **Friends** card on your dashboard and set up a name and an optional photo.
2. Tap **Invite a friend** and send the link however you like (iMessage, AirDrop, anything).
3. When they open it and tap **Accept**, you're friends both ways — their app sends their own invite back to yours automatically.

Friends works across every mode. Because everyone is scored against their own targets, someone losing weight, an athlete, and someone tracking general health can all be friends and compete fairly.

## What you see

- **Today** — each friend's rings for the goals they track, and their streak.
- **One-tap cheers** — the clapping hands beside a friend sends a ready-made cheer.
- **Cheers & nudges** — open a friend to write your own message (or start from a suggestion) and send a cheer, or nudge a friend who hasn't closed their goals yet — up to 30 messages a day per friend. They arrive as notifications; nudges and cheers each have their own switch in Friends settings, both on by default.
- **Replies** — answer a message from the notification itself (press and hold it) or with the arrow beside it in Friends.
- **Streaks together** — the two-person badge counts the days in a row you *both* closed every goal.
- **Last week** — on Sundays and Mondays: who led, who improved most, the longest streak, and challenges that finished.
- **Badges** — ones a friend has chosen to share are on their page. Choose yours in Friends settings. Weight badges can't be shared.
- **This week** — a leaderboard where each day is worth up to 100 points: the share of your own goals you hit.
- **Challenges** — pick friends, a length (rest of the week, 7, 14, or 30 days), and what to compete on: *most goal points* or *most perfect days*, or a workout challenge — *most workout minutes*, *most workouts*, *most weight lifted* (weight × reps), or a *lift PR* on one exercise you choose. *Most miles* counts workouts recorded by a watch or phone, and *most steps* comes from Apple Health; both share nothing of yours until you start one or tap **Join**. Swipe a challenge to leave it.
- **Repeating challenges** — set one to start again every week or month. Past winners stay on it. A round is recorded when you open Steady within a few days of it ending.
- **Notifications** when a friend closes every goal or hits a streak milestone. Each kind can be switched off in Friends settings (the gear on the Friends screen, or **Settings → Friends**). Changes there save as you make them.

## Train together

- **Send a workout** — open one in **All Workouts** and tap the paper plane. Your friend gets the exercises, sets, and reps, and can add it to their workouts and their Day Plan. Your weights and notes go only if you switch them on.
- **Plan a session** — tap **Plan a session together** in Friends, or **Train together** on a friend's page. Pick a time and, if you like, one of your workouts. It goes on their Day Plan when they tap **I'm in**, and on yours as soon as someone does, alongside whatever else is on that day.
- **Change of plan** — swipe a session you set up to call it off. Anyone invited can switch to **Can't make it**.

## Privacy

What's shared: your name, your photo if you add one, today's progress (as percentages) on the goals you track, your streak, and five weeks of daily scores. You can hide today's progress and your streak; your daily score still counts toward the leaderboard and challenges.

Workout challenges are the one exception to "percentages only": while you're in one, the people in it see the numbers it compares — daily workout minutes, workout count, and weight × reps for the totals challenges, or just your heaviest sets of the chosen exercise for a lift PR. Nothing else, and only until a week after it ends. Steps and miles are shared only in a challenge on them that you started or joined.

Workouts and invites you send are shown only to the friends you picked, but they're kept in the same iCloud space all your friends can read, so keep anything private out of the name.

What's never shared: calories, food, body weight, measurements, progress photos, cycle data, or anything else you log.

It's shared through your own iCloud account, only with people who accept your invite. **Remove friend** stops sharing both ways. **Turn off Friends** deletes your shared profile from iCloud and removes everyone's access. If iCloud can't be reached, Friends stays on and says so, so it never claims to have stopped sharing when it hasn't.

## For developers: one-time CloudKit setup

The app uses the container `iCloud.com.hunter.seventyfivehard`.

1. In Xcode → target **75** → *Signing & Capabilities*, confirm **iCloud** (CloudKit, with that container) and **Push Notifications** are enabled so the entitlements in `75/75.entitlements` are provisioned.
2. Run the app once in Development and use Friends (invite, accept, cheer) so CloudKit creates the `Status`, `Challenge`, `Handshake`, and `Cheer` record types.
3. In the [CloudKit Console](https://icloud.developer.apple.com/) → Schema → Indexes, add a **QUERYABLE** index on the `to` field of both `Cheer` and `Handshake`, and on the `kind` field of `Cheer`. The inbox, the mutual-friend handshake, and push subscriptions query on them (`kind` lets nudges and cheers have separate notification switches).
4. With the indexes in place, run the app in Development again and open Friends with the cheer and nudge notifications on. This creates the push subscriptions; Production refuses kinds it hasn't seen deployed ("attempting to create a subscription in a production container").
5. **Deploy Schema Changes** to Production before shipping a TestFlight or App Store build.

Keep a copy with **Export Schema**, and export again whenever the schema changes. To rebuild from it, choose **Import Schema** in the console's Development environment, then deploy.

Sent workouts, training invites, and answers are stored as `Challenge` records, whose payload CloudKit doesn't look inside, so they need no schema change.

Reply buttons add a category to the `cheers` and `nudges` subscriptions. Run step 4 again with a version that has them, then deploy. If Production still refuses the category, Steady saves the subscriptions without it: messages arrive, without reply buttons.

Push needs a real device, not the simulator.

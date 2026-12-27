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
- **This week** — a leaderboard where each day is worth up to 100 points: the share of your own goals you hit.
- **Challenges** — pick friends, a length (rest of the week, 7, 14, or 30 days), and what to compete on: *most goal points* or *most perfect days*, or a workout challenge — *most workout minutes*, *most workouts*, *most weight lifted* (weight × reps), or a *lift PR* on one exercise you choose.
- **Notifications** when a friend closes every goal or hits a streak milestone. Each kind can be switched off in Friends settings (the gear on the Friends screen, or **Settings → Friends**). Changes there save as you make them.

## Privacy

What's shared: your name, your photo if you add one, today's progress (as percentages) on the goals you track, your streak, and five weeks of daily scores. You can hide today's progress and your streak; your daily score still counts toward the leaderboard and challenges.

Workout challenges are the one exception to "percentages only": while you're in one, the people in it see the numbers it compares — daily workout minutes, workout count, and weight × reps for the totals challenges, or just your heaviest sets of the chosen exercise for a lift PR. Nothing else, and only until a week after it ends.

What's never shared: calories, food, body weight, measurements, progress photos, cycle data, or anything else you log.

It's shared through your own iCloud account, only with people who accept your invite. **Remove friend** stops sharing both ways. **Turn off Friends** deletes your shared profile from iCloud and removes everyone's access. If iCloud can't be reached, Friends stays on and says so, so it never claims to have stopped sharing when it hasn't.

## For developers: one-time CloudKit setup

The app uses the container `iCloud.com.hunter.seventyfivehard`.

1. In Xcode → target **75** → *Signing & Capabilities*, confirm **iCloud** (CloudKit, with that container) and **Push Notifications** are enabled so the entitlements in `75/75.entitlements` are provisioned.
2. Run the app once in Development and use Friends (invite, accept, cheer) so CloudKit creates the `Status`, `Challenge`, `Handshake`, and `Cheer` record types.
3. In the [CloudKit Console](https://icloud.developer.apple.com/) → Schema → Indexes, add a **QUERYABLE** index on the `to` field of both `Cheer` and `Handshake`, and on the `kind` field of `Cheer`. The inbox, the mutual-friend handshake, and push subscriptions query on them (`kind` lets nudges and cheers have separate notification switches).
4. **Deploy Schema Changes** to Production before shipping a TestFlight or App Store build.

Keep a copy with **Export Schema**, and export again whenever the schema changes. To rebuild from it, choose **Import Schema** in the console's Development environment, then deploy.

Push needs a real device, not the simulator.

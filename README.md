<div align="center">

<img src="75/Assets.xcassets/AppIcon.appiconset/Steady.png" width="112" alt="Steady app icon">

# Steady

A private nutrition and fitness tracker for iPhone.

[Documentation](https://h-bombmxpwr.github.io/steady/) ·
[Features](https://h-bombmxpwr.github.io/steady/features.html) ·
[Privacy](https://h-bombmxpwr.github.io/steady/your-data.html) ·
[Support](https://h-bombmxpwr.github.io/steady/support.html)

</div>

Most tracking apps ask you to weigh every gram and trust a textbook formula for how much you burn. Steady takes the opposite approach. You describe a meal in a sentence, photograph the plate, or paste a recipe link, and every component comes back itemized with a full nutrition panel. After a couple of weeks, the app compares what you ate with how your weight actually moved and learns your real burn rate, so the daily budget reflects you rather than an equation.

Everything lives on your phone. There is no account, no analytics, and no server.

## One app, three ways to use it

Setup begins by asking why you are here, and the answer shapes everything that follows.

**Weight loss** leads with your weight trend and the day's adaptive calorie budget, built around a high-protein target and a pace you choose.

**Athlete** leads with today's session and the fuel around it. It imports your training plan, from any app with a calendar link, periodizes carbohydrates to each day's training load, and sets hydration from your own measured sweat rate, adjusted for the local heat index.

**General health** drops the number to chase entirely. The day is scored on what you ate and how much you moved, with fiber, sodium, added sugar, and blood work alongside.

You can switch modes at any time without losing history. The [Modes](https://h-bombmxpwr.github.io/steady/modes.html) guide covers the differences in detail.

## What it does

- **Food logging that doesn't feel like data entry.** Six ways to log, from AI description and photos to barcode scanning and a three-million-product database, with portions that scale every value as you adjust them. See [Food logging](https://h-bombmxpwr.github.io/steady/food-logging.html).
- **A budget that adapts.** Your target recalculates as your weight changes and, once there is enough data, learns from what really happened. See [Your calorie budget](https://h-bombmxpwr.github.io/steady/calorie-budget.html).
- **Meal planning and prep.** Plan meals against your targets, batch-cook, and generate a grocery list from what you still need. See [Meal planning](https://h-bombmxpwr.github.io/steady/meal-planning.html).
- **Training that changes what you eat.** An 873-exercise workout builder with progressive overload, plus fueling guidance before, during, and after each session. See [Workouts and fueling](https://h-bombmxpwr.github.io/steady/workouts-and-fueling.html).
- **Everything else you track.** Water, weight, fasting, supplements, measurements, blood work, and opt-in cycle tracking, all charted over any range. See [Tracking and stats](https://h-bombmxpwr.github.io/steady/tracking-and-stats.html).
- **Friends, if you want them.** Share goal rings and streaks, send cheers, and compete in challenges scored against each person's own goals. See [Friends](https://h-bombmxpwr.github.io/steady/friends.html).
- **Built into iOS.** Two-way Apple Health sync, Home and Lock Screen widgets, Siri shortcuts, and a Live Activity. See [Integrations](https://h-bombmxpwr.github.io/steady/integrations.html).

## Privacy

Your log is stored in an on-device container. Progress photos and the cycle log sit behind Face ID and never reach the Photos app or HealthKit. The only data that leaves the device is what a feature you choose needs, such as the meal text or photo sent for an AI estimate, and the app shows you the exact prompt for every request. [Your data and privacy](https://h-bombmxpwr.github.io/steady/your-data.html) lists everything.

## Building from source

Steady requires iOS 18 or later and Xcode 16 or later. It has no third-party dependencies.

1. Open `75.xcodeproj`. The project keeps its original name so existing installs retain their data.
2. Optionally, add your own Gemini API key, either at runtime under **Settings > Food > AI & Estimates** or in a git-ignored `75/Resources/Secrets.plist` with a `GeminiAPIKey` entry. A shared key is bundled for convenience.
3. Build to a device with automatic signing so Xcode can register the App Group and HealthKit capabilities.

### Common commands

Run these from the top of the repository. `iPhone 17` can be any simulator from `xcrun simctl list devices available`.

```bash
# Build
xcodebuild build -project 75.xcodeproj -scheme 75 -destination 'platform=iOS Simulator,name=iPhone 17'

# Run in the simulator, with sample data (-resetStore erases what's there)
xcodebuild build -project 75.xcodeproj -scheme 75 -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build
xcrun simctl boot 'iPhone 17'; open -a Simulator
xcrun simctl install 'iPhone 17' build/Build/Products/Debug-iphonesimulator/75.app
xcrun simctl launch 'iPhone 17' com.hunter.seventyfivehard -resetStore -seedDemo

# Test everything (about 15 minutes), or only the unit tests (seconds), plus the build
xcodebuild test -project 75.xcodeproj -scheme 75 -destination 'platform=iOS Simulator,name=iPhone 17'
xcodebuild test -project 75.xcodeproj -scheme 75 -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:75Tests

# Clean
xcodebuild clean -project 75.xcodeproj -scheme 75
```

[Development](https://h-bombmxpwr.github.io/steady/development.html) has the rest: single tests, sample data, screenshots, and freeing up space. For distributing builds to testers, see [TESTFLIGHT.md](TESTFLIGHT.md).

## Documentation

The user guide lives in [`docs/`](docs/) and is published to [h-bombmxpwr.github.io/steady](https://h-bombmxpwr.github.io/steady/) on every push to `main`. To build it locally:

```bash
python3 -m venv .venv && .venv/bin/pip install -r docs/requirements.txt
.venv/bin/sphinx-build -W --keep-going -b html docs docs/_build/html
open docs/_build/html/index.html
```

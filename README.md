<div align="center">

<img src="75/Assets.xcassets/AppIcon.appiconset/Steady.png" width="112" alt="Steady app icon">

# Steady

A private nutrition and fitness tracker for iPhone.

[Documentation](https://h-bombmxpwr.github.io/steady/) ·
[Key features](https://h-bombmxpwr.github.io/steady/key-features.html) ·
[Features](https://h-bombmxpwr.github.io/steady/features.html) ·
[Privacy](https://h-bombmxpwr.github.io/steady/your-data.html) ·
[Support](mailto:support@hxr.life)

</div>

Steady logs food, workouts, weight, water, and sleep, and works out daily targets from them. The log is stored on the phone. There is no sign-up and there are no analytics. Friends is optional and goes through [SteadyServer](https://steady.hxr.life), end-to-end encrypted.

## Modes

Setup asks which of three modes to use. The mode sets the dashboard and how targets are worked out.

**Weight loss** shows the weight trend and a daily calorie budget, from a protein target and a pace you choose.

**Athlete** shows today's session and what to eat around it. It can import a training plan from a calendar link, sets carbohydrates by the day's training load, and sets hydration from a measured sweat rate and the local heat index.

**General health** has no weight goal. It shows what you ate and how much you moved, with fiber, sodium, added sugar, and blood work.

You can switch modes at any time without losing history. The [Modes](https://h-bombmxpwr.github.io/steady/modes.html) guide covers the differences in detail.

## What it does

- **Food logging.** Barcode and nutrition label scanning, search of about three million products, recent foods, and saved meals. See [Food logging](https://h-bombmxpwr.github.io/steady/food-logging.html).
- **Calorie budget.** Starts from a standard formula. After two weeks of food and weight logs, it's adjusted using your own results. The calendar shows where your weight could go from here, and you can start over on any date, with an event to be ready for. See [Your calorie budget](https://h-bombmxpwr.github.io/steady/calorie-budget.html).
- **Meal planning and prep.** Planned meals, batch cooking, leftovers, and a grocery list. See [Meal planning](https://h-bombmxpwr.github.io/steady/meal-planning.html).
- **Workouts and fueling.** A workout builder with 873 exercises, supersets, a rest timer, charts for each lift, a training calendar, and guidance on eating before, during, and after training. See [Workouts and fueling](https://h-bombmxpwr.github.io/steady/workouts-and-fueling.html).
- **Other tracking.** Water, weight, fasting, supplements, measurements, blood work, and optional cycle tracking, with charts. See [Tracking and stats](https://h-bombmxpwr.github.io/steady/tracking-and-stats.html).
- **Friends (optional).** A feed, messages, challenges, and coaching, with people you invite. See [Friends](https://h-bombmxpwr.github.io/steady/friends.html).
- **Backup and import.** One backup file, encrypted if you set a password, an optional daily backup, and import from Strong, Hevy, and MyFitnessPal. See [Backup and restore](https://h-bombmxpwr.github.io/steady/your-data.html#backup-and-restore).
- **Units.** Metric or US.
- **iOS integrations.** Two-way Apple Health sync, Home and Lock Screen widgets, Siri shortcuts, and a Live Activity. See [Integrations](https://h-bombmxpwr.github.io/steady/integrations.html).

## Privacy

Your log is stored in an on-device container. Progress photos and the cycle log sit behind Face ID and never reach the Photos app or HealthKit. Some features contact an outside service. AI estimates are optional, described meals can be worked out on the phone instead, and the [prompts are published](https://h-bombmxpwr.github.io/steady/ai-prompts.html). [Your data and privacy](https://h-bombmxpwr.github.io/steady/your-data.html) has the details.

## Building from source

Steady requires iOS 18 or later and Xcode 16 or later. It has no third-party dependencies.

1. Open `75.xcodeproj`. The project keeps its original name so existing installs retain their data.
2. Optionally, add your own Gemini API key, under **Settings > Food > AI & Estimates**. Without one, the app gets a shared key from Steady's server.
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

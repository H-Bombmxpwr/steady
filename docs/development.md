---
title: Development
summary: Build, run, and test Steady from the command line, and build these docs.
---

# Development

Run these commands from the top of the repository. You need Xcode 16 or later. There are no third-party packages to install. The project and scheme are both called `75`.

## Set up

```bash
git clone https://github.com/H-Bombmxpwr/steady.git
cd steady
open 75.xcodeproj
```

API keys are optional. A USDA key gives food search more requests. To build one in, create `75/Resources/Secrets.plist`, which git ignores:

```bash
plutil -create xml1 75/Resources/Secrets.plist
plutil -insert FDCAPIKey -string "YOUR_USDA_KEY" 75/Resources/Secrets.plist
```

Anything in that file ships inside the app, where it can be read, so never put a Gemini key there. The app gets the shared Gemini key from Steady's server, `GET /v1/ai/key`, unless you add your own in **Settings → Food → AI & Estimates**. To use a server on your Mac, set `FRIENDS_SERVER` to its address in the scheme's environment.

## Pick a simulator

```bash
xcrun simctl list devices available
```

The commands below use `iPhone 17`. Swap in any name from that list. If two simulators share a name, the commands can pick different ones. Use the id from the list: `-destination 'id=…'` for `xcodebuild`, and the id in place of the name for `simctl`.

## Build

```bash
# For the simulator
xcodebuild build -project 75.xcodeproj -scheme 75 \
  -destination 'platform=iOS Simulator,name=iPhone 17'

# For a phone, without signing: checks that it compiles
xcodebuild build -project 75.xcodeproj -scheme 75 \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO

# Start over
xcodebuild clean -project 75.xcodeproj -scheme 75
```

## Run in the simulator

`-derivedDataPath build` puts the app somewhere easy to find. Git ignores `build/`.

```bash
xcodebuild build -project 75.xcodeproj -scheme 75 \
  -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build

xcrun simctl boot 'iPhone 17'
open -a Simulator
xcrun simctl install 'iPhone 17' build/Build/Products/Debug-iphonesimulator/75.app
xcrun simctl launch 'iPhone 17' com.hunter.seventyfivehard
```

Debug builds can start with sample data. Put these after the bundle ID, or in Xcode under **Product → Scheme → Edit Scheme → Run → Arguments**:

| Argument | What it does |
|---|---|
| `-resetStore` | **Erases the app's data** before starting. `-seedDemo`, `-seedAthlete`, and `-seedHealth` only fill an empty app, so add it to them |
| `-seedDemo` | A month of weight-loss data |
| `-seedAthlete` | Athlete mode |
| `-seedRace`, `-seedRaceGoal` | With `-seedAthlete`: a month of runs, and a half marathon three weeks into its plan |
| `-seedHealth` | General health mode |
| `-seedPlanned` | A dish planned for today's lunch |
| `-seedRoute` | A recorded run with a map |
| `-sky.hour 22` | The dashboard's sky at that hour, 0 to 23 |
| `-sky.visitor orion` | Shows a sky visitor as soon as the dashboard opens: `orion`, `moonwalker`, `launch`, or `flyby` |

```bash
xcrun simctl launch 'iPhone 17' com.hunter.seventyfivehard -resetStore -seedDemo
```

Don't use `-resetStore` on a phone with a log you care about.

## Run on your iPhone

In Xcode, choose your phone and press **⌘R**. The first time, set your team for the `75`, `WidgetsExtension`, `ShareExtension`, and `ActionExtension` targets under **Signing & Capabilities**.

## Test

```bash
# Everything: about 15 minutes plus the build
xcodebuild test -project 75.xcodeproj -scheme 75 \
  -destination 'platform=iOS Simulator,name=iPhone 17'

# Unit tests only: seconds plus the build
xcodebuild test -project 75.xcodeproj -scheme 75 \
  -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:75Tests

# Screen tests only: nearly all of the 15 minutes
xcodebuild test -project 75.xcodeproj -scheme 75 \
  -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:75UITests

# One class, or one test
xcodebuild test -project 75.xcodeproj -scheme 75 \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -only-testing:75Tests/FoodGoalsTests
xcodebuild test -project 75.xcodeproj -scheme 75 \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -only-testing:75UITests/FaceliftUITests/testCarbGoalAndADayOfItsOwn
```

In Xcode, **⌘U** runs everything. Screen tests erase Steady's data on the simulator they use.

To see only failures and totals, add this to the end of a test command:

```bash
2>&1 | grep -E 'error:|Executed|TEST '
```

To keep the results and pull out the screenshots, add `-resultBundlePath build/tests.xcresult` to the test command, then:

```bash
xcrun xcresulttool export attachments --path build/tests.xcresult --output-path build/screenshots
```

Xcode won't overwrite an old result, so delete `build/tests.xcresult` before the next run.

## Icons

Steady's own icons are drawn as lines in `scripts/icons/icons.txt`, one per line. The second part of each takes the theme's accent color. After a change, make the assets again:

```bash
swift scripts/icons/make-icons.swift

# Also save a picture of the whole set
swift scripts/icons/make-icons.swift icons.png
```

`Shared/Icons.swift` says which name uses which drawing. In code, use `Image(icon:)` and `Label(_:icon:)`. They fall back to Apple's symbol when Steady has no drawing for a name.

## Retake the pictures

The pictures in [Key features](key-features.md) are of invented people, from `75/App/DocsSeed.swift`. After changing how a screen looks, run:

```bash
scripts/docs-screenshots.sh "iPhone 18 Pro"
```

It fills the app with that data in a simulator, takes each picture, and saves them to `docs/images`. It erases what the app has in that simulator.

## Build the docs

```bash
# Once
python3 -m venv .venv
.venv/bin/pip install -r docs/requirements.txt

# Build, then open
.venv/bin/sphinx-build -W --keep-going -b html docs docs/_build/html
open docs/_build/html/index.html
```

`-W` turns warnings, such as a broken link, into errors. GitHub builds the docs the same way and publishes them on every push to `main`.

## Release

[TESTFLIGHT.md](https://github.com/H-Bombmxpwr/steady/blob/main/TESTFLIGHT.md) covers signing, archiving, and uploading. If friend features changed, deploy the CloudKit schema first: builds from Xcode use CloudKit's Development environment, and TestFlight and the App Store use Production.

## Free up space

```bash
rm -rf build                                              # builds and results from this page
rm -rf ~/Library/Developer/Xcode/DerivedData/75-*         # Xcode's own; the next build is a full one
xcrun simctl delete unavailable                           # simulators whose iOS version is gone
```

---
title: AI features
summary: Which optional features use AI, what each one sends, and how to do without them.
---

# AI features

{.lede}
Steady is a local app. Your log, your budget, and your stats live on your phone and are worked out there. A few optional features use an AI model to save typing. One can run on the phone itself, using Apple's model; the others send a request to Google Gemini. This page lists all of them.

## What uses AI

| Feature | What it does | Without AI |
|---|---|---|
| **Describe Your Meal** | Splits a sentence into foods, [on the phone](#described-meals) where it can | Search, scan a barcode, or enter it yourself |
| **Photo of Food** | Estimates the foods in a picture | The same |
| **Recipe from a Link**, **Add a recipe** | Turns a recipe into ingredients and nutrition | Build a saved meal from foods you log |
| **Estimate Nutrition** | Estimates a food you name | Type the numbers from the label, or photograph it; labels are read on your phone |
| **Missing protein** | Estimates protein when a database entry has none | Enter the food as a custom food |
| **What should I eat?** (Cook, Buy, Eat out) | Suggests meals | Pick from your saved meals and recipes |
| **Plan with AI** | Drafts recipes for several meals | **Choose recipes myself** |
| **Refresh** and **save** in Discover | Picks dishes from public recipe feeds; writes one up as a recipe | Browse the ideas that come with the app |
| **Estimate prices** | Estimates what a grocery list costs | Use the list without prices |
| **Summarize My Day** and longer reviews | Comments on what you ate | The same totals and charts are in Stats |

The calorie budget, weight trend, streaks, fueling, and stats don't use AI.

## When a request is sent

**Settings → Food → AI & Estimates → Use AI** turns all of this off with one switch. It's on by default. While it's off, no AI model is used, on the phone or off it. A described meal is split up by simple rules and matched against your own log, USDA, and Open Food Facts.

While it's on, most requests are sent when you tap the button for that feature. Three are sent without a separate tap:

- Opening **What should I eat?** asks for Cook ideas, and switching to Buy asks for those.
- Opening **Eat out** again repeats the search for the last area you used.
- Opening the portion screen for a database food with no protein value asks for an estimate, sending the food's name.

## Described meals

On a phone with Apple Intelligence turned on (iOS 26 or later), **Describe Your Meal** starts on the phone:

1. Apple's on-device model splits what you typed into foods and amounts. The text isn't sent anywhere.
2. Each food is matched against your own log first. A food that isn't there is looked up by name in USDA and Open Food Facts.
3. If the result isn't right, you can edit it, or tap **Estimate with Gemini Instead**, which sends the text to Google.

On other phones, the text goes to Gemini when you tap **Build My Meal**. To always use Gemini, turn off **Describe meals on this phone** in **Settings → Food → AI & Estimates**. The meal shortcut in Siri works the same way.

## What is sent

This is what goes to Google. Nothing here is sent by a meal described on the phone.

Each request holds a fixed set of instructions and the few details that feature needs. **[AI prompts](ai-prompts.md)** has the full text of every one, with the parts Steady fills in marked `{like_this}`.

| Feature | Details filled in |
|---|---|
| Describe Your Meal, with Gemini | The text you entered |
| Photo of Food | The photo, scaled down, and any notes |
| Recipe from a Link, Add a recipe | The link, or the recipe's text |
| Estimate Nutrition, Missing protein | The food's name |
| Cook, Buy | The meal and its target, your stores, diet, allergies, and exclusions; for Cook, also your time limit, what you typed, and dishes you rated |
| Eat out | An area name, the meal and its target, the names of foods logged today, and foods you excluded |
| Plan with AI | Meal dates and targets, training near a meal, which mode you use, cooking and work-lunch setup, food preferences, and recipes you've planned, saved, or rated |
| Discover | Titles of public posts, or the recipe you chose, with your diet, allergies, and exclusions |
| Estimate prices | Store names and the items to buy |
| Day and longer reviews | Calorie and protein targets, dates for longer reviews, food names, and nutrition totals |

**If Lab-aware coaching is on** in Settings, Eat out and the reviews also include the values you entered, such as LDL or A1C. It starts off, except that choosing general health in setup turns it on. Nothing is included until you've entered results.

**Never sent to an AI:** your weight or measurements, progress photos, cycle log, Apple Health data, precise location, or name. Your calorie target is worked out from your weight, and Plan with AI says whether you're in weight loss, athlete, or general health mode.

The app also lists its AI prompts under **Settings → Food → AI & Estimates**. Some of the longer ones are shortened there; the [AI prompts](ai-prompts.md) page has them in full.

## Who receives it

Requests go from your phone to Google. Steady has no server, so nothing passes through one, and the developer doesn't see them.

Google's terms for its free service allow it to use what's submitted to improve its products, and allow people to review it after it's been separated from the account and key. They ask you not to submit sensitive or personal information. Paid keys have different terms. See the [Gemini API terms](https://ai.google.dev/gemini-api/terms) and Google's [Privacy Policy](https://policies.google.com/privacy).

## Which key is used

Steady includes a shared key, so these features work without setup. The shared key has limits that everyone using the app counts toward.

You can use your own instead. Requests then go under your Google account and your own limits.

1. Go to [aistudio.google.com/apikey](https://aistudio.google.com/apikey) and sign in.
2. Tap **Create API key** and copy it.
3. Paste it into **Settings → Food → AI & Estimates**.

Clear the field to go back to the shared key. If Google rejects your key, Steady uses the shared one for that request.

### When Gemini is busy

Steady tries other Gemini models. If none answers, a described meal is split into foods on your phone, and each is matched against your own log, USDA, and Open Food Facts. The badge then reads **From databases**, and foods that couldn't be matched are listed. Photos can't be read this way.

Asking about the same meal again reuses the saved answer without sending a request.

### Higher accuracy

This setting uses a larger model for estimates. It's slower and reaches its limits sooner. Recipe links always use the larger model.

## How far to trust the numbers

They're estimates, and they can be wrong. Portion size is the most common reason: "a bowl of pasta" could be 400 calories more or less than yours.

- Each item shows the portion it assumed.
- You can change every number before and after logging it.
- A badge says where the numbers came from: **Looked up**, **Best guess**, or **From databases**.

For exact numbers, use a label, a barcode, or a kitchen scale.

{.next}
Next: [AI prompts →](ai-prompts.md)

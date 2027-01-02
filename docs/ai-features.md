---
title: AI features
summary: Which optional features use AI, what each one sends, and how to do without them.
---

# AI features

{.lede}
These features are optional. They send a request to Google Gemini, except that describing a meal can use Apple's model on your phone instead.

## What uses AI

| Feature | What it does | Without AI |
|---|---|---|
| **Describe Your Meal** | Splits a sentence into foods with their nutrition, with Gemini or [on the phone](#described-meals) | Search, scan a barcode, or enter it yourself |
| **Photo of Food** | Estimates the foods in a picture | The same |
| **Import recipe**, **Recipe from a Link**, sharing to Steady | Turns a recipe into ingredients and nutrition | Steady reads the text by simple rules, and you match foods; or **Create by hand** |
| **Create with AI** | Writes a recipe from a description | **Create by hand** |
| **Estimate Nutrition** | Estimates a food you name | Type the numbers from the label, or photograph it; labels are read on your phone |
| **Missing protein** | Estimates protein when a database entry has none | Enter the food as a custom food |
| **What should I eat?** (Cook, Buy, Eat out) | Suggests meals | Pick from your saved meals and recipes |
| **Plan with AI** | Drafts recipes for several meals | **Choose recipes myself** |
| **Save** in Discover | Fills in a recipe whose page leaves something out, and reads the recipe in a video | Browse everything, and save any dish whose page gives the whole recipe |
| **Your restaurants** | Looks up a menu, or a new item's nutrition and a lighter order | Open the restaurant's own page |
| **Estimate prices** | Estimates what a grocery list costs | Use the list without prices |
| **Summarize My Day** and longer reviews | Comments on what you ate | The same totals and charts are in Stats |

The calorie budget, weight trend, streaks, fueling, and stats don't use AI.

## When a request is sent

**Settings → Food → AI & Estimates → Use AI** turns these off. It's on by default. While it's off, a described meal is split up by simple rules and matched against your own log, USDA, and Open Food Facts.

While it's on, most requests are sent when you tap the button for that feature. Four are sent without a separate tap:

- Opening **What should I eat?** asks for Cook ideas, and switching to Buy asks for those.
- Opening **Eat out** again repeats the search for the last area you used.
- Sharing a recipe to Steady reads it straight away, unless you've chosen **Save it for later**.
- Opening the portion screen for a database food with no protein value asks for an estimate, sending the food's name.

## Described meals

The text goes to Gemini when you tap **Build My Meal**. It judges portions, restaurants, and brands better than a food database does. If Gemini can't answer, your phone [works it out](#when-gemini-is-busy) instead.

To keep the text on your phone, turn on **Describe meals on this phone** in **Settings → Food → AI & Estimates**. It needs Apple Intelligence (iOS 26 or later), and works like this:

1. Apple's on-device model splits what you typed into foods and amounts. The text isn't sent anywhere.
2. Each food is matched against your own log first. A food that isn't there is looked up by name in USDA and Open Food Facts.
3. If the result isn't right, you can edit it, or tap **Estimate with Gemini Instead**, which sends the text to Google.

The meal shortcut in Siri follows the same setting.

## What is sent

This is what goes to Google. Nothing here is sent by a meal described on the phone.

See [AI prompts](ai-prompts.md) for the text of each request.

| Feature | Details filled in |
|---|---|
| Describe Your Meal, with Gemini | The text you entered |
| Photo of Food | The photo, scaled down, and any notes |
| Import recipe, Recipe from a Link, sharing to Steady | The recipe's text or the post's caption. For YouTube, the link |
| Create with AI | What you typed, with your diet, allergies, and exclusions |
| Estimate Nutrition, Missing protein | The food's name |
| Cook, Buy | The meal and its target, your stores, diet, allergies, and exclusions; for Cook, also your time limit, what you typed, and dishes you rated |
| Eat out | An area name, the meal and its target, the names of foods logged today (workout fuel included), and foods you excluded |
| Plan with AI | Meal dates and targets, training near a meal, which mode you use, cooking and work-lunch setup, food preferences, and recipes you've planned, saved, or rated |
| Saving from Discover | The recipe you chose if its page is incomplete, with your diet, allergies, and exclusions. For a video, its link |
| Your restaurants | The restaurant's name and town, or the headline and chain, with the meal and its target, your diet, allergies, and exclusions |
| Estimate prices | Store names and the items to buy |
| Day and longer reviews | Calorie and protein targets, dates for longer reviews, food names, which meal or workout they were part of, and nutrition totals |

**If Lab-aware coaching is on** in Settings, Eat out and the reviews also include the values you entered, such as LDL or A1C. It starts off, except that choosing general health in setup turns it on. Nothing is included until you've entered results.

**Never sent to an AI:** your weight or measurements, progress photos, cycle log, Apple Health data, precise location, or name. Your calorie target is worked out from your weight, and Plan with AI says whether you're in weight loss, athlete, or general health mode.

Blood results are never part of a request from Discover, including restaurant lookups. Discover [matches them on your phone](meal-planning.md#blood-work).

A shorter list is in the app, under **Settings → Food → AI & Estimates**. It summarizes some of the longer prompts and lists Cook and Buy with Plan with AI.

## Who receives it

Requests go from your phone to Google. They don't go through Steady's server, and the developer doesn't see them. The server's only part is handing out the [shared key](#which-key-is-used).

Google's terms for its free service allow it to use what's submitted to improve its products, and allow people to review it after it's been separated from the account and key. They ask you not to submit sensitive or personal information. Paid keys have different terms. See the [Gemini API terms](https://ai.google.dev/gemini-api/terms) and Google's [Privacy Policy](https://policies.google.com/privacy).

## Which key is used

Steady has a shared key, so these features work without setup. Your phone gets it from Steady's server the first time an AI feature needs it, and checks for a new one about once a day when you use AI. That request says nothing about you or what you're asking. The shared key has limits that everyone using the app counts toward.

The key is kept in your phone's Keychain. If the server can't be reached, the last one is used. If your phone has never had one, Steady says so, and you can try again or add your own.

You can use your own instead. Requests then go under your Google account and your own limits.

1. Go to [aistudio.google.com/apikey](https://aistudio.google.com/apikey) and sign in.
2. Tap **Create API key** and copy it.
3. Paste it into **Settings → Food → AI & Estimates**.

Clear the field to go back to the shared key. If Google rejects your key, Steady uses the shared one for that request.

### When Gemini is busy

Steady tries other Gemini models. If none answers, a described meal is split into foods on your phone, and each is matched against your own log, USDA, and Open Food Facts. The badge then reads **From databases**, and foods that couldn't be matched are listed. Photos can't be read this way.

Asking about the same meal again reuses the saved answer without sending a request.

### Higher accuracy

This setting uses a larger model for estimates. It's slower and reaches its limits sooner.

## How far to trust the numbers

They're estimates, and they can be wrong. Portion size is the most common reason: "a bowl of pasta" could be 400 calories more or less than yours.

- Each item shows the portion it assumed.
- You can change every number before and after logging it.
- A badge says where the numbers came from: **Looked up**, **Best guess**, or **From databases**.

For exact numbers, use a label, a barcode, or a kitchen scale.

{.next}
Next: [AI prompts →](ai-prompts.md)

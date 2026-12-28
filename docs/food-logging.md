---
title: Food logging
summary: Six ways to log a meal, the nutrition panel, density colors, and the daily report.
---

# Food logging

{.lede}
Six ways to get a meal into the day, what Steady records about it, and how it grades what you ate.

Food is logged into **meals** — breakfast, morning snack, lunch, afternoon snack, dinner, and dessert — which default to whatever fits the current time of day. Every meal rolls up into whole-day totals.

## The six ways in

| Path | What it does | Best for |
|---|---|---|
| **Barcode scan** | Crosshair reticle that reads only inside the frame; looks in Open Food Facts, then USDA | Packaged food |
| **Database search** | Live search of Open Food Facts (~3 million products, US-first, relevance ranked) | Branded items without the package handy |
| **Saved Meals / Quick Log / Custom** | Re-log a whole saved combo, a starred or recent food, or type the numbers yourself | The things you eat constantly |
| **Describe Your Meal** *(optional AI)* | Type or dictate a sentence; each food comes back as its own estimate | Home cooking, restaurant meals, anything without a label |
| **Photo of Food** *(optional AI)* | Estimates the foods in a picture | When there's no label and it's hard to describe |
| **Recipe from a Link** *(optional AI)* | Paste a recipe page or YouTube URL; reads the ingredients into items with a servings stepper | Cooking from a recipe you found online |

A photo or a recipe link is sent to Google Gemini. A described meal is worked out on the phone where it can be, and otherwise goes to Gemini too. [AI features](ai-features.md) says what each one sends, and [AI prompts](ai-prompts.md) has the full text. The rest don't use AI, except that a database food with no protein value has its protein estimated from its name.

### Describe Your Meal

Type or hit the microphone and say it: *"two eggs, sourdough toast with butter, and a flat white."* You get back separate items, each with its own calories, protein, nutrition panel, and a note about the portion it assumed. Foods that couldn't be matched are listed so you can add them yourself.

On a phone with Apple Intelligence, the sentence is split up on the phone and the numbers come from your own log, USDA, and Open Food Facts. **Estimate with Gemini Instead** sends it to Google if the result isn't right.

Every item is editable before it lands in your day, and you can swipe away anything you didn't actually eat.

### When a barcode isn't found

Choose **Photograph the label**. Steady reads the Nutrition Facts panel on your phone and fills in Custom Food: serving size, calories, protein, carbs, fat, and the rest. It works offline, and the photo isn't sent or kept. Check the numbers, type a name, and add it. Scanning that barcode again brings it straight up.

If a scanned product's numbers don't match its label, tap **Doesn't match the label?** on the portion screen. Yours are used from then on.

You can also photograph a label any time from **Custom Food**. Labels per 100 g work too; set the portion to what you're having.

### Recipe from a Link

Paste a recipe website or a YouTube cooking video. Steady reads the ingredient list — for videos, it uses the description and top comments too, since that's usually where exact quantities end up — and breaks the **whole recipe** into ingredients with nutrition for each.

Then it asks **how many servings you ate**, and scales every number to match.

If a link can't be read, Steady says so. Short videos often can't be.

## What gets recorded

Besides calories and protein, every logged food has:

carbohydrates · fat (including saturated and trans) · cholesterol · sodium · fiber · sugars (including added) · potassium · calcium · iron

**Portions.** Change the portion and every number scales with it.

**Everything stays editable.** Tap any logged food to fix its name, move it to a different meal, change the portion, or correct a single nutrient by hand. Swipe to delete. Changes save immediately.

**From MyFitnessPal.** Its export can be [brought in](integrations.md#history-from-other-apps).

**Copy to several days.** In a day's log, tap **Select**, pick foods, then **Copy**. Turn on **Several days** and tap each day on the calendar.

## Calorie-density colors

Every food gets a colored dot, computed locally from calories ÷ grams:

- 🟢 **Green** — under 1 cal/g. Vegetables, fruit, broth soups, most lean protein. Physically filling for very few calories.
- 🟠 **Orange** — 1 to 2.4 cal/g. Most cooked dishes, bread, lean meats.
- 🔴 **Red** — above 2.4 cal/g. Oils, nuts, cheese, chocolate, most snack food. Easy to eat a lot of calories without noticing.

The color shows how filling a food is for its calories, not whether it's good for you. Olive oil and almonds are red.

## The Nutrition Report

The report covers:

- **Macro split** — how your calories divided across protein, carbs, and fat
- **Your carb and fat goals**, if you [set them](calorie-budget.md#your-own-carbs-fat-and-days)
- **Keep under** — sodium, saturated fat, added sugar against FDA reference limits
- **Get enough** — fiber, protein, potassium, calcium, iron against daily goals
- **Density mix** — how much of the day was green, orange, and red
- **Per-meal breakdown** — the calories in each meal

If you've opted into [blood work tracking](tracking-and-stats.md), the relevant limits tighten to match the markers you're trying to move.

## Grounding badge

An estimate carries a badge that says where its numbers came from. When you use Gemini and name a brand or restaurant, Steady also asks with Google Search switched on, if the key allows it.

- **Looked up** *(green)* — the request ran with web search
- **Best guess** *(orange)* — the model estimated it without looking anything up
- **From databases** — Gemini wasn't used; the foods were matched in your log, USDA, and Open Food Facts

Any of them can be wrong. Check the portion it assumed, and edit it if yours was different.

{.next}
Next: [AI features →](ai-features.md)

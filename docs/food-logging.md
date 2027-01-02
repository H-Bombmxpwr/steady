---
title: Food logging
summary: Six ways to log a meal, the nutrition panel, density colors, and the daily report.
---

# Food logging

Food is logged into **meals** — breakfast, morning snack, lunch, afternoon snack, dinner, and dessert — which default to whatever fits the current time of day.

## The six ways in

| Path | What it does | Best for |
|---|---|---|
| **Barcode scan** | Crosshair reticle that reads only inside the frame; looks in Open Food Facts, then USDA | Packaged food |
| **Database search** | Live search of Open Food Facts (~3 million products, US-first, relevance ranked) | Branded items without the package handy |
| **Saved Meals / Quick Log / Custom** | Re-log a whole saved combo, a starred or recent food, or type the numbers yourself | Things you eat often |
| **Describe Your Meal** *(optional AI)* | Type or dictate a sentence; each food comes back as its own estimate | Home cooking, restaurant meals, anything without a label |
| **Photo of Food** *(optional AI)* | Estimates the foods in a picture | When there's no label and it's hard to describe |
| **Recipe from a Link** *(optional AI)* | Paste a link, a caption, or the whole recipe; check it, save it, and say how many servings you had | Cooking from a recipe you found online |

A photo or a recipe's text is sent to Google Gemini, and so is a YouTube link. A described meal goes to Gemini too, unless you choose to have it worked out on the phone. See [AI features](ai-features.md). The rest don't use AI, except that a database food with no protein value has its protein estimated from its name.

### Describe Your Meal

If you've added [your restaurants](meal-planning.md#your-restaurants), their names show under the box. Tap one to say where the meal came from.

Type or hit the microphone and say it: *"two eggs, sourdough toast with butter, and a flat white."* You get back separate items, each with its own calories, protein, nutrition panel, and a note about the portion it assumed. Foods that couldn't be matched are listed so you can add them yourself.

Gemini does the estimating. If it can't answer, or you've turned on [**Describe meals on this phone**](ai-features.md#described-meals), the sentence is split up on your phone and the numbers come from your own log, USDA, and Open Food Facts.

Tap an item to edit it, or swipe to remove it.

### When a barcode isn't found

Choose **Photograph the label**. Steady reads the Nutrition Facts panel on your phone and fills in Custom Food: serving size, calories, protein, carbs, fat, and the rest. It works offline, and the photo isn't sent or kept. Check the numbers, type a name, and add it. Scanning that barcode again brings it straight up.

If a scanned product's numbers don't match its label, tap **Doesn't match the label?** on the portion screen. Yours are used from then on.

You can also photograph a label any time from **Custom Food**. Labels per 100 g work too; set the portion to what you're having.

### Recipe from a Link

Paste a recipe website, an Instagram or TikTok post, a YouTube cooking video, or the recipe's text. Steady reads it, and you check the ingredients, amounts, and servings before saving.

**Save & Log** adds it to your recipes, then asks **how many servings you ate**.

If a link can't be read, Steady says why and keeps the link while you paste the text. [Adding a recipe](meal-planning.md#adding-a-recipe) covers the rest, including sharing straight from another app.

## What gets recorded

Besides calories and protein, every logged food has:

carbohydrates · fat (including saturated and trans) · cholesterol · sodium · fiber · sugars (including added) · potassium · calcium · iron

**Portions.** Changing the portion scales the nutrition.

**Editing.** Tap any logged food to fix its name, move it to a different meal, change the portion, or correct a single nutrient by hand. Swipe to delete. Changes save immediately.

**From MyFitnessPal.** Its export can be [brought in](integrations.md#history-from-other-apps).

**Copy to several days.** In a day's log, tap **Select**, pick foods, then **Copy**. Turn on **Several days** and tap each day on the calendar.

## Calorie-density colors

Every food gets a colored dot, computed locally from calories ÷ grams:

- 🟢 **Green** — under 1 cal/g. Vegetables, fruit, broth soups, most lean protein. Filling for few calories.
- 🟠 **Orange** — 1 to 2.4 cal/g. Most cooked dishes, bread, lean meats.
- 🔴 **Red** — above 2.4 cal/g. Oils, nuts, cheese, chocolate, most snack food.

The color shows how filling a food is for its calories. It doesn't rate how healthy it is; olive oil and almonds are red.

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

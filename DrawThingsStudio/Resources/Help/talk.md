---
title: Talk to the studio
order: 12
---

# Talk to the studio

Say a change in plain words — "warmer", "less busy", "try 4 seeds", "make it portrait" — and your local LLM proposes the exact settings to change. You see every change as **old → new** before anything happens, then choose what to do with it.

## Opening it

In the Focus Room, press **⌘L** or click the speech-bubble button in the canvas toolbar. A slim bar appears at the foot of the canvas. Type a change and press **Return**, or click one of the chips under the field: **warmer**, **less busy**, **4 seeds**, **portrait**.

While the model thinks, the bar shows which model it asked and a running count of seconds. **Stop** cancels the request. **Esc** closes the bar.

The bar only shows in View mode. Opening it from Paint, Crop or Color draw switches back to View first.

## The proposal card

When the reply comes back, a card shows:

- **What the model said** it changed, in one line.
- **Each setting it changes**, old value struck through, new value beside it.
- **The prompt before and after**, if it rewrote the prompt or negative prompt.
- **Anything it couldn't do as asked**, in plain words: a value outside the drawer's range is clamped ("Text Guidance 35 is outside 0.5–20, so it was set to 20"), and a setting Talk can't change is dropped and named.

Then pick one:

- **Render** (or **Render 4** when it set 4 renders) applies the changes and starts Generate. **⌘Return** does the same.
- **Apply without rendering** applies the changes and stops there.
- **Cancel** drops the proposal. Nothing changes.

Nothing is applied or rendered until you press one of the first two.

The card always compares against your settings as they are *now*. If you change something by hand while the model is thinking, your edit stays, and the card lists only what Talk would still change.

## After applying

- Talk applies its changes the same way a recipe load does, so you can undo them the same ways. See **Recipes, change list & Undo** in Help.
- Every setting Talk changed is marked in amber: an amber ring on its Recipe chip, a dot on its section's header, a tint on its row, and an amber border round the prompt box. A mark disappears as soon as you change that setting yourself, or when you ask Talk for something new.

## What it can change

Steps, Text Guidance, Shift, Strength, Sampler, Seed (a number, or random), Seed Mode, Hires Fix, size and aspect ratio, the number of renders, the weight of a LoRA that's already loaded, and the prompt and negative prompt.

"4 seeds" means **4 renders**: Generate runs four times, each with its own seed.

It never changes the model, and never adds or removes a LoRA. Shift can't be set while Resolution Dpt. Shift is on, because Draw Things ignores it then.

## Which LLM it asks

Talk uses the LLM you've picked in **Settings ▸ LLM Assist** — the same one Assist uses — and nothing else. Nothing goes to an online service unless that's what your preset points at.

- **"Can't reach …"** — the server didn't answer. Check it's running, or pick another preset in Settings (the message has a link).
- **"… didn't answer within 3 minutes"** — the model is loading, or thinking at length. Thinking models can take one to two minutes per request; a smaller model is much quicker.
- **"The model didn't answer with settings"** — the reply had nothing Talk could use. Try rewording, or a larger model.

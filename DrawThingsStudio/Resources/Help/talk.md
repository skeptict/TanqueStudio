---
title: Talk to the studio
order: 5
---

# Talk to the studio

Say a change in plain words — "warmer", "less busy", "try 4 seeds", "make it portrait" — and your local LLM proposes the exact settings to change. You see every change as **old → new** before anything happens, then choose what to do with it.

## Opening it

In the Focus Room, press **⌘L** or click the speech-bubble button in the canvas toolbar. A slim bar appears at the foot of the canvas. Type a change and press **Return**, or click one of the chips under the field: **warmer**, **less busy**, **4 seeds**, **portrait**.

While the model thinks, the bar shows which model it asked and a running count of seconds. **Stop** cancels the request. **Esc** closes the bar.

The bar only shows in View mode. Opening it from Paint, Crop or Color draw switches back to View first.

## Letting it see the render

Talk normally works from your words and settings alone. To have it look at the picture as well, click the **eye** at the left of the field. While it's on, a small thumbnail beside it shows exactly what will be sent: the image on the canvas, or the frame on screen when you're scrubbing a video. The next ask sends that image with your words, so "less busy" or "fix the lighting" is judged against what's actually there.

- The eye starts **off** each time you open the app, and is disabled when the canvas is empty.
- With an image on the canvas, an extra chip appears: **improve this?** turns the eye on and asks what would improve the picture.
- The card then shows the thumbnail with **Looked at the render**. If the server can't confirm the model reads images, it says **Sent the render with this ask** instead.

It needs a **vision model**, such as qwen3-vl, gemma3 or llava. With an Ollama preset, Talk asks Ollama whether the model can see images: if it can't, the eye is greyed out and says so, and no image is sent. Other servers don't say, so the eye stays available. If such a model refuses the picture, Talk says the model "can't look at images" and offers **Ask without the image** (the same words, no picture) or **Settings…**.

Sending an image makes each ask slower: qwen3-vl takes over a minute when it thinks first. The image goes only to your preset's server, like the words.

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

**Local Code** (from the makers of Draw Things) needs its server turned on in Local Code first. It always answers with the model chosen there, whatever model is picked in Tanque Studio. It needs no API key.

- **"Can't reach …"** — the server didn't answer. Check it's running, or pick another preset in Settings (the message has a link).
- **"… didn't answer within 3 minutes"** — the model is loading, or thinking at length. Thinking models can take one to two minutes per request; a smaller model is much quicker.
- **"The model didn't answer with settings"** — the reply had nothing Talk could use. Try rewording, or a larger model.
- **"… can't look at images"** — the eye was on and the model refused the picture. Use **Ask without the image**, or pick a vision model in Settings.

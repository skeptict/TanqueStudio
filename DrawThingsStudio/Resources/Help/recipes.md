---
title: Recipes, change list & Undo
order: 3
---

# Recipes, change list & Undo

The **Recipe** section sits near the top of Generate's settings drawer, between *Assist* and *Model*. It shows how your settings differ from what Draw Things recommends for the selected model, keeps your own recipes, and shows what any load will replace before it does.

## What differs

Tanque Studio compares your settings with the recommended ones for the model: the matching built-in recipe or Draw Things preset, otherwise Draw Things' defaults.

- Each setting that differs is a **chip**. The rest are folded under **N at recommended**; click it to see them.
- A setting on **auto** counts as recommended. On some models auto sends the opposite value — CFG Zero\* on a Turbo model, Resolution Dpt. Shift on FLUX — and it still matches, because auto is what Draw Things would pick.
- When nothing differs, the section says **Everything is at the recommended settings.**

Click a chip to see **Now** and **Recommended** side by side. From there you can edit the value in place, reset it to the recommended one, or open the drawer section the setting lives in.

## Your recipes

- **Save…** stores the current settings as a recipe under a name you choose.
- **Paste as Recipe…** saves a config you copied in Draw Things, without changing Generate's settings. If the config has a fixed seed, the recipe keeps it, and says so before you save.
- **Your recipes** loads one, or deletes one after asking. Deleting also removes it from the "Use a recipe…" menus in the Render Queue and Story Studio.
- **More** lists your Draw Things configs (pick `custom_configs.json` once) and Draw Things' own presets, which are kept up to date.
- **Choose Recipe…** in *Parameters* shows all three lists together, with search. **Use a recipe…** in Story Studio and the Render Queue, and **Assign…** in Cast & Staging, offer the same three.
- StoryFlow's `#config` variables are the same recipes: one you add there appears here, and the other way round.
- A recipe with a fixed seed locks the seed when it loads.

After a load, the section says where the settings came from: **From recipe "…"**, **From your Draw Things config "…"**, **From Draw Things preset "…"**, or **From a recipe since deleted**. Once you change something by hand it reads **Edited in Generate**.

## Where a recipe's model is

Recipes are marked with where Tanque Studio found their model:

- **On this server** — the connected Draw Things has it.
- **On DT+** — it isn't on this server, but Draw Things' cloud has it. It renders correctly only if **Bridge Mode is on** in Draw Things. Tanque Studio can't see that setting, so check it there. Your DT+ plan may also limit what you can render.
- **Not found on either** — Draw Things may render with a different model and say nothing.
- **Not on this server** — DT+'s list couldn't be checked.

The mark is about the main model, not LoRAs. No mark means nothing could be checked. Tanque Studio asks Draw Things' cloud for its list at most once a day, without your account, and never changes a recipe's model itself. In the Render Ledger, a render whose model was only on DT+ reads **ok if via DT+**.

## The change list

Anything that loads settings into the drawer first shows **This replaces N settings**, with each old and new value, before it touches anything:

- loading a recipe, a Draw Things config or a Draw Things preset;
- **Choose Recipe…** → **Load**;
- **Paste Config from DT**;
- Assist's **Config** and **Both**. Both puts Assist's prompt in only after you press **Replace**.

**Cancel** leaves everything as it was. **Replace** applies the change. When a load would change nothing, there's no list; a toast says **Already matches**.

Send to Generate from another screen (Project Browser, Story Studio, the Style Browser, Labs → Library) skips the list, since sending *was* the choice. It switches to Generate at once and says what it replaced, for example **Replaced 7 settings from Project Browser**.

## + Parameter

**+ Parameter** finds any Draw Things setting by name.

- A setting Generate already has a control for opens its section in the drawer.
- The 41 settings Generate had no control for are added as chips at their recommended value: CLIP Skip, TeaCache and its settings, the upscaler, separate CLIP-L, OpenCLIP-G and T5 text, and more. ControlNet isn't included.
- Remove one from its chip. These settings travel with your images' metadata, saved recipes, Copy and Paste Config for Draw Things, the Render Queue and Story Studio.

## Undo

Every load and every Send to Generate can be taken back:

- **The toast** — after a Replace or a send, a toast at the foot of the drawer says what was replaced, with **Undo**. It stays for 30 seconds.
- **Edit ▸ Undo (⌘Z)** — the same change is on the window's undo list, named for what it was: **Undo Send to Generate**, **Undo Load …**, **Undo Paste Config from DT**. It works after the toast has gone, several steps back, until you quit.
- **Edit ▸ Redo (⇧⌘Z)** puts the change back.

Undo restores your settings, and for a send also the prompt, negative prompt and img2img source. Using the toast's Undo takes that step off the Edit menu, so nothing is undone twice.

Settings you change by hand after a load aren't separate undo steps: undoing the load rolls them back too, and Redo restores them.

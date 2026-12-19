# Tanque Studio 0.9.65

**A recipe drawer, a render ledger, and a top-bar view of what's rendering.** Generate's drawer
shows only what differs from Draw Things' recommended settings, reaches every Draw Things setting,
and shows what a load will replace before it does. Labs → Ledger records every render the app
makes and flags the ones that came back wrong. The top bar shows what's rendering now and how long
it has left.

If you're on 0.9.54 or later, **Tanque Studio → Check for Updates…** finds this version. On 0.9.53
or earlier, download it from the releases page.

## Recipe drawer

- **What differs:** a new **Recipe** section, between Assist and Model, compares your settings with
  what Draw Things recommends for the model: the matching built-in recipe or Draw Things preset,
  else Draw Things' defaults. Each setting that differs is a chip. The rest sit under a collapsed
  "N at recommended" list.
- **Chips:** click one to see the current and recommended values, edit it in place, reset it, or
  open the drawer section the setting lives in.
- **Recipes:** **Save…** stores the current settings as a recipe. **Your recipes** loads one, or
  deletes one after asking. **More ▾** lists your Draw Things configs and the Draw Things presets.
- **A change list before every load:** loading a recipe, a preset or one of your configs, Choose
  Config… → Apply, and Paste Config from DT first show "This replaces N settings", with each old and
  new value. Replace, then **Undo** in the toast if you change your mind.
- **+ Parameter** finds any of Draw Things' settings by name. A setting Generate already has opens
  its section. The 41 Generate had no control for are added as chips at their recommended value:
  CLIP skip, TeaCache and its settings, the upscaler, separate CLIP-L, OpenCLIP-G and T5 text, and
  more. ControlNet isn't included.
  - These settings travel with your images' metadata, saved recipes, Copy and Paste Config for Draw
    Things, and through the Render Queue and Story Studio.
- **Behaviour change:** a fixed seed is part of a recipe, so loading a recipe that has one locks
  the seed.

## Send to Generate

- Sending settings to Generate from the **Project Browser**, **Story Studio**, the **Style Browser**
  or **Labs → Library** still switches to Generate at once. Generate now says what it replaced, for
  example "Replaced 7 settings from Project Browser", with **Undo**. Undo puts back your settings,
  prompt, negative prompt and img2img source.
- **Assist's Config and Both** show the same change list as the drawer's loads. Both puts Assist's
  prompt in only after you press Replace.
- The **"panel config doesn't match the displayed image"** warning now counts the new Draw Things
  settings too. Images saved by this version record them, so the warning can vouch for them later.

## Render ledger

- **Labs → Ledger** lists every Draw Things render the app makes, from every section: Generate,
  inpainting, the Render Queue, StoryFlow, Story Studio and the Style Browser.
- Each row shows what was asked, what came back, and how long each stage took.
- **Flags** mark a render that came back different from what was asked:
  - extra or missing images;
  - a clip shorter than Draw Things' frame grid allows;
  - the wrong size;
  - a model the server doesn't list;
  - an empty result, a timeout or an error.
- Select a row to see its thumbnail and stages, reveal the file in Finder, send its settings to
  Generate, copy the config for Draw Things, or go to the section that made it.
- The ledger keeps your last 1,000 renders, in its own files outside the app's database.

## Activity strip

- While anything renders, the top bar shows what's running, what's queued behind it, a progress
  bar and the time left.
- The time left comes from your past renders of the same model and size. A health line says
  whether the render is still moving, quiet but normal, or making no progress.
- Click the strip for a card per render and **Open Ledger**. Renders flagged since you last opened
  the Ledger show in amber.
- When nothing is rendering, the strip disappears.

## Render Queue

- A Prompt or Negative Prompt axis can now hold multi-paragraph values. Put a line of just `---`
  between them. An axis without one still reads one value per line, so your saved queues mean what
  they did.

## Fixes

- **Send to Generate no longer keeps LoRAs the render didn't use.** From the Project Browser or
  Story Studio, sending a render made without LoRAs left Generate's previous LoRAs in place. Two
  Krea 2 LoRAs ended up on a Moss Image config that never had them. The send now clears them, and
  its Undo puts them back.

## Known issues

- Text copied out of the change list can carry invisible zero-width spaces after the underscores in
  long LoRA names. They're there so long names wrap. Paste into a plain-text editor to strip them.

## Checked before release

- Test suite: 1014 run, 8 skipped (live-server tests), 0 failures. Third-party notices unchanged.
- **Recipe drawer, checked in the app:**
  - the chips against the recommended settings, and the Steps popover;
  - Save…, More ▾ with your configs and the presets submenu;
  - the change list's Cancel, Replace and Undo; Choose Config… → Apply;
  - deleting a recipe after the confirmation;
  - + Parameter search, adding settings, the upscaler text field, "No effect while TeaCache is
    off", Remove, and the settings surviving a relaunch.
- **Send to Generate, checked in the app:**
  - Project Browser: "Replaced 8 settings", with Undo restoring everything. With a LoRA in
    Generate, sending a render that used none cleared it, and Undo brought it back.
  - Style Browser: "Replaced 5 settings", with Undo.
  - Assist Config and Both, including Cancel.
  - The mismatch warning with a Draw Things PNG and CLIP Skip set in the panel.
- **Render ledger and activity strip, checked in the app:** the Ledger; the strip, its popover,
  Open Ledger, the strip going away when the queue ends, and the window's minimum width (unchanged).
  The `---` separator read two multi-paragraph prompts as two values.
- **Not checked:**
  - VoiceOver and Reduce Motion in the new drawer section.
  - Choosing from a choice pop-up in a chip (it couldn't be opened from the background).
  - Paste Config from DT through the change list.
  - Send to Generate from Story Studio and the Library (the same code as the Project Browser's),
    and Undo after the drawer's own Send Config and Send All.

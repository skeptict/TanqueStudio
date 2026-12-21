# Tanque Studio 0.9.66

**Talk to the studio, and Undo that lasts.** Press ⌘L over the canvas, say a change in plain
words — "warmer", "less busy", "4 seeds" — and see exactly which settings it would change before
anything renders. Talk can look at the render, too. Recipe loads and sends to Generate now go on
**Edit ▸ Undo**, and StoryFlow's `interrogate` runs on your own LLM.

If you're on 0.9.54 or later, **Tanque Studio → Check for Updates…** finds this version. On 0.9.53
or earlier, download it from the releases page.

## Talk to the studio

- **⌘L** (or the new button on the canvas toolbar) opens a slim bar over the Focus Room canvas.
  Type a change, or tap a chip: **warmer**, **less busy**, **4 seeds**, **portrait**.
- Your LLM preset — the one Assist uses — proposes exact settings changes. A card lists each one as
  old → new, the prompt before and after, and anything that was clamped or dropped.
- Nothing happens until you choose **Render**, **Apply without rendering**, or **Cancel**. The card
  is worked out against Generate as it is when you press, so edits you make while the model thinks
  survive, and what it lists is what lands.
- Apply has the same toast **Undo** and **Edit ▸ Undo** as a recipe load. Changed settings get an
  amber mark in the drawer until you change them again or ask something new.
- **The eye** sends the image on the canvas with your words, so "less busy" or "fix the lighting" is
  judged against the actual picture. It's off by default. A thumbnail shows exactly what goes.
  **improve this?** turns it on and asks what would improve the render.
- With an Ollama preset, Talk checks once per model whether it can read images. If it can't, the
  eye is disabled and says why. The card says *Looked at the render* when the model is known to see
  images.
- If the LLM can't be reached, the bar names the preset and links to Settings. A new Help topic
  covers it all.
- **Thinking models are slow:** a model like qwen3-vl can think for 60–90 seconds before it
  answers. Talk waits up to 3 minutes, and **Stop** is always there.

## Undo for loads and sends

- Loading a recipe, a preset or one of your configs, **Choose Config… → Apply**, **Paste Config from
  DT**, **Send All**, and **Send to Generate** from any section now go on the main window's undo
  list, named for what they were ("Undo Send to Generate", "Undo Load …").
- **⌘Z** reaches them after the toast has gone, several steps back. **⇧⌘Z** redoes them.
- The toast now stays **30 seconds** instead of 10. Using its Undo takes the step off the list, so
  nothing is undone twice.
- **Behaviour note:** settings left on "auto" (CFG Zero*, Res. Dpt. Shift, T5) count as matching the
  recommended setting in the recipe drawer, even where the model turns them on.

## StoryFlow

- **`interrogate` runs in Tanque Studio.** It asks your LLM preset a question about the canvas image
  and appends the answer to the prompt, as Draw Things' own pipeline does. It's in the add-step
  menu's Prompt group. It needs a model that can see images.
- With an Ollama preset, a run's first `interrogate` checks whether the model can see images. If it
  can't, the step is skipped with a log line naming the model, rather than appending an answer made
  up from the words alone. Other servers are asked as before.
- The `enhance` and `interrogate` cards now say which LLM answers them in Tanque Studio and which in
  Draw Things.

## Help

- New topics: **⌘K command bar**, **Recipes, change list & Undo**, **Render Ledger & activity strip**,
  and **Talk to the studio**. **Pattern source** is covered in the img2img & Moodboard topic. Help
  now has 15 topics.

## Fixes

- **Labs → Library no longer freezes when you add a folder.** The scan read every file on the main
  thread, so the window hung until it finished. It now runs in the background, in parallel.
- **The Settings… link** in Assist's and Talk's can't-reach-the-LLM messages opens Settings again.
  It had done nothing since an earlier layout change. Back from Settings with another model, Talk no
  longer shows the old error naming the old model.
- **Story Studio's Setting picker** is readable on the dark panel.

## Known issues

- Talk's toast counts a prompt change as one of the "settings" it replaced.
- Text copied out of the change list can carry invisible zero-width spaces after the underscores in
  long LoRA names. Paste into a plain-text editor to strip them.

## Checked before release

- Test suite: 1078 run, 14 skipped (live-server tests), 0 failures. Third-party notices unchanged.
- **Talk, in the app with a qwen3-vl preset:** "4 seeds" (Renders 1 → 4), "portrait" (1408×768 →
  768×1408), "warmer", and "warmer, and cfg 3" with the toast Undo restoring both; the marks; ⌘L
  and Esc; the eye, its thumbnail and the chips; "warmer" on an empty prompt proposing a prompt from
  the image alone; *Looked at the render*; VoiceOver reading the eye. The Settings… link and the
  model shown in the bar after changing it.
- **Undo, in the app:** Send All → toast for 30 s → Edit ▸ Undo restored settings and prompt; Redo;
  ⌘Z order with typing in between; the toast's Undo removing its step.
- **StoryFlow, in the app:** a workflow rendered an apple on a blue table and `interrogate` logged
  "Apple on blue table", with the image check passing.
- **Library:** a folder that took about a minute to index; the app stayed responsive throughout.
- **Help:** all 15 topics listed, and the new ones read in the Help window.
- **Not checked:**
  - Talk's "can't see images" eye and its "can't look at images" card, and StoryFlow skipping
    `interrogate` for a model that can't see images. Covered by unit tests only: the test machine's
    Ollama has no text-only model.
  - That Edit ▸ Undo reads "Undo Talk …" when no text box has focus.
  - Undo after a Send to Generate from the Project Browser, Library, Style Browser or Story Studio
    (the same code as Send All).
  - VoiceOver on the toast's Undo hint.
  - Library scanning a very large folder (100,000 files).

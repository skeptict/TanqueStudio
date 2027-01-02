# Tanque Studio 0.9.72

**Tiled Decoding works again, StoryFlow opens projects from newer Editors, and video steps know which lengths each model accepts.**

If you're on 0.9.54 or later, **Tanque Studio → Check for Updates…** finds this version. On 0.9.53
or earlier, download it from the releases page.

## Before you update

- If you're coming from 0.9.68 or earlier, the first launch upgrades your gallery, after copying it to
  `Application Support/TanqueStudio/StoreBackups` inside the app's container. **Don't open the gallery
  in 0.9.68 or earlier afterwards.** Updating from 0.9.69, 0.9.70 or 0.9.71 changes nothing in its format.
- If you save an LLM preset for **Local Code**, don't go back to 0.9.71 or earlier afterwards. Older
  versions can't read that preset, show no LLM presets at all, and overwrite the list if you save there.

## Fixed

- **Renders with Tiled Decoding on came back small and blurry** in 0.9.69, 0.9.70 and 0.9.71. The app
  was sending a tile size of 0, so Draw Things returned only a preview. Tiled Diffusion's sizes had the
  same fault and are fixed too.
- **LTX and H3 clips were missing their bottom row of pixels.** A 640×384 clip came back as 640×383.
- **Running a StoryFlow workflow a second time could crash the app.**

## StoryFlow (Labs)

### Projects from newer Editors

- Projects from the December 2026 StoryFlow Editor open. Steps, values and fields Tanque Studio
  doesn't recognise stay in the list, are skipped when you run, and are written back unchanged when
  you save.
- Steps switched off in the Editor show as **Off**, and aren't run or exported. A group's steps run in
  place.
- Before a run, StoryFlow tells you which steps it will skip.
- Each workflow keeps its own file's shortcuts.
- A file that won't open now says why.

### Video lengths

- **Video Frames** offers the lengths Wan, LTX and H3 accept, with the seconds beside them. You can
  still type any number; if it doesn't fit, the step names the nearest ones that do.
- **Frames by Dialog** uses the model's own frame rate for Wan and H3, and lands on a length they accept.
- FastH3 is treated as H3 everywhere, so its clips play at 24 fps.

### Smaller steps

- New **Prefix** step, which puts text in front of the prompt.
- Each **Save Image** step in a loop can have its own start number.
- Folder steps can **loop**, play **once**, **shuffle** or pick at **random**.
- Moodboard Weights has eight slots.

## Story Studio

- **⌘K → Letter This Page** opens the last page you were on, ready for balloons.

## LLM Assist

- **Local Code**, from the makers of Draw Things, is a new provider. Turn on its server in Local Code
  first. It needs no API key, and always answers with the model chosen there.

## Known issues

- StoryFlow keeps these Editor steps but doesn't run them: Selectors, Swap Image, Swap Moodboard, Get,
  Save Area and Depth to Moodboard. Wildcards set to menu or combobox go through their options in order
  instead of asking.
- **Canvas to Moodboard** in StoryFlow uses only an image you generated, not one you loaded.
- **Cast & Staging** still estimates clip lengths with LTX timing.
- Draw Things can quietly use a different model when the one you picked isn't available to it. With
  Bridge Mode on, that includes models that are on your server but not on DT+, and Tanque Studio
  doesn't warn about that case yet.
- A clip inside the app's own folder may look black in Finder's Quick Look. The movie itself is fine:
  copy it somewhere else, or set your own image folder in Settings.

## Checked before release

- Test suite: 1298 passed, 14 skipped (live-server tests), 0 failures.
- **In the app, through DT+:** an H3 clip with Tiled Decoding on came back with all 56 frames at
  512×512, and an LTX clip with all 57 at 640×384. A StoryFlow loop with a start number and a shuffled
  folder ran correctly.
- Local Code: Test Connection, Assist and Talk.
- **Not checked:**
  - A render with Tiled Diffusion on. Its sizes are covered by tests only.
  - FastH3 clips. DT+ mostly returned nothing for the version we tried, even without Tanque Studio.
  - Letter This Page with no pages yet, or after switching between open projects.
  - Intel Macs and macOS 14.

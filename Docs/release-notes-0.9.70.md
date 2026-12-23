# Tanque Studio 0.9.70

**Compare images side by side, and recipes that keep up with Draw Things.**

If you're on 0.9.54 or later, **Tanque Studio → Check for Updates…** finds this version. On 0.9.53
or earlier, download it from the releases page.

## Before you update

If you're coming from 0.9.68 or earlier, the first launch upgrades your library, after copying it to
`Application Support/TanqueStudio/StoreBackups` inside the app's container. **Don't open the library
in 0.9.68 or earlier afterwards.** Updating from 0.9.69 changes nothing in the library's format.

## Compare

- **The Compare board** puts 2 to 16 images side by side, arranged by what differs: a sweep of
  strength by seed becomes a grid, and each image is labelled with only what sets it apart.
- **Open it from** Generate's filmstrip (⌘-click images, then **Compare**), the Render Queue
  (**Compare Results**), the Style Browser (⌘-click rendered cards, then **Compare**), or ⌘K.
- **Zoom and pan** move every image together. **A / B** flips two images in the same place: press
  Space, and Esc to go back.
- **Pick and reject** with P and X. **Send to Generate** loads an image's settings with its seed;
  **More Like This** loads them with a new seed and four renders. Neither starts a render.
- **Delete Rejected…** asks first, says how many Story Studio scenes use the images, and moves the
  files to the Trash.

## Recipes

- **Draw Things' presets stay current.** They're downloaded from Draw Things' own list, at most once
  a day, so new models such as Qwen Image 2.1 appear without an app update. The recommended settings
  in the recipe drawer come from the same list.
- **Paste as Recipe…** saves a config you copied in Draw Things, without changing what's in Generate.
- **One list everywhere.** "Saved configs" are now called recipes, and Generate, the Render Queue,
  Story Studio and Cast & Staging all offer the same ones.

## Models on DT+

- Recipes are marked **On this server**, **On DT+ (needs Bridge Mode)** or **Not found** on either.
- A warning about a missing model now says whether DT+ has it. Draw Things doesn't tell other apps
  whether Bridge Mode is on, so the app always says "if". It never switches your model for you.
- To do this, the app asks Draw Things' cloud server for its file list at most once a day. The
  request carries no account, shared secret, prompt or settings.

## Fixes

- **Cancelling a render** no longer says "Generated", and the Cancel button keeps its normal size
  and stays readable while a render runs.
- **StoryFlow's import of `custom_configs.json`** no longer skips every config.
- **New installs** no longer list the built-in recipes twice. Exact duplicates in an existing library
  are removed once.

## Known issues

- Video clips can't be compared.
- Panels marked *re-render* can't be rendered from the page yet.
- A page image with several panels in it isn't split up for you. Help has two ways to use one.
- Talk's toast counts a prompt change as one of the "settings" it replaced.
- Text copied out of the change list can carry invisible zero-width spaces after the underscores in
  long LoRA names. Paste into a plain-text editor to strip them.

## Checked before release

- Test suite: 1213 passed, 14 skipped (live-server tests), 0 failures.
- **In the app, against a live Draw Things server:** recipes, the DT+ labels, a render with a model
  only DT+ has, cancelling and finishing a render, and the Compare board from the
  filmstrip and the Render Queue, with More Like This.
- **Not checked:**
  - ⌘K's Compare command. It has tests.
  - Delete Rejected was opened in the app but not confirmed. It uses the same delete as the gallery,
    and has a test.
  - The reworded model notices in StoryFlow, Story Studio, Style Browser and Pages. They have tests.
  - Intel Macs and macOS 14.

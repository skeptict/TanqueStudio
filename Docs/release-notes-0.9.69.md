# Tanque Studio 0.9.69

**Lettering for your comic pages.** Story Studio's Pages editor can now add balloons, captions and
sound effects, translate them, and have an image model paint them into the art.

If you're on 0.9.54 or later, **Tanque Studio → Check for Updates…** finds this version. On 0.9.53
or earlier, download it from the releases page.

## Before you update

This version adds to the app's library database. The first launch copies your library to
`Application Support/TanqueStudio/StoreBackups`, inside the app's container, before changing it.
**Don't open the library in 0.9.68 or earlier afterwards.** An older version doesn't know about
lettering, and could drop it or reset the library.

## Lettering

- **Letter mode** in the page editor adds speech, thought, caption and sound-effect balloons. They
  stay editable and never change the image. A project-wide style sets fonts, sizes and colours, and
  any balloon can differ.
- **From Script…** turns a pasted lettering block, or the scenes' Narrator and Dialogue, into
  balloons.
- **Languages.** Translate with your LLM or by hand, or send a strings file to a translator and
  import it back. Switch the page between languages, and export a folder for each. Right-to-left
  text is supported.
- **Paint with Model…** has an edit model (FLUX.3 Klein recommended) paint the balloons, or a sign or
  sound effect you describe, into the art. Every result is a new take, one per language, and only
  the lettered area changes.
- **Lettering package** exports clean art plus the lettering as data, for a reader app.

## Removing and deleting images

- **In Pages,** right-click a panel, or select it and press Delete, to empty it. Right-click a take
  to remove it from its scene. Right-click an image in the gallery to delete it.
- **Deleted images go to the Trash** instead of being erased, and the question says how many Story
  Studio scenes use them.
- **Generate's ⋯ menu** can delete only the images no story uses.

## Fixes

- **Qwen Image 2.1 renders no longer come out pink.**
- **Pages and Showcase:** a tall image no longer blocks clicks on the controls around it.
- **Deleting a video series** no longer leaves its files behind when your image folder is outside
  the app's own storage.
- **If the library can't be opened,** the app now copies it before starting a new one, and never
  resets it if that copy fails.
- **Settings → Diagnostics** can clear the request log and the render history. Both keep your
  prompts on disk.

## Known issues

- Panels marked *re-render* can't be rendered from the page yet.
- A page image with several panels in it isn't split up for you. Help has two ways to use one.
- Talk's toast counts a prompt change as one of the "settings" it replaced.
- Text copied out of the change list can carry invisible zero-width spaces after the underscores in
  long LoRA names. Paste into a plain-text editor to strip them.

## Checked before release

- Test suite: 1182 run, 14 skipped (live-server tests), 0 failures. That includes upgrading a
  library file made by the previous version.
- **In the app:** lettering, scripts, translation, Paint with Model with FLUX.3 Klein, a page
  exported in English and German with painted lettering, and removing and deleting images.
- **Qwen Image 2.1 Turbo:** text-to-image, inpainting and using a result as a source, against a live
  Draw Things server. That build had newer versions of some networking packages than this release,
  which ships the ones 0.9.68 used; the test suite was rerun on those.
- **Not checked:**
  - Regular (non-Turbo) Qwen Image 2.1.
  - Deleting a video series in the app, and the message shown when a file can't go to the Trash.
    Both have tests.
  - Intel Macs and macOS 14.

# Tanque Studio 0.9.59

**Palettes, and a first look at an image Library.** A new **Palettes** section holds all 348
colour combinations from Sanzo Wada's *A Dictionary of Color Combinations*. You can also make
your own palettes and pull one out of any image. Labs gains **Library**, a prototype that
indexes your image folders in place so you can search them by prompt, and clear out the ones
you don't want. The app now also ships its licence and every third-party notice.

If you're on 0.9.54 or later, **Tanque Studio → Check for Updates…** finds this version. On 0.9.53
or earlier, download it from the releases page.

## Palettes

- **Browse Wada's dictionary:** 348 palettes of 2, 3 or 4 colours, drawn from 159 named colours.
  Filter by colour count or by swatch book (1–6), or search by colour name (*hermosa* finds
  Nos. 176, 227 and 273).
- **Colour details:** click a colour for its hex, RGB, CMYK and LAB values, each with **Copy**.
- **Stars:** star a palette to keep it at the front of the grid; **Starred only** shows just those.
- **Your own palettes:** **New palette** opens an editor with 2–6 colours. Set each colour with
  RGB, HSB or LAB sliders, or type a hex code. **Copy to edit** starts from a Wada palette. Colours
  that fall outside the screen's range in LAB are flagged.
- **Extract Palette:** pulls the main colours out of an image (you pick how many), shows the
  closest Wada palette, and opens the result in the editor. You'll find it in Generate's Actions,
  the Library detail panel, the Project Browser detail panel, and the filmstrip's right-click
  menu.
- **Send to…** draws the palette as colour blocks and puts it on Generate's **moodboard** or sets
  it as Generate's **img2img source**. The img2img source appears in the *img2img & Moodboard*
  section, not on the main canvas. Lower the strength to keep more of the colours.

The Wada data comes from mattdesl's *dictionary-of-colour-combinations* (MIT).

## Library (Labs prototype)

- **Add folders** and the app indexes them where they are: nothing is copied or moved. It reads
  prompts, models, LoRAs and settings from Draw Things, A1111 and ComfyUI PNGs, and from the
  `.json` files in Google Takeout exports. (Add the folder that holds all the *Takeout* parts, not
  each part.)
- **Search and filter** by prompt, model, LoRA, size, date, or *only images with a prompt*.
  Thumbnails load as you scroll; the arrow keys move the selection.
- **Detail panel:** prompt, settings, LoRAs, **Load into Generate**, **Reveal in Finder**.
- **Marking:** **X** marks an image to delete, **P** marks it to keep, **U** clears the mark.
  **Has a copy elsewhere** finds duplicates (same prompt, seed, model, size and settings) and
  always leaves one copy unmarked.
- **Cull:** **Move N marked to Cull…** moves marked images into a dated *Tanque Cull* folder
  inside that Library folder, with a manifest. **Restore** puts a batch back and never overwrites
  a file. **The app never deletes an image.** Disk space is freed only when you delete the
  Cull folder yourself in Finder.

## Licences

- Tanque Studio is MIT-licensed, and the repository now actually contains the `LICENSE` file.
- **Tanque Studio → Acknowledgements…** and **Settings → About → Third-party licenses** list
  the licence of every package and bundled resource (Sparkle, the Swift packages, IBM Plex
  Mono, the Style Browser previews, and the Wada data).

**Checked before release, in the app:** the Palettes grid, search, count and book filters, the
colour values and Copy, stars kept after a relaunch, the editor in all three slider modes and
the hex field, saving/editing/deleting your palettes, Send to moodboard and to img2img source
(both seen in Generate), and Extract Palette from Generate's Actions and from Library. Library
indexed 2,894 Draw Things images and 126,000 Takeout images on an external drive; search,
filters, marks, a cull and a restore were all tried. The Acknowledgements window and sheet
were opened and scrolled to the end.
**Not tested by hand:** Extract Palette from the filmstrip menu and from the Project Browser
(both use the same code as the paths that were tested); **Load into Generate** from Library
(clicking it in the test build would have overwritten the real Generate settings); a cull on
an external drive, or with a folder offline.

Test suite: 698 passed, 8 skipped, 0 failures.

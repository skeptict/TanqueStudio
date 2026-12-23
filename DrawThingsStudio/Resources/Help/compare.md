---
title: Compare images
order: 12
---

# Compare images

The **Compare board** puts 2 to 16 images side by side, arranged by what's different about them, so you can pick one. It opens over the screen you're on, and closing it returns you there. A comparison isn't saved.

## Opening it

- **Generate** — ⌘-click images in the filmstrip, then click **Compare** at the strip's right end.
- **Render Queue** (Labs) — **Compare Results** opens every finished image in the queue. To compare only some, ⌘-click those jobs first.
- **Style Browser** — ⌘-click rendered cards, then click **Compare**. With none chosen, it opens every rendered style the filters show.
- **⌘K** — **Compare … Selected Images**, once two or more are chosen on the screen you're on.

Chosen images are numbered in the order you chose them. In the Render Queue and Style Browser, you can also right-click and pick **Choose for Compare**. Video clips can't be compared.

## Layouts

- **Grid** arranges the images by what differs. One setting makes a row; two settings with every combination make a grid, such as strength across and seed down. Anything else fills a plain grid. The line above the images says what is the same for all of them.
- **Pinned** keeps the order you chose them in.
- **A / B** shows two images in the same place and flips between them: your first two picks, or the outlined image and the next one.

Under each image is only what differs: a setting, the style's name, or *source 1*, *source 2* when queue jobs started from different source images. *prompt 1*, *prompt 2* mean the prompts differ.

**Zoom** and drag move every image together. Double-click resets them.

## Keys

- **Arrow keys** move the outline.
- **P** picks an image and **X** rejects it. Press again to clear.
- **Space** opens **A / B**, then flips it.
- **M** is More Like This, and **Return** is Send to Generate.
- **Esc** goes back from A / B to the layout you came from. Anywhere else, it closes the board.

## What to do with the one you like

Both buttons use the outlined image, or in A / B the one showing. They replace what's in Generate, with **Undo**, and neither starts a render.

- **Send to Generate** loads its prompt and settings with the same seed, to remake it or change one thing.
- **More Like This** loads them with a new random seed and **Renders** set to 4.

**Delete Rejected…** removes the images you rejected from the gallery and moves their files to the Trash, after asking. It says if Story Studio scenes use any of them. Rejecting alone deletes nothing. The button isn't there for Style Browser images, which aren't in the gallery.

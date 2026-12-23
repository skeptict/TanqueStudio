# Compare board — spec

**Status:** approved design, 2026-12-21; in progress on `feature/compare-board`, aimed at 0.9.70.
Design: concept 3 on the UX canvas, design pass 2
(https://claude.ai/artifact/QnG6hecpVtNiRTVopJJMVw#artboard-P3-CompareBoard). Ned approved its
three proposals on 2026-12-21 (Reject, More like this, where it lives — below).

## Problem

Most work is "make N, pick one": filmstrip batches, Render Queue sweeps, Style Browser sets.
Renders aren't bit-reproducible, so side by side is the method, and today each grid works
differently and none of them lays the images out by what changed.

## What it is

One board that any of those places can send images to. It opens over the current screen and
Esc returns there. Closing it ends it: a comparison isn't saved.

### One layout rule for every source

Compare works out what differs between the images with the recipe catalog
(`RecipeCatalog.allItems`, the same settings Talk and the change list compare), plus the
prompt. Each image's settings come from its own metadata (`RecipeState.fromImage`), all
projected against the same neutral baseline so they compare fairly.

- **Two settings differ and every combination is there once** (a 3 × 3 sweep of strength by
  seed): a grid. The setting with more values runs across; on a tie, seed runs down.
- **One setting differs:** one row, in value order.
- **Anything else** (several settings, or a partial grid): a free grid, about square.
- **What the settings don't say:** a style's name and which source image a job used are given
  by the place that sent them (`CompareTag`), and count as one more setting.
- **Under each image:** only what differs, in the recipe's own chip wording.
- **Above the board:** what is the same for all of them (model, size, steps, prompt…).

Values sort numerically where they're numbers, otherwise in the order the images came.

### Layouts

- **Grid** — the rule above.
- **Pinned** — the images in the order they were sent, ignoring the rule.
- **A / B** — two images in the same place; Space or the arrow keys flip between them.

Zoom and pan are shared by every image (`ZoomPanGestures` with one scale and offset).

### Keyboard

Arrows move the selection · **P** pick · **X** reject (again to clear) · **Space** flips in
A / B · **M** more like this · **Return** sends the pick to Generate · **Esc** closes, or in
A / B goes back to the layout you came from.

### Actions (Ned's decisions, 2026-12-21)

1. **Reject** marks an image on the board and does nothing else. **Delete rejected…** asks
   first, then uses the gallery's own Delete for gallery images. (Library images, later: the
   Library's reject flag instead.)
2. **More like this** loads the pick into Generate with a new random seed and Renders 4,
   through the usual send and its Undo toast. It never starts a render.
3. **Where it lives:** an overlay on any screen. Not a new section or Labs tab; the top bar is
   unchanged.

**Send pick to Generate** is Send All for that image: the same path, toast and Undo as the
gallery's.

## Sources

| Version | Source | How |
|---|---|---|
| 1 | Generate filmstrip | ⌘-click to select two or more, then **Compare** |
| 1 | Render Queue | **Compare Results** for every finished still, or ⌘-click jobs first |
| 1 | Style Browser | ⌘-click rendered cards, then **Compare**; with none chosen, what the filters show |
| 1 | ⌘K | **Compare selected** wherever a selection exists |
| later | Library, Ledger, Project Browser | — |

## Constraints

- No `@Model` change, no new saved preference, no top-bar change (Ned's hard stops).
- Full-size images outside the app's container (Ned's Generate folder is on the Desktop) are
  read through `ImageFolderAccess`, the gallery's bookmark path, never a bare read.
- 2 to 16 images; more than 16 is refused with a message.

## Build order

1. The layout rule (`CompareLayout`), with tests. ← starts here
2. The board: Grid, Pinned, A / B, synced zoom, keyboard, marks.
3. Filmstrip ⌘-click selection and **Compare**.
4. Send pick, More like this, Delete rejected.
5. Render Queue, Style Browser and ⌘K entry points; a Help topic.

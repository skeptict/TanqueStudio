---
title: Style Browser
order: 11
---

# Style Browser

See one subject across a library of 414 art styles — Photography, 3D Render, Anime, Painting, Drawing, Comics, Cover Art, Cartoon, Digital Painting and Design — rendered on your own Draw Things server. Open it from the top bar or the Dashboard's **Style Browser** tile.

## Sets

A **set** is one subject, rendered with a snapshot of Generate's model and settings and one shared seed, so every preview compares like for like.

1. Set up Generate the way you want the previews made: an **image** model, size, steps. Video models are refused — previews are stills.
2. Click **New set**, describe the subject only — "a lighthouse on a cliff at dusk", not "a photo of…" — and click **Create set**. Each style brings its own medium.
3. Pick an older set from the **Set** menu at any time; old sets stay browsable. **New from this set** starts from a set's subject (and, optionally, its seed), so only what you changed in Generate differs.

The trash button deletes a set and every image rendered into it, after asking.

## Rendering

- **Click a card** to render that one style. While a batch is running, clicking adds it to the end of the queue; clicking a queued card takes it back out.
- While a batch runs, **Queue visible** adds every unrendered style the filters show to the end of the queue.
- **Render visible** renders every style the filters show that isn't rendered yet. Over 50 styles, you're asked first, with a time estimate — roughly a minute or more per style.
- **Pause** stops after the style in flight; **Resume** carries on counting from where it was; **Cancel** stops now and empties the queue.
- A style that fails shows its error on the card and never stops the rest.
- A batch keeps running when you leave the Style Browser. While it does, the top bar shows a dot next to **Style Browser**.

If the set's model isn't on the connected server, you're told but not stopped. The message says whether DT+ has it, which needs Bridge Mode on in Draw Things. Otherwise Draw Things may use a different model.

## Finding styles

- **Search** matches style names and their prose.
- The category pills filter to one tradition; **Rendered only** hides the rest.
- Star a card to add it to **Favorites**, or right-click it to add it to a collection of your own. The **All styles** menu filters the grid to one collection, so **Render visible** renders just that.

## Browsing with the keyboard

- The **arrow keys** move a highlight across the grid: ← and → by one card, ↑ and ↓ by a row. The grid scrolls to keep it in view.
- **Return** or **Space** opens the highlighted style — rendered or not.
- In a preview, **←** and **→** (or the **‹ ›** buttons beside the count) flip to the previous and next style, in the grid's order and with its filters. They stop at the first and last. **Esc** closes it, and the grid's highlight stays on the last style you looked at.
- While you're typing in the search field, the arrow keys stay in the field. Press **Tab** to give them back to the grid.

## Comparing styles

⌘-click rendered cards, then click **Compare** to see them side by side. With none chosen, it compares every rendered style the filters show, up to 16. See *Compare images*.

## A rendered preview

Click a rendered card to open it (or highlight any card and press Return). From there:

- **Copy style** or **Copy prompt** — the style paragraph, or the full prompt that was sent.
- **Show in Finder** reveals the PNG.
- **Re-render** it — the old image stays until the new one lands.
- **Send to Generate** carries the prompt, model, size and seed to Generate.
- **Drag** the preview out. Each preview is a PNG with its prompt and config embedded in Draw Things' own format. Dropped onto Draw Things' canvas it brings the image only; to load the settings too, open it in Draw Things with **Select From Files**.

Previews are stored in the app's own Application Support folder. They never appear in Recent Generations or the filmstrip.

## Your own styles

The library is yours to change. Your changes are kept in a file of their own, apart from the bundled library, so you can always get back to it.

- **New style** adds one of your own: a name, a category, and a style paragraph. Describe the look — medium, technique, palette, era — and leave the subject out; each set supplies its own. It joins the end of its category.
- Right-click any card to **Edit Style…**. Editing a bundled style changes its name, paragraph or category for you; **Revert to Original…** puts it back.
- **Delete Style…** removes one of yours. A bundled style can't be deleted, only hidden: **Hide Style** takes it out of the grid, and **Unhide Style** in the **Hidden** filter brings it back.
- Your styles are marked **MINE** and edited ones **EDITED**. The **Mine** filter shows only those; **Hidden** shows the ones you hid.
- Names must be unique, ignoring case.
- A rendered card whose paragraph you've changed since it was rendered says **edited since render**. Re-render it to see the new version.
- **Restore default styles…** removes every style you added, every edit and every hidden style, after asking. Images already rendered stay where they are.

Your sets and collections keep working through renames: a style is remembered by an identity of its own, not by its name.

## Credit

The style library was compiled by u/Dear-Spend-2865 and published as [clio-style-preview](https://github.com/lumenastrum/clio-style-preview) by lumenastrum (MIT).

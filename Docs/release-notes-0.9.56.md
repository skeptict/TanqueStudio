# Tanque Studio 0.9.56

**See your renders big, and flip through them with the arrow keys.** In the Style Browser and the
Project Browser, clicking a render now shows it as large as the window allows: fitted to the space,
aspect ratio kept, no wasted padding, and resizing with the window, the way Generate shows an
image. The Project Browser picks up the arrow-key browsing the Style Browser already had.

If you're on 0.9.54 or later, **Tanque Studio → Check for Updates…** finds this version. On 0.9.53
or earlier, download it from the releases page.

## Style Browser

- **Click a style** to open it large. The image fills the page and follows the window as you
  resize it.
- **← → ↑ ↓** keep flipping through the styles in the large view, moving the way they do in the
  grid.
- **Esc** or **Close** goes back to the grid, with the style you were on selected and scrolled
  into view. **Return** opens the selected style again.

## Project Browser

- **Click a render** to open it large, with the full-size image rather than the thumbnail. Video
  renders play large with their controls. ⌘-click still selects renders for export without
  opening them.
- **Arrow keys browse the grid** as soon as you pick a project: ← → step through renders, ↑ ↓
  move a row, and the selection scrolls into view. More renders load as you reach the end.
- **Return** or **Space** opens the selected render large. There, ← → ↑ ↓ keep browsing, the
  top bar shows where you are (*12 of 340*) with previous and next buttons, and **Esc** or
  **Grid** goes back with the selection scrolled into view.
- **Return** or **Esc** in the search field hands the arrow keys back to the grid.
- A render Draw Things stored no preview for says so instead of showing a spinner forever.

## Zoom

Both large views zoom like Generate: **pinch** to zoom, **drag** to pan once zoomed, and
**double-click** or the **%** button to reset. Moving to another render starts it at 100%.
Generate's own zoom and pan now share this code; panning and double-click reset there were
checked and work as before.

**Not yet tested:** pinch zoom (in the browsers and in Generate, since it's now shared code),
and dragging a style's image out of the Style Browser's large view to Draw Things. Both are wired
up, but a trackpad pinch and a drag into another app couldn't be tried in the automated check.
If either misbehaves, please open an issue.

Test suite: 631 passed, 8 skipped, 0 failures.

---
title: Canvas modes & gestures
order: 6
---

# Canvas modes & gestures

The toolbar in the canvas's top-right corner switches between four modes: **View**, **Paint**, **Crop** and **Color draw**. Paint and Crop need an image on the canvas (their buttons are dimmed without one); View and Color draw also work on a blank canvas. **Done** in any edit mode returns to View.

## Gesture cheat-sheet

- **Pinch** — zoom (0.5×–6×) in every mode. Once zoomed, a percentage chip appears at the bottom right; click it to reset.
- **Drag** — pan, in View mode, at any zoom.
- **⌥-drag** — pan in Paint, Crop and Color draw (a plain drag paints or selects there).
- **Double-click** — reset zoom and pan (View mode).
- **⌘Z / ⇧⌘Z** — undo / redo strokes in Paint and Color draw.

Picking another image from the filmstrip resets the zoom and returns to View.

## View

Plain inspection: zoom and pan. Drop a PNG or JPEG anywhere on the canvas, in any mode, to load it and read its embedded metadata. With a video series selected, the frame scrubber sits at the bottom of the canvas in this mode (see *Video generations*).

## Paint (inpaint)

Paint a mask over the region to regenerate, then click **Generate (inpaint)** — only the masked region is re-rendered, using the current prompt and settings. The bar at the bottom holds:

- **Brush size**, **Erase** (toggle), undo / redo, and **Clear**.
- **Edge** — Mask Blur: feathers the join between the repair and the original. 0 is a hard edge.
- **Grow** — Mask Blur Outset: positive pushes the repaired area out into the surrounding image, negative pulls it in.
- A reset arrow appears when either differs from Draw Things' defaults (1.5 / 0).

The brush stays the same size on screen while zoomed, so zoom in for fine mask edges. Leaving Paint mode discards the mask and cancels an inpaint in progress.

## Crop

Drag to select a region (drag again to adjust it), then **Use as img2img** (sets the crop as the img2img source) or **Save crop** (writes it to the gallery as a new image).

## Color draw

Paint coloured strokes on the current image — or on a blank white canvas at the drawer's Canvas Size. Pick a preset swatch or the custom colour well, and set the brush size. Then:

- **Send to img2img** — flattens the drawing onto the base and sets it as the img2img source. Made for edit models like Qwen Image Edit or FLUX.1 Fill: sketch roughly, let the model interpret.
- **Save to canvas** — flattens and replaces the canvas image.

Leaving the mode without doing either discards the strokes.

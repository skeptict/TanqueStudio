---
title: Generate workspace
order: 2
---

# Generate workspace

**Generate** in the top bar (or **Resume in Focus Room** on the Dashboard) opens the Focus Room: a full-bleed **canvas**, a **filmstrip** of recent images under it, and the **settings drawer** down the right-hand side, with the **Generate** button pinned at its foot.

## Canvas

The canvas shows the current image — the latest render, or whatever you picked from the filmstrip. Drop a PNG or JPEG anywhere on it to load that image and read its embedded metadata (Draw Things, A1111, ComfyUI).

The toolbar in the canvas's top-right corner switches mode:

- **View** — pinch to zoom (0.5×–6×), drag to pan, double-click to reset. Once zoomed, a percentage chip appears at the bottom right; click it to reset.
- **Paint** — paint a mask, then **Generate (inpaint)** re-renders only the masked area. The bottom bar holds brush size, **Erase**, undo/redo (⌘Z / ⇧⌘Z), **Clear**, and **Edge** / **Grow** sliders for how the repair blends in.
- **Crop** — drag out a region, then **Use as img2img** or **Save crop** (a new gallery image).
- **Color draw** — paint coloured strokes on the image or on a blank canvas, then **Send to img2img** (for edit models such as Qwen Image Edit or FLUX.1 Fill) or **Save to canvas**.

Paint and Crop need an image on the canvas. In every edit mode ⌥-drag pans; **Done** returns to View. See *Canvas modes & gestures* for more.

While a video series is selected, a **frame scrubber** sits at the bottom of the canvas (see *Video generations*). If a render fails, the error appears in a banner at the top of the canvas until you dismiss it.

## Filmstrip

The 60 most recent gallery images, newest first. Click a cell to load the image and its metadata onto the canvas. The selected cell has a brass border.

- **⌘-click** two or more images, then **Compare**, to see them side by side. See *Compare images*.
- **▶ N badge** — a video series collapsed into one cell; click it to open the scrubber.
- Right-click an image for **Reveal in Finder**, **Copy to Clipboard**, **Extract Palette** (opens Palettes with this image's colours) and **Delete…**.
- Right-click a series for **Export Frames…**, **Export Movie…**, **Reveal in Finder** and **Delete Series…**.
- The **⋯** button at the strip's right end (**Gallery maintenance**): remove entries whose file is gone from disk, delete only images not used in stories, or delete every image (both ask again first).
- Deleted files go to the Trash. If Story Studio scenes use an image, the question says how many: their pictures go missing, and putting the file back from the Trash doesn't reconnect it.

## Settings drawer

- **Recipe** — between *Assist* and *Model*: chips for each setting that differs from what Draw Things recommends for the model, your saved recipes, and **+ Parameter** for every other Draw Things setting. See *Recipes, change list & Undo*.
- **Prompt / Negative prompt** — the two boxes at the top; drag their bottom edges to resize. **Assist** above them opens the drawer's *Assist* section to expand or enhance the prompt with your LLM (requires an LLM provider in Settings).
- **Compose** — builds the prompt from sections (subject, lighting, style, what to avoid…), each with a **Library** menu of stock options. **Tags** joins them with commas, for SD 1.5 and SDXL; **Prose** has your LLM write them as sentences, for FLUX, Z Image, Qwen, Krea and video models. **Auto** picks one from the selected model. Sections marked negative build the negative prompt. **Apply** replaces the prompt rather than adding to it, and asks first if you've edited it since. The option lists are Markdown files you can edit — **Library → Open Library Folder**.
- **Model** — the selected model is pinned at the top; search and pick from Draw Things' list below it. A model that isn't in that list is flagged, with whether DT+ has it (that needs Bridge Mode on in Draw Things). Without it, Draw Things would render with a different one. With no list at all, check the connection (see *Connecting to Draw Things*). **Refiner** and **Refiner Start** sit at the bottom of the section.
- From **Model** down, the drawer follows the order of Draw Things' own settings sidebar, with the same names: **Model**, **LoRAs**, **Canvas Size**, **Parameters**, **Hires Fix**, **Tiling**, then **XL Magic** (SDXL only), whose tables come from wetcircuit's XL Magic Config script.
- **Parameters**, in Draw Things' order — **Seed** (the dice button rolls a new one; **Randomize each run** rolls one before every generation), **Seed Mode**, **Steps**, **Text Guidance** (CFG), **CFG Zero\***, **Sampler**, **SSS** (stochastic sampling gamma), **Resolution Dpt. Shift** (computes Shift from the render size, for rectified-flow models), **Shift**, **Batch Size**. Then **Renders** — images per run, each with its own derived seed, matching Draw Things exactly (Draw Things puts this on its Generate button) — and the video fields **Frames** and **SVD FPS** (see *Video generations*).
- **Canvas Size** comes before Parameters here; Draw Things lists Seed and Seed Mode just above its Image Size.
- **img2img & Moodboard**, **Actions** and **Metadata (raw)** follow. The canvas itself works the Tanque Studio way: the main canvas shows the current image, and the img2img source is its own slot in *img2img & Moodboard*.

Click **Generate** to render; while it runs the button fills with progress and shows the percentage, and clicking it again cancels.

## Actions

The *Actions* section of the drawer works on the image on the canvas and the drawer's settings:

- **Save Image** — reads **Auto-saved** when renders are saved automatically (Settings); imported images still need saving.
- **Copy Image** and **Extract Palette** (opens Palettes with the canvas image's colours).
- **Copy Config for DT** / **Paste Config from DT** — exchange the drawer's settings with Draw Things through the clipboard, as the JSON Draw Things' own Copy/Paste Configuration uses. Paste shows what it will replace first, and can be undone. When the image on the canvas was made with different settings, an orange note says so and **Copy Image's Config** copies that image's settings instead.
- **Copy CLI Command** — a `draw-things-cli` command for this prompt and settings: through Draw Things' server, with local models, or on Cloud Compute.
- **Use as Story Studio Base…** — make these settings the base config of an existing Story Studio project, or start a new one with the canvas image as its cover.
- **Send to Generate** — **Send All** (prompt and settings), **Send Prompt** or **Send Config** copy the canvas image's metadata into the drawer; Send All and Send Config also make it the img2img source. Each can be undone with the toast's **Undo** or **Edit ▸ Undo** (⌘Z). **Send to img2img** sets the canvas image as the img2img source; **Add to Moodboard** adds it to the moodboard.
- With a video series selected: **Export Frames…**, **Export Movie…**, and **Score & Export Movie…** for a soundtrack from a loop or a YuE2 score (see *Video generations*).

## Status and messages

There is no status bar. While anything renders, the **activity strip** in the top bar shows what's running, what's queued and the time left (see *Render Ledger & activity strip*). **Do anything… ⌘K** beside it opens the command bar (see *⌘K command bar*). The connection badge in the top bar shows **connected**, **checking…** or **offline** and the Draw Things server in use — click it to switch server presets. When a render finishes, a toast in the bottom-right corner says **Generated** with the size and model; warnings appear there too.

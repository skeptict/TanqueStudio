---
title: Generate workspace
order: 2
---

# Generate workspace

The Generate pane is a four-column workspace: **config panel** (left), **canvas** (center), **gallery strip**, and **inspector** (right). The gallery and inspector columns are resizable by dragging their edges; the left panel collapses with the chevron button at its top-right edge.

## Settings drawer

- **Prompt / Negative prompt** — the sparkles button in the prompt's corner runs an LLM Assist operation on it (requires an LLM provider in Settings).
- **Compose** — builds the prompt from sections (subject, lighting, style, what to avoid…), each with a **Library** menu of stock options. **Tags** joins them with commas, for SD 1.5 and SDXL; **Prose** has your LLM write them as sentences, for FLUX, Z Image, Qwen, Krea and video models. **Auto** picks one from the selected model. Sections marked negative build the negative prompt. **Apply** replaces the prompt rather than adding to it, and asks first if you've edited it since. The option lists are Markdown files you can edit — **Library → Open Library Folder**.
- **Model** — type a filename or use the chevron to open the search-first picker. The refresh arrow appears when the list is empty (see *Connecting to Draw Things*).
- From **Model** down, the drawer follows the order of Draw Things' own settings sidebar, with the same names: **Model**, **LoRAs**, **Canvas Size**, **Parameters**, **Hires Fix**, **Tiling**, then **XL Magic** (SDXL only).
- **Parameters**, in Draw Things' order — **Seed** (the dice button rolls a new one; **Randomize each run** rolls one before every generation), **Seed Mode**, **Steps**, **Text Guidance** (CFG), **CFG Zero\***, **Sampler**, **SSS** (stochastic sampling gamma), **Resolution Dpt. Shift** (computes Shift from the render size, for rectified-flow models), **Shift**, **Batch Size**. Then **Renders** — images per run, each with its own derived seed, matching Draw Things exactly (Draw Things puts this on its Generate button) — and the video fields **Frames** and **SVD FPS** (see *Video generations*).
- **Canvas Size** comes before Parameters here; Draw Things lists Seed and Seed Mode just above its Image Size.
- **img2img & Moodboard**, **Actions** and **Metadata (raw)** follow. The canvas itself works the Tanque Studio way: the main canvas shows the current image, and the img2img source is its own slot in *img2img & Moodboard*.

Click **Generate** to render; the same button cancels a run in progress.

## Right panel — inspector

- **Metadata** — generation parameters of the selected image: prompt, model, LoRAs, dimensions, seed, and more. Works for Tanque-generated images and for imported PNGs with embedded metadata (Draw Things, A1111, ComfyUI).
- **Assist** — LLM operations (enhance a prompt, make it photorealistic, etc.). Operations are markdown files; add your own to the LLM Operations folder (Settings). Requires Ollama, LM Studio, or Jan.
- **Actions** — round-trips: **Send All** / **Send Prompt** / **Send Config** apply the selected image's settings to the left panel; **Send to img2img** uses the visible crop when zoomed; **Add to Moodboard**; **Copy Config for DT** / **Paste Config from DT** exchange JSON configs with Draw Things; video series get **Export Frames…** / **Export Movie…**.

## Gallery strip

Saved images, newest first. Click a cell to load the image and its metadata.

- **Brass border** — the selected or newest image.
- **Green border** — generated within the last minute.
- **▶ N badge** — a video frame series collapsed into one cell (see *Video generations*).
- Right-click for **Reveal in Finder**, **Copy to Clipboard**, **Delete** (series cells add export options).
- Click the canvas image once to enter immersive view — arrow keys navigate the gallery, Escape exits.

## Status bar

The bar under the canvas mirrors the active model, aspect ratio, steps, CFG, and seed, plus the app version.

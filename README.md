# Tanque Studio

A native macOS companion app for [Draw Things](https://drawthings.ai), providing a focused AI image generation workspace, Draw Things project browsing, StoryFlow/Story Studio authoring, batch render queues, and LLM-assisted prompt enhancement.

## Screenshots

| Dashboard | Focus Room |
|---|---|
| ![Dashboard](Docs/screenshots/dashboard.png) | ![Focus Room with a video series loaded](Docs/screenshots/focus-room.png) |

| DT Project Browser | Render Queue |
|---|---|
| ![DT Project Browser, grouped video clips](Docs/screenshots/dt-project-browser.png) | ![Render Queue, a matrix expanded to jobs](Docs/screenshots/render-queue.png) |

## Features

### Dashboard + Focus Rooms

The app opens on a **Dashboard** home screen rather than dropping straight into the generation workspace:

- **Continue card** — resume the last in-progress session with one click
- **System card** — live Draw Things connection, LLM Assist status, storage used
- **Features** and **Labs** panels — one click to Project Browser, Style Browser, Palettes, and each Labs tool
- **Recent Generations** strip and a **Projects** mini-list
- A persistent top nav (**Generate** · **Project Browser** · **Style Browser** · **Palettes** · **Labs** · **Settings**) reachable from every screen, not just from the Dashboard. A small dot beside **Generate** or **Style Browser** means work is still running there — an Assist request, or a style batch

Opening a session (or clicking any image) enters a **Focus Room**: a full-bleed canvas + filmstrip below it, with all generation controls tucked into a single collapsible drawer on the right (Prompt, Assist, then Model, LoRAs, Canvas Size, Parameters, Hires Fix and Tiling in the order Draw Things' own settings sidebar uses, then img2img & Moodboard and Actions) instead of stacked side panels. The feature set is the same one detailed below — same `GenerateViewModel`, same gRPC transport — just delivered through the drawer instead of dedicated left/right panels.

---

### Generate

The generation feature set — prompt/config, canvas, gallery, LLM Assist, actions — described panel-by-panel below. In the running app this now lives inside a Focus Room's accordion drawer (see above) rather than a dedicated four-panel screen, but every capability listed here still applies.

**Left panel**

- Prompt and negative prompt fields
- Model picker with full filename display
- Config import — load presets from Draw Things `custom_configs.json`
- Canvas size presets (S / M / L) that preserve the current aspect ratio
- Aspect ratio tiles (1:1, 4:3, 3:4, 16:9, 9:16, 3:2, 2:3, 21:9, 1:2, 2:1)
- Full parameter set: sampler, steps, CFG, shift, seed, seed mode, stochastic sampling gamma, batch count, strength, refiner model and start
- LoRA list with per-LoRA weight sliders and +/− buttons; add LoRAs from the picker
- img2img source image drop zone
- Moodboard strip: reference images with per-image weight sliders (0–1); drag from Finder

**Canvas**

- Pinch to zoom (0.5×–6.0×), drag to pan, double-tap to reset
- Zoom percentage indicator
- Drag-and-drop PNG onto canvas to inspect metadata

**Right panel — Metadata tab**

- Generation parameters, model, LoRAs, dimensions, seed

**Right panel — Assist tab**

LLM operations system. Operations are Markdown files with YAML frontmatter stored in `~/Library/Application Support/TanqueStudio/LLMOperations/`. Built-in operations are bundled with the app; users can add custom operations by dropping `.md` files into that folder.

- Operations selector
- Prompt input seeded from the currently selected gallery image's metadata
- Result preview with Apply / Discard
- Supports Ollama, LM Studio, Jan, Splash, and Local Code

**Right panel — Actions tab**

- **Send All** — apply prompt, negative, and full config to the left panel
- **Send Prompt** — apply prompt and negative prompt only
- **Send Config** — apply model, sampler, steps, CFG, seed, dimensions, LoRAs
- **Send to img2img** — set current image as img2img source (uses visible crop when zoomed)
- **Add to Moodboard** — add current image to the moodboard strip

**Gallery strip**

- Saved images shown newest-first
- Color-coded border (green = generated, gray = imported)
- Tap to load image and metadata
- Context menu: Reveal in Finder, Copy, Delete (files go to the Trash, with a warning if Story Studio scenes use the image)
- Keyboard navigation in immersive mode (arrow keys, Escape)
- ⌘-click images, then **Compare**, to see them side by side on the Compare board

---

### Moodboard

Add reference images to influence generation via gRPC shuffle hints.

- Drag image files from Finder directly into the moodboard strip
- Per-image weight sliders (0.0–1.0)
- Remove individual images or clear all
- Works with models that support reference/shuffle hints (Qwen Image Edit, Flux, etc.)

---

### DT Project Browser

Browse Draw Things project databases directly from the app.

- Add folders containing `.sqlite3` project files (local, external drives, network volumes)
- Security-scoped bookmarks for persistent folder access across launches
- Thumbnail grid with prompt preview, date, and dimensions
- Search and pagination (50 entries per page)
- **Send to Generate** — applies full config: prompt, negative, model, dimensions, steps, CFG, seed, sampler, seed mode, strength, shift, LoRAs; sets thumbnail as img2img source

---

### Style Browser

A library of 414 art-style prompts across ten traditions (Photography, 3D Render, Anime, Painting, Drawing, Comics, Cover Art, Cartoon, Digital Painting, Design), shown as a grid of preview cards rendered with *your* subject — a native take on [clio-style-preview](https://github.com/lumenastrum/clio-style-preview), whose web gallery uses a single fixed subject.

- A **set** is one subject, rendered with a snapshot of the Generate session's model and settings and one shared seed, so the previews compare like for like. New subject or new settings → new set; old sets stay browsable
- Describe the subject only — no "photo of" or "oil painting of". Every style brings its own medium
- Its own section in the top bar, beside Generate and Project Browser, and a tile on the Dashboard
- Render one card, a filtered section, or the whole library; pause, resume, or cancel; a style that fails never stops the rest. A batch keeps running when you go to another section, and the top bar shows a dot beside **Style Browser** while it renders or sits paused
- Each preview is a PNG with its prompt and config embedded in Draw Things' own format. Dragging it onto Draw Things' canvas brings in the image only; to load its settings too, open it in Draw Things with **Select From Files**. Copy the style or the full prompt, re-render, or **Send to Generate** to carry the prompt, model, size and seed to the Focus Room
- Previews live in the app's own Application Support folder — they never appear in Recent Generations or the filmstrip
- ⌘-click rendered cards, then **Compare**, to see them side by side
- Star styles into **Favorites** or your own named **collections**, then filter the grid to one and render just that
- **Keyboard**: the arrow keys move a highlight across the grid and Return or Space opens it; in a preview, ← and → (or ‹ ›) flip through the grid's styles in its order and filters, stopping at the ends. Text fields keep their arrow keys
- **Your own styles**: add a style (name, category, style paragraph), edit any style, hide bundled ones, and filter to **Mine** or **Hidden**. Your changes live in `user-styles.json`, kept apart from the bundled library, which is never written. **Revert to original** undoes one edit; **Restore default styles** undoes them all. A card whose paragraph changed since it was rendered says so

---

### Palettes

Sanzo Wada's *A Dictionary of Color Combinations* — 159 colours in 348 palettes of two, three or four — as a grid of swatch strips, plus palettes of your own.

- Filter by colour count, swatch book (Wada's six) and colour name; hover a card for its colour names
- Click a colour for its name, book and **HEX / RGB / CMYK / LAB**, each with Copy. CMYK is the book's own print value; LAB is CIE L\*a\*b\* (D50)
- **Send to…** draws the palette as colour blocks and puts it on Generate's **moodboard** (a square reference image) or **img2img source** (Generate's own size; it appears in the img2img & Moodboard section, not on the main canvas). Pick **Bands Across** (side by side, as the palette page shows them) or **Bands Stacked** (one above the other); the layout steers an img2img render
- **Star** palettes: starred ones come first, and **Starred only** shows just them
- **Your own palettes**: 2–6 colours, each set with RGB, HSB or LAB sliders or a hex code; or **Copy to edit** any Wada palette. Saved in `palettes.json` in Application Support; filter to **Mine**
- **Extract Palette** from an image — in Generate's Actions, the filmstrip's right-click menu, the Project Browser's detail panel and the Library's detail panel. Finds the image's 2–6 main colours (k-means in LAB) and the closest Wada palette, then opens the colours in the editor or jumps to that palette

---

### StoryFlow (Labs)

StoryFlow, its project format and its Draw Things Pipeline script are by wetcircuit (Cutscene Artist): [cutsceneartist.com/DrawThings](https://cutsceneartist.com/DrawThings). Tanque Studio opens, edits and runs StoryFlow projects.

A visual workflow editor for authoring Draw Things automation without hand-writing JSON.

- Step types: accumulators (config, prompt, `concat`, `wildcard`, `sweep`), canvas ops (`size`, `adaptSize`, clear canvas), flow control (`Loop`/`EndLoop`), a human-in-the-loop `approve` step, and passthrough support for the rest of StoryFlow's 34-entry instruction set
- Most instructions run natively in-app — `sweep`, `wildcard`, `concat`, and inpaint tools execute without leaving Tanque Studio; the remainder export in the StoryFlow Pipeline script's format
- Round-trips with the StoryFlow Editor: import an Editor-authored project, or export a Tanque Studio-authored one and paste it directly into a Draw Things StoryFlow script
- Reusable config/prompt/image/LoRA/wildcard variables shared across steps

### Cast & Staging (Labs)

Authoring for a two-phase StoryFlow project — one that renders a cast of character stills, then uses each still as the first frame of that character's spoken clip.

- **New Project…** creates the folder and seeds both files, so a project starts in the app rather than by copying someone else's folder and editing it. The prose arrives with the spaces the format requires already correct — the one thing nobody should have to get right by typing — and the two Draw Things configs are assigned from your own saved `#config` variables, matched by name where the intent is unambiguous and left blank where it isn't
- Edits a project folder's `bible.json` and `configs.json`: a **cast table** and a **staging** panel holding each phase's prompt, the negative prompt, the two canvas sizes and the dialogue pacing
- **The fields are yours.** Each phase's prompt is an ordered list of *prose* and *columns* — prose is shared by every character, a column is one per-character field. Adding a column to a phase puts a field on every cast card; renaming one relabels every row without moving a character of text; reordering reorders the prompt and the table together. There is no separate palette of field names to keep in step with the prompt, because the prompt **is** the declaration. A column used by both phases is one column, which is what makes the two phases stay in lockstep
- Mark a column **spoken** and the emitter wraps it in quotes — spoken words are the only ones `framesDialog` counts, so stage direction can be as long as it needs to be
- Emits the StoryFlow project and its Draw Things instruction array from those two files. There is deliberately **no editor for the emitted project** — hand-editing it is how this format's two silent failures get in, and neither errors: a wildcard value that loses its innermost quotes makes every clip render at exactly the padding length, and identity/wardrobe lists that drift apart between the two phases dress every character as somebody else
- Each cast row previews the **assembled prompt** it produces, per phase — the string the model actually reads, with the quoted spans visible. That is what the format's spacing rules are standing in for, so it replaced a set of per-fragment space markers that could only exist while the fragment names were fixed
- Live per-character readout of spoken word count, frame count and duration, shown before anything renders. There is no frame cap in either engine — Tanque Studio used to clamp at 257 while Draw Things' pipeline did not, which made one project render two different lengths; the real limit is what a given model at a given canvas size will render, so the number is surfaced rather than guessed at
- Validation in the panel rather than in a terminal, covering every silent failure the format has: non-`loop` wildcards, unequal card counts, zero quoted spans, unparseable object values, instruction types outside the pipeline's 52-key table, padding that isn't a multiple of 8, canvases whose aspect ratios differ, a `loop` without `start: 0`, duplicate pinned seeds, and a stray `"` in any bible field or fragment. A failure blocks emission
- Fragment spacing is enforced in the form, not merely validated after it: `concat` appends with no separator, so each fragment shows a marker for the leading or trailing space it needs and the marker turns red on the keystroke that removes it

### Story Studio (Labs)

Chapter-and-scene project structure for multi-render stories with assembled prompts.

- Projects hold characters, settings, chapters, and scenes; each scene's prompt assembles live from its character/setting fragments plus its own description
- Compiles to a StoryFlow workflow per scene or per chapter, with variant approval on each render
- Per-field LLM enhance, plus a one-shot narrative writer for scene text
- Chapter contact-sheet export — image sequence, storyboard, or comic grid, as PNG or PDF
- **Pages** — lay a chapter out as comic pages from templates, frame each panel, and export PNG, PDF or a 16:9 Showcase slideshow
- **Lettering** — speech, thought, caption and sound-effect balloons that stay editable, added by hand or from a script
- **Lettering languages** — translate with your LLM or by hand, switch the page between languages, and export a folder per language or a lettering package for a reader app
- **Paint with Model** — have an edit model (FLUX.3 Klein recommended) paint typed balloons, signs or sound effects into the art; every result is a new take
- Base Config is a saved Draw Things config (or a sensible built-in default) that's easy to change: "Use a saved config…" in Project Info, and a Settings toggle for what new projects start from

### Render Queue (Labs)

Batch rendering across a matrix of prompts, models, LoRAs, and settings — the thing Draw Things can otherwise only do by hand-scripting.

- Define axes (prompt, negative prompt, model, sampler, seed mode, LoRA sets, steps, seed, guidance scale, strength, shift) over a base prompt/config
- Expand into a flat, editable list of concrete standalone jobs — prune, reorder, or leave any of them before running
- Run, pause between jobs, and resume; a job that fails (unknown model, a server hiccup) never aborts the ones after it
- **Compare Results** opens the finished images side by side, laid out by what differs
- Every job's config and prompt are captured as a full standalone snapshot, so a row stays reproducible even after the axes that produced it change


### Library (Labs)

Search your image folders by the prompts and settings saved in them. Files stay where they are and are never changed; marks, tags and projects live in the Library's own index.

- Reads PNGs from Draw Things, A1111 / Forge and ComfyUI, and Google Takeout's `.json` files. Images on a disconnected drive stay searchable
- Filter by model, LoRA, size, date, mark, NSFW tag, or "has a copy elsewhere"
- A large view with zoom, paging and the full settings beside it, and **Load into Generate**
- Mark images to keep or delete, then move the rejects to a **Tanque Cull** folder you can restore from. The app never deletes them
- Projects you fill by hand, and smart projects that save a search
- NSFW tags (NSFW / maybe / safe), with one switch that hides NSFW and maybe across the Library
- **Check prompts…** sorts images as safe or maybe from their saved prompts, using a word list and an LLM on your Mac or your own network. It reads prompts, not pictures, and tags nothing until you say so

---

### Settings

- **Draw Things connection** — host, port, shared secret, history dropdown, test connection (gRPC)
- **LLM provider** — Ollama / LM Studio / Jan / Splash / Local Code; host with history dropdown, model, max tokens, test connection
- **Save folder** — default save location (security-scoped bookmark)
- **Diagnostics** — open or clear the request log, clear the render history
- **Appearance** — panel width defaults

---

## Requirements

- macOS 14.0 or later
- [Draw Things](https://apps.apple.com/app/draw-things-ai-generation/id6444050820) with API Server enabled
- Optional: [Ollama](https://ollama.ai), [LM Studio](https://lmstudio.ai), or [Jan](https://jan.ai) for Assist tab features

---

## Getting Started

1. **Install Draw Things** from the Mac App Store
2. **Enable the API Server** in Draw Things: Settings → API Server → Enable
3. **Launch Tanque Studio** — opens on the Dashboard
4. **Configure connection** via **Settings** in the top nav → Draw Things Connection  
   Default: `localhost:7859` (gRPC)
5. **Test Connection** to verify connectivity
6. Click **Generate** in the top nav (or the **Continue** card to resume a prior session) to enter a Focus Room, type a prompt, and click **Generate**

### For Assist tab features (optional)

1. Install Ollama, LM Studio, Jan, Splash, or Local Code
2. Configure the LLM provider in **Settings** → LLM Provider
3. Test the connection
4. In a Focus Room, click the **✨ Assist** button next to the prompt field — it expands the Assist section in the drawer and runs the default operation automatically

### For DT Project Browsing

1. Click **Project Browser** in the persistent top nav (reachable from any screen)
2. Click **Add Folder** and select a folder containing `.sqlite3` project files
   - Default Draw Things location: `~/Library/Containers/com.liuliu.draw-things/Data/Documents/`
   - External drives: navigate to any mounted volume under `/Volumes/`
3. Select a project database to browse with thumbnails and metadata

---

## Bundled Config Presets

Tanque Studio downloads Draw Things' own preset list (`https://models.drawthings.ai/configs.json`, the file Draw Things itself reads) at most once a day. `DrawThingsStudio/Resources/community_models_configs.json` is a copy of it, used on a first launch or offline. The presets appear under **Draw Things presets** wherever recipes are listed, beside your own recipes and the configs from your `custom_configs.json`, and the recipe drawer takes its recommended settings from them.

It also asks Draw Things' cloud server (`compute.drawthings.ai`) for its file list at most once a day, to mark which recipes DT+ can serve. That request carries no account, shared secret or settings. Whether Bridge Mode is on can't be read over gRPC, so the app always says "if Bridge Mode is on".

Bundled copy retrieved 2026-12-22 (68 presets). Each preset names a specific model file (e.g. `flux_1_dev_q5p.ckpt`) and renders only if Draw Things has that model.

---

## Architecture

```
DrawThingsStudio/
├── App & Navigation
│   ├── TanqueStudioApp.swift          # App entry, ModelContainer, migrations — WindowGroup root is DashboardRootView
│   └── AppSettings.swift              # @Observable settings singleton (UserDefaults)
│
├── Dashboard (default navigation as of v0.9.25)
│   ├── DashboardRootView.swift        # WindowGroup root: mode switch (dashboard/focus/projects/styleBrowser/labs/settings)
│   ├── DashboardTopBar.swift          # Wordmark, breadcrumb, persistent nav with a running-work dot
│   ├── DashboardHomeView.swift        # Continue/System/Features/Labs/Recent Generations/Projects cards
│   ├── FocusRoomView.swift            # Full-bleed canvas + filmstrip; Paint/Crop/Color-Draw edit modes, scrubber
│   ├── DashboardFocusPanels.swift     # Focus Room's accordion drawer (Prompt/Assist/Model/Parameters/LoRAs/img2img/Actions)
│   ├── DashboardLabsPage.swift        # Labs pill-tabs (StoryFlow / Cast & Staging / Story Studio / Render Queue)
│   └── DashboardDS.swift              # Isolated light "paper" design tokens for this navigation
│
├── Generate (business logic; the UI lives in the Dashboard/Focus Room above)
│   ├── GenerateViewModel.swift        # @MainActor @Observable ViewModel — the app's single Generate session
│   ├── AssistController.swift         # Assist's state and running request, root-owned so a run outlives Generate
│   ├── ConfigPickerSheet.swift        # "Recipes" sheet: your recipes, custom_configs.json and Draw Things presets
│   ├── GalleryStripView.swift         # Resizable gallery column
│   └── ImageStorageManager.swift      # Writes PNG + thumbnail, creates TSImage
│
├── DT Project Browser
│   ├── DTProjectDatabase.swift        # SQLite + FlatBuffer reader
│   ├── DTProjectBrowserView.swift     # 3-column HSplitView browser
│   └── DTProjectBrowserViewModel.swift
│
├── Style Browser
│   ├── Resources/StyleLibrary/clio-styles.json  # Upstream styles.json, unmodified (414 styles)
│   ├── StyleLibrary.swift             # Library loading, sections, prompt template, filenames
│   ├── StyleLibraryOverlay.swift      # Your added, edited and hidden styles over the bundled library
│   ├── StyleGridNavigation.swift      # Arrow-key moves through the grid and the preview sheet
│   ├── StyleBrowserStore.swift        # Sets on disk: set.json, images/, thumbs/
│   ├── StyleBrowserController.swift   # Sequential per-style renders, pause/resume/cancel
│   ├── StyleBrowserView.swift         # Set bar, filters, card grid, detail sheet
│   └── StyleEditorSheet.swift         # Add or edit a style
│
├── Palettes
│   ├── Resources/Palettes/wada-colors.json  # mattdesl/dictionary-of-colour-combinations colors.json, unmodified
│   ├── PaletteModels.swift            # Palette types, Wada loader, colour maths (hex/HSB/CMYK/LAB)
│   ├── PaletteBrowserController.swift # Filters, stars, your palettes
│   ├── PaletteBrowserView.swift       # Grid, colour panel, Send to
│   ├── PaletteEditorSheet.swift       # Make or edit a palette with sliders
│   ├── PaletteStore.swift             # palettes.json
│   ├── PaletteImage.swift             # A palette drawn as colour blocks
│   ├── PaletteExtractor.swift         # k-means extraction, nearest Wada palette
│   └── PaletteExtractSheet.swift      # Extract Palette from an image
│
├── StoryFlow (Labs)
│   ├── StoryFlowEngine.swift          # Accumulator engine: config + prompt, Loop/EndLoop, canvas ops
│   ├── StoryFlowModels.swift          # Variables, steps, workflows
│   ├── StoryFlowStorage.swift         # JSON-per-file storage, output folders, canvas PNG I/O
│   ├── StoryFlowProjectCodec.swift    # Lossless project export/import + DT pipeline export
│   ├── StoryFlowVideoFrames.swift     # Clip lengths Wan, LTX and H3 accept; frame and loop step values
│   ├── StoryFlowLoopPaths.swift       # loopSave/loopLoad path + directory-index rules, ported exactly
│   └── StoryFlowView/ViewModel/*Panel.swift
│
├── Cast & Staging (Labs)
│   ├── StoryFlowCastProject.swift     # bible.json + configs.json as one document, unknown blocks preserved
│   ├── StoryFlowCastEmitter.swift     # cast + staging → StoryFlowProject, and the two emitted files
│   ├── StoryFlowCastValidator.swift   # Every silent failure the format has, surfaced in the panel
│   ├── StoryFlowOrderedJSON.swift     # Order-preserving JSON; key order is part of the artifact here
│   └── StoryFlowCastPane/ViewModel.swift
│
├── Story Studio (Labs)
│   ├── StoryStudioModels.swift        # SwiftData schema v2: project/character/setting/chapter/scene
│   ├── StoryStudioView.swift          # Library ↔ workspace shell, outline column
│   ├── StoryStudioEditors.swift       # Project Info / chapter / character / setting editors
│   ├── StorySceneEditor.swift         # Scene editor + LLM-assist bar
│   ├── StoryStudioRenderController.swift  # Compiles a scene/chapter to StoryFlow, runs it, routes results
│   └── PageLayout/
│       ├── PagesView.swift            # Page editor: page list, canvas, Layout/Letter bars, panel inspector
│       ├── PageCompositor.swift       # Draws a page's panels and lettering, on screen and for export
│       ├── PageExport.swift           # PNG, PDF and lettering-package export
│       ├── LetteringRenderer.swift    # Balloon shapes, tails and text fitting
│       ├── LetteringScript*.swift     # Letter from Script: parsing and placing
│       ├── LetteringTranslat*.swift   # Languages, translations and the LLM translator
│       ├── LetteringPaint*.swift      # Paint with Model: prompts, paste-back, render runs
│       └── PaintedLettering.swift     # Which painted take a page shows in each language
│
├── Render Queue (Labs)
│   ├── RenderQueueModels.swift        # SwiftData axis/job models + UserDefaults-backed base settings
│   ├── RenderQueueExpander.swift      # Pure matrix → job-list expansion (axes × base config/prompt)
│   ├── RenderQueueController.swift    # Runs pending jobs, one direct render call per job
│   └── RenderQueueView.swift          # Base config, axis editor, job list (prune/reorder/pause/run)
│
├── Settings
│   └── SettingsView.swift
│
├── Support
│   ├── TanqueDS.swift                 # Tanque Design System tokens
│   ├── ImageFolderAccess.swift        # Security-scoped reads for custom folders
│   ├── LLMService.swift               # Ollama / LM Studio / Jan client
│   ├── LLMOperationLoader.swift       # File-based LLM operations
│   └── DTConfigImporter.swift         # Draw Things custom_configs.json import
│
├── Data & Persistence
│   └── DataModels.swift               # TSImage SwiftData model, ImageSource
│
└── Draw Things Integration (ported, do not modify)
    ├── DrawThingsProvider.swift        # Protocol + DrawThingsGenerationConfig
    ├── DrawThingsGRPCClient.swift      # gRPC transport (port 7859)
    ├── DrawThingsAssetManager.swift    # Local model/LoRA management
    ├── CloudModelCatalog.swift         # ~400 models from Draw Things GitHub
    ├── PNGMetadataParser.swift         # DTS, DT native, A1111, ComfyUI metadata
    └── RequestLogger.swift             # Debug request log
```

**SwiftData schema** — the core gallery model plus one schema group per Labs feature (`TanqueStudioApp.swift`, additive-only version bumps, no destructive wipe since v1):

```swift
@Model final class TSImage {
    var id: UUID
    var filePath: String
    var createdAt: Date
    var source: ImageSource       // .generated | .imported | .dtProject
    var configJSON: String?
    var collection: String?
    var batchID: UUID?
    var batchIndex: Int?
    var thumbnailData: Data?
}
```

Story Studio adds `StoryProject` / `StoryCharacter` / `StorySetting` / `StoryChapter` / `StoryScene` / `SceneCharacterPresence`; the Render Queue adds `RenderQueueAxis` / `RenderQueueJob`.

---

## Roadmap

### Completed

- [x] **StoryFlow: video lengths, Prefix and folder modes** — 0.9.72. Video Frames offers the lengths Wan, LTX and H3 accept, with the seconds shown, and warns about a typed count that doesn't fit without changing it. Frames by Dialog uses the model's own frame rate for Wan and H3 and lands on a length they accept; LTX timing is unchanged. New Prefix step. Each Save Image step in a loop can have its own start number, folder steps can loop, play once, shuffle or pick at random, and Moodboard Weights has eight slots. FastH3 is now treated as H3 everywhere, so its clips play at 24 fps. Running a workflow a second time no longer crashes the app
- [x] **StoryFlow: newer Editor projects open safely** — 0.9.72. Projects from a newer StoryFlow Editor open, and steps, values and fields Tanque Studio doesn't recognise are written back unchanged on save. Each workflow keeps its own file's shortcuts instead of borrowing the last one loaded. A file that won't open now says why. Steps switched off in the Editor show as Off and aren't run or exported, and a group's steps run in place. A run says which steps it will skip, and which menu or combobox wildcards it will loop instead
- [x] **Tiled renders and clip size fixed** — 0.9.72. Tiled Decoding returned only a small blurry preview in 0.9.69 to 0.9.71, because tile sizes went out as 0. LTX and H3 clips keep their bottom row of pixels
- [x] **Letter This Page in ⌘K** — 0.9.72. Opens the last page you had in Story Studio's page editor, ready for balloons
- [x] **Local Code as an LLM provider** — 0.9.72. Uses the server in Local Code, with no API key
- [x] **Labs → Library: check prompts for NSFW** — 0.9.71. Splits Google Takeout prompts from their glued-on negative prompt, sorts by a word list and then a local LLM, once per different prompt, in the background with pause and resume. Random samples of each group, a trial of another model on the samples, and a second check of a whole group. Only ever tags safe or maybe, never over a hand-set tag, and only uses a server on this Mac or the local network
- [x] **Labs → Library: large view and NSFW tags** — 0.9.71. Double-click or Space for a large view with zoom, paging and marking; N / M / S tags with one switch to hide NSFW and maybe; Keep and Delete shown as a coloured edge and a strip on each tile. Loading more while marking through a filter no longer skips images
- [x] **Help topics: Render Queue and Library** — 0.9.71
- [x] **Project Browser folder paths** — 0.9.71. Folders show their parent path, with Copy Path and Show in Finder, and two folders with the same name no longer list each other's projects
- [x] **Credits and licences** — 0.9.71. Corrected third-party credits, added a missing fpzip notice, and rewrote two pieces that had been ported from GPL-3.0 projects
- [x] **Compare board** — 0.9.70. Puts 2 to 16 images side by side, laid out by what differs: a row for one setting, a grid for two, otherwise a plain grid. Opens from Generate's filmstrip (⌘-click), the Render Queue, the Style Browser and ⌘K. Shared zoom and pan, A / B flipping, pick and reject, then Send to Generate, More Like This or Delete Rejected. Spec: `Docs/compare-board-spec.md`
- [x] **Cancelling a render** — 0.9.70. It no longer shows "Generated", and the Cancel button keeps its size and stays readable during a render
- [x] **Recipes: current presets, paste, one list** — 0.9.70. Draw Things' presets are downloaded from its own list once a day (the bundled copy was from June, with no Qwen Image 2.1), and the drawer's recommended settings follow. **Paste as Recipe…** saves a config copied in Draw Things without touching Generate's settings. "Saved configs" are now "recipes" everywhere, and Choose Recipe…, Use a recipe… and Cast & Staging's Assign… all list the same three groups. StoryFlow's import of `custom_configs.json` no longer skips every config
- [x] **Which models DT+ has** — 0.9.70. Recipes are marked **On this server**, **On DT+** or **Not found on either**, from the connected server's list and the cloud's own. Warnings about a missing model now say which case it is, and a DT+ model is always stated as a condition on Bridge Mode. The Render Ledger reads **ok if via DT+** for those renders instead of flagging them
- [x] **Removing and deleting images** — 0.9.69. In Pages, right-click a panel (or press Delete) to empty it, a take to remove it from its scene, or a gallery image to delete it. Deleted files now go to the Trash, the question says how many Story Studio scenes use the image, and Generate's **⋯** menu can delete only the images no story uses
- [x] **Clear the request log and render history** — 0.9.69. Settings → Diagnostics has a **Clear…** button for each; both keep prompts on disk
- [x] **Qwen Image 2.1 renders no longer come out pink** — 0.9.69. Its finished pixels were being decoded as an SDXL latent
- [x] **Pages lettering** — 0.9.69. The page editor's Letter mode adds speech, thought, caption and sound-effect balloons over the art, with a project-wide style and per-balloon changes. **From Script…** makes them from a pasted lettering block or the scenes' Narrator and Dialogue. Lettering can be translated (LLM, by hand, or strings files out and back) and exported per language, or as a package for a reader app. **Paint with Model…** has an edit model paint the balloons, or anything you describe, into a new take, one per language.
- [x] **Dashboard: a panel for every Labs tool** — 0.9.68. One tile per Labs tab (StoryFlow, Cast & Staging, Story Studio, Render Queue, Library, Writing Desk, Ledger, Film Finish), each opening its own tab; Palettes added to Features. Quick Start's four preset panels and the bottom Labs card are gone.
- [x] **Film Finish keeps its work** — 0.9.68. The image, settings and LUT survive switching Labs tabs or sections (held by the window, like the Palettes filters); quitting clears them.
- [x] **Film Finish** — 0.9.67. Labs → Film Finish (and a Dashboard tile) finishes a copy of an image, applied last, after any edit-model pass (edit models like Klein, Qwen Image and Fibo strip film character). **Halation**: highlight bloom with a red-orange fringe, with threshold, softness, radius (relative to image size, so the preview matches the export), strength, core protection, tint and Screen/Add blend, each slider with step arrows. **LUTs**: 3D `.cube` files, looked up in sRGB, with their own strength. Hold to see Before; Export PNG keeps a render's Draw Things metadata; with Show halation only, Export Halation PNG saves the glow on black for layering elsewhere. Help topic added. Later: grain, glow, vignette, saved looks applied across a batch, and storing a finish on each image. Spec: `Docs/film-finish-spec.md`
- [x] **A missing image's error no longer grows the window** — 0.9.67. On an Intel iMac, clicking a gallery thumbnail whose file was deleted pushed the window past the bottom of the screen: the error's long path, wrapping at a near-zero width, set the window's minimum height. The Generate canvas now never sets the window's size, and the error shows three lines with the middle of the path cut. Confirmed on the iMac.
- [x] **Talk sees the render** — 0.9.66. An eye in the Talk bar sends the image on the canvas (or the video frame on screen) with your words, so "less busy" or "fix the lighting" is judged against the actual picture; a thumbnail shows exactly what goes, and an **improve this?** chip asks for suggestions. Off by default, per session, because it needs a vision model (qwen3-vl, gemma3, llava), takes longer, and some vision models refuse adult content. With an Ollama preset Talk asks the server whether the model can see images (`/api/show` capabilities) and greys the eye out if not; elsewhere a model that refuses the image gets **Ask without the image**. Design: `Docs/talk-sees-render-design.md`
- [x] **StoryFlow `interrogate` runs in Tanque Studio** — 0.9.66. The last of the 260723 prompt instructions: ask a question about the canvas, and the answer is appended to the accumulated text, exactly as Draw Things does (`concat + answer`). It runs on your LLM preset, which needs a vision model (qwen3-vl answered in under 5 s on an M4), through the image call Assist's describe-an-image already uses; in Draw Things it still runs on Draw Things' answer model, and the step card says which. Authorable from the add-step menu (out of scope until now, spec §6.1)
- [x] **Talk to the studio** — 0.9.66. Say a change in plain words over the Focus Room canvas (⌘L: "warmer", "less busy", "4 seeds", "portrait") and your local LLM preset proposes exact settings changes, shown as old → new before anything renders; then Render, Apply without rendering, or Cancel. This pass covers the settings the recipe catalog lists plus the prompt, with clamping and dropped keys explained in plain words, Apply through the recipe drawer's Replace (toast Undo and Edit ▸ Undo) and amber marks on what changed. Still to come: model and LoRA swaps, multi-turn follow-ups, proposal history, the compare board (requests that look at the image: see Talk sees the render)
- [x] **Recipe undo in the Edit menu** — 0.9.66. Every recipe load, Choose Config's Apply, Paste Config from DT and Send to Generate goes on the window's undo list, named for what it was ("Undo Send to Generate", "Undo Load …"), so **Edit ▸ Undo** (⌘Z) can take it back after the toast has gone, several steps back, and ⇧⌘Z redoes it. The toast's own Undo now stays 30 seconds and points to ⌘Z
- [x] **Library scan no longer freezes the window** — 0.9.66. Adding a folder in Labs → Library read every image on the main thread, so the window stopped responding until the scan finished; 0.9.65 and earlier have this. The scan and its file reads now run in the background, in parallel, guarded by a test that fails if a scan reports progress from the main thread
- [x] **Help topics for the 0.9.64–0.9.66 features** — 0.9.66. New topics for the ⌘K command bar, Recipes (chips, the change list, + Parameter, Undo) and the Render Ledger with the activity strip, beside Talk to the studio's own; Pattern source added to *img2img & Moodboard*; Generate, Project Browser and Presets topics updated for the change list and Undo. 15 topics, with a test that every listed topic is bundled, in order
- [x] **Send to Generate clears LoRAs the render didn't use** — 0.9.65. From the Project Browser or Story Studio, a render made without LoRAs left Generate's previous LoRAs in place; the send now clears them, and its Undo puts them back
- [x] **Recipe drawer** — 0.9.65. A Recipe section in Generate's drawer showing only what differs from Draw Things' recommended settings for the model, as chips that open the section they belong to, with saved recipes and a "this replaces N settings" change list (plus Undo) before any load overwrites the drawer, Send to Generate from other screens included; and "+ Parameter" for the 41 Draw Things settings Generate had no control for (ControlNet aside). Plan: `Docs/recipe-drawer-plan.md`
- [x] **Render ledger and activity strip** — 0.9.65. Every render from every surface (Generate, inpaint, the Render Queue, StoryFlow, Story Studio, the Style Browser) gets one row in Labs → Ledger: what was asked, what Draw Things sent back, the stages and how long each took, and a flag when they don't match (a short clip, extra images, a model the server doesn't list). A strip in the top bar shows what's rendering anywhere in the app, what's queued behind it, a time left from past renders of the same model and size, and anything flagged since you last looked. Plan: `Docs/render-ledger-plan.md`
- [x] **⌘K command bar** — 0.9.64. One search box from every screen (⌘K or the "Do anything…" pill) that runs actions the app already has: go to any section or Labs tab, switch Draw Things server and LLM presets, Generate or Cancel, Copy Config for Draw Things, pick an Assist operation (it opens, it doesn't run), act on the canvas image (img2img source, moodboard, Extract Palette), open a DT project by name, and search the Library when nothing else matches. A second way in; no menu or button moved
- [x] **Score this clip** — 0.9.64. Give a clip a soundtrack from a TanqueLoops loop or a YuE2 song, mixed with or replacing Draw Things' own audio, and export the scored movie. Spec: `Docs/yue2-score-clip-spec.md`
- [x] **Pattern source (TanquePatterns)** — 0.9.64. **Pattern…** in Generate's img2img section makes a square or hexagonal star pattern (TanquePatterns2, pinned) at the canvas size and sets it as the source, moving Strength to 0.88 when it's outside 0.85–0.90, with Revert. Ground and line colours steer the material
- [x] **Labs → Library: projects and multi-select** — 0.9.62. Projects you fill by hand (a cover and notes, remembered by file so they survive rescans, Cull and Restore), smart projects that save a search, and ⌘-click / ⇧-click / ⌘A multi-select to add to a project, send up to 8 to the moodboard, copy out, or mark at once. Plan: `Docs/library-plan.md`
- [x] **Labs → Library prototype** — 0.9.59. Indexes image folders where they are (Draw Things, A1111 and ComfyUI PNGs, Google Takeout `.json`) and searches them by prompt, model, LoRA, size and date, with Load into Generate; X / P / U marks, "has a copy elsewhere", and a Cull folder with Restore
- [x] **Save Source leaves unchanged files alone** — 0.9.55. Cast & Staging's Save Source skips a file whose JSON on disk already matches what it would write, so the hand formatting of the file you didn't edit survives. Guarded by a test that hand-formats `configs.json`, saves a cast edit, and checks the file byte for byte
- [x] **In-app updates (Sparkle)** — 0.9.54. Tanque Studio checks for a newer GitHub release on launch and from **Check for Updates…** under About, shows the release notes, then downloads, installs and relaunches on the user's OK. The appcast is signed and hosted with each GitHub release, and the updater works inside the app sandbox. Settings → Updates controls automatic checks and downloads. The first real update from GitHub happens with 0.9.55
- [x] **Assist keeps running in the background** — 0.9.54. An Assist operation started in Generate keeps running when you leave Generate or collapse the Assist section, and its result or error is waiting when you come back. Its state lives in a root-owned controller, with a Stop button and a running dot beside Generate in the top bar
- [x] **Style Browser as a main section** — 0.9.54. Out of Labs and into the top bar beside Generate and Project Browser, with its own breadcrumb, Dashboard tile, Help topic and place in the screen-transition order. A batch keeps running across sections
- [x] **Your own styles in the Style Browser** — 0.9.54. Add, edit and remove styles (name, style paragraph, category), stored as an overlay on top of the bundled clio-style-preview library, which stays byte for byte as shipped. Revert one edited style, or restore all the defaults; your styles are badged and filterable. Old rendered sets keep loading because bundled styles keep their name as their ID
- [x] **Arrow keys in the Style Browser** — 0.9.54. Move a highlight across the grid with the arrow keys and open it with Return or Space; in the preview sheet, ← and → flip to the previous and next style in the grid's order and filters, stopping at the ends, with small ‹ › buttons too. Text fields keep their arrow keys
- [x] **README screenshots** — Dashboard, Focus Room, DT Project Browser, and Render Queue, captured against a real project and a real video series so the shots show grouped clips and a populated job list rather than empty states. Unblocked by granting Screen Recording permission to Claude, the app hosting this project's coding sessions — the demo GIF is the one piece still open, see Backlog
- [x] **StoryFlow 260723 Phase 3 — native execution** — `concat`, `wildcard` and `sweep` (stateful loop/once/shuffle/random trackers), `size`, `frames`, `negPrompt`, `adaptSize`, `moodboardWeights`, `moodboardRemove`, `inpaintTools`, `framesDialog`, and a human-in-the-loop `approve` sheet all run in-app with no DT script. Adopts the `concat` accumulator semantics, which retires the export re-emit hack
- [x] **StoryFlow 260723 Phase 2** — the 34-entry instruction schema table, a generic step card that renders any entry, and the exit criterion: a Tanque Studio-authored project run in the StoryFlow Pipeline script
- [x] **DT Project Browser — video clips** — frames collapse into one cell per clip, hover to play, scrub and hear audio in the detail panel, export cover frame / all frames / `.mp4` **with the clip's soundtrack muxed in as AAC**, Delete Series
- [x] Generate workspace — four-panel layout, canvas zoom/pan, gallery strip
- [x] Full generation config — all Draw Things parameters, LoRAs, img2img, batch
- [x] Config presets — import from Draw Things `custom_configs.json`
- [x] Canvas size presets and aspect ratio tiles — dimensions land on Draw Things' 64px grid via a four-corner search (`CanvasSizing`) that keeps the closest ratio rather than rounding each axis on its own, and a chip reads as active when it is the canvas that chip produces
- [x] Moodboard — gRPC reference/shuffle hints with per-image weights
- [x] Assist tab — LLM operations with file-based operation definitions
- [x] Actions tab — round-trip send to generate, crop-to-zoom img2img
- [x] DT Project Browser — SQLite + FlatBuffer, pagination, Send to Generate
- [x] gRPC transport with streaming progress
- [x] Host connection history dropdowns
- [x] StoryFlow v2 — accumulator workflow engine, Loop/EndLoop, canvas ops, project codec, DT pipeline export
- [x] PNG metadata embedding — EXIF UserComment (DT-compatible) + IPTC, resolved seeds (never -1)
- [x] Custom save folder — security-scoped bookmarks, restart-safe gallery reads
- [x] Shared secret support for protected Draw Things servers
- [x] Batch seed parity — xorshift32 per-image seed derivation matching Draw Things exactly
- [x] DT metadata protocol parity — integer sampler/seedMode enums in v2 metadata
- [x] Seed randomization — dice button + randomize-each-run toggle, -1 sentinel eliminated from UI
- [x] Built-in presets — bundled Draw Things community-models configs
- [x] Resolution Dependent Shift — Generate toggle with auto-computed shift for rectified-flow models (v0.9.17)
- [x] Connection & inventory UX — secret normalization + reveal toggle, model-list refresh, connection-cause banner, unknown-model handling, search-first model picker (v0.9.19)
- [x] Canvas editing — View / Paint / Crop modes on the Generate canvas: inpainting (paint mask → regenerate region via gRPC), crop-to-img2img, stroke undo/redo (v0.9.20)
- [x] LLM Operations on a remote/custom volume — configurable operations folder with a security-scoped bookmark (v0.9.21)
- [x] StoryFlow pipeline fixes, pane-switch state persistence, DT+ bridge compatibility (v0.9.21)
- [x] Color draw canvas mode — paint colored strokes on an image or blank canvas, flatten to img2img source for edit models (Qwen Image Edit, FLUX.1 Fill) or save to gallery
- [x] Canvas-edit lifecycle fixes — mid-render gallery navigation no longer overwrites the selection; fully-erased masks can't trigger a no-op inpaint
- [x] Zoom while painting — pinch zoom + ⌥-drag pan in paint/crop/color-draw modes, screen-constant brush, shared zoom state with view mode
- [x] Left panel tightening — collapsible sections with persisted state, basic/advanced config split
- [x] Shared secret on Echo — model/LoRA inventory loads on protected servers (upstream PRs [#16](https://github.com/euphoriacyberware-ai/DT-gRPC-Swift-Client/pull/16)/[#17](https://github.com/euphoriacyberware-ai/DT-gRPC-Swift-Client/pull/17) merged 2026-07-03, adopted + verified live)
- [x] Story Studio Phase 1 — data models (SwiftData schema v2), project library with create/rename/duplicate/delete (spec: `Docs/story-studio-v2-spec.md`)
- [x] DT Project Browser bulk export — ⌘-click multi-select, Export Selected / Export All, stored full-size JPEGs written byte-for-byte
- [x] Leaving paint mode cancels an in-flight inpaint (closes the last v0.9.20 known-minor)
- [x] Story Studio — project/character/setting/chapter/scene management, live prompt assembly, compile-to-StoryFlow render pipeline with variant approval (Phases 1–3; Phase 4 extras still upcoming)
- [x] Video generations — DT frame series captured as one grouped gallery item (previously all frames past the first were discarded), frame scrubber, export frames / assemble .mp4, frame count unclamped beyond DT client defaults
- [x] Learnability Phase 1 — first-run welcome flow, markdown-driven in-app Help (10 topics), empty-state coaching, tooltip audit
- [x] Connection reliability — bounded timeout on gRPC asset fetches, a refresh button that always works, Test Connection that checks the real secret, an honest connected/disconnected signal instead of a cosmetic one
- [x] Story Studio Phase 4 — Send to Generate from a rendered variant, chapter contact-sheet export (image sequence/storyboard/comic grid, PNG+PDF), per-field LLM enhance + one-shot narrative writer on scene text
- [x] Learnability Phase 2 — TipKit tips for hidden gestures (⌥-drag pan, ⌘-click multi-select, paste-config, dice/randomize, RDS); Story Studio help topic rewritten as a numbered walkthrough
- [x] StoryFlow 260723 Phase 1 — Editor-saved projects load again. Values written as JSON numbers (`frames`, `frames8`, `moodboardRemove`) used to throw and take the whole project with them, so no Editor-saved video project had ever opened. Loop count/start are no longer silently discarded, and object-valued instructions export as real JSON rather than quoted strings. The pipeline export now matches the format author's own export byte-for-byte on a reference project — 20 of 20 instructions, zero differences — guarded by a checked-in fixture and harness (spec: `Docs/storyflow-260723-spec.md`)
- [x] Run warnings — before a StoryFlow run, Tanque Studio says what it will skip and whether that changes the render, and flags the case where a project has no Generate step and so produces nothing at all
- [x] StoryFlow test hardening — the round-trip checks (including the diff against the format author's own reference export) moved out of a hand-run script and into the test suite, plus a third real project as a fixture
- [x] Config parity Batch D — tiling: Tiled Diffusion and Tiled Decoding, each with tile size and overlap, in a new Tiling section. Sizes are entered in pixels the way Draw Things itself reports them, and converted at the wire boundary — the opposite convention from Hires Fix, where the client does that conversion. Defaults match what was already being applied invisibly, so turning the section on changes nothing until you do
- [x] Draw Things client bump (`c8f8493`) — unblocks config-parity Batch D. Note that seedMode 2/3 encoding changes output for the same seed, and the default seed mode is Scale Alike
- [x] StoryFlow design pass — StoryFlow moved onto the Dashboard's paper palette, with seventeen per-step-type colours replaced by six semantic accent families (accumulator / render / canvas / clear / flow / inert) and a shared step-card chrome, so Phase 2's step cards are authored once rather than built and then restyled
- [x] Imported StoryFlow projects actually render — Draw Things' `prompt` instruction both sets the text and renders, while Tanque Studio splits those into two steps, so every Editor-authored project used to walk all its steps and report "Run complete" over an empty gallery. Import now synthesises the render step, and export drops it again, so the pipeline output is byte-for-byte unchanged
- [x] Video series in the DT Project Browser — a clip collapses into a single cell badged with its frame count instead of flooding the grid with N loose frames (one real project goes from 1,437 rows to 157 cells), with Delete Series as one action. Draw Things exposes a real series key (`clip_id` + `index_in_a_clip`, plus a `Clip` table carrying count and fps), so the grouping is exact rather than heuristic, and it happens before pagination so a clip is never split across a page boundary
- [x] StoryFlow 260723 Phase 2 — author the new instructions. A declarative schema table (34 instructions, transcribed from the format author's editor rather than invented) plus one generic step card that renders any entry from it, so `concat`, `wildcard`, `sweep`, `size`, `negPrompt`, `approve`, `framesDialog` and the long passthrough backlog are all authorable from the add-step menu. Export-only — these run inside Draw Things. **Verified the way that actually counts**: a workflow authored from scratch in Tanque Studio was exported, pasted into the StoryFlow Pipeline script in Draw Things, and run. Preflight passed and three images rendered, with the prompts, guidance sweep, seed and dimensions read back out of Draw Things' database to confirm `concat` assembled around the wildcard with exact spacing and `sweep` reached a real config field as real numbers. `interrogate` is deliberately excluded and stays passthrough-only
- [x] Clips play in the DT Project Browser — hover a video render and it plays in place at the frame rate Draw Things recorded; click it and the detail panel gives play/pause and a frame scrubber. Playback decodes the clip's frames once and draws one per display tick rather than assembling a movie, and the frame shown is derived from elapsed time, so a dropped tick costs one frame instead of putting playback behind the clock. Export asks what you want: the cover frame, every frame as numbered JPEGs, or an assembled .mp4 at the clip's own frame rate
- [x] DT Project Browser on the Dashboard palette — the last screen still asking for a dark colour scheme inside the Dashboard's light shell
- [x] StoryFlow canvas resize on `size` / `adaptSize` — both used to set the config and leave the canvas image at its old dimensions, so a following img2img below full strength rendered at the old size. The canvas is now trimmed to the new dimensions as a centred crop, and it only ever trims: growing a canvas in Draw Things reveals empty space, so padding an img2img source with invented pixels would be worse than leaving that axis alone
- [x] Render dimensions floored to a multiple of 64 — Draw Things silently floors width and height, so a 700×500 request came back 640×448 while the config saved beside that image still claimed 700×500. Since a stored config exists to make a render reproducible, one that doesn't describe its own PNG defeats the point. Now applied on every render path — both Generate entry points and StoryFlow. Floor, never round: 700 becomes 640, not the nearer 704
- [x] Settings on the paper palette — the screen painted itself dark inside the app's light shell, so every control the system draws for itself resolved for the wrong scheme and vanished: Shared Secret, API Key, both Test Connection buttons, both Browse buttons. Fixed in both hosts, the Dashboard page and the ⌘, window
- [x] Opening an output folder in Finder — a sandboxed app cannot hand Launch Services a path it holds no live claim on, so the folder buttons failed for image folders outside the container. Writing already worked, which disguised it as a Finder quirk
- [x] A render can't hang forever — a Draw Things server that accepted the connection but never answered left every render path waiting indefinitely with no error: Generate, inpaint and StoryFlow alike. Renders are now bounded by a watchdog whose budget is derived from the request (dimensions, steps, frames, batch) rather than fixed, because a legitimate render takes minutes and a long video render takes hours. Only the cheap calls had been bounded before
- [x] Pasted configs apply in full — a config pasted into a StoryFlow config step applied most of itself and silently dropped the rest, so an XL Magic config gave correct latent scaling with no hires fix and no tiling. Fourteen fields now apply that previously did not, including Draw Things' own metadata shape that writes the hires-fix first pass as a single `1024x768` string
- [x] SDXL size conditioning + XL Magic — SDXL takes six latent size-conditioning values that rescale latent data across overlapping render steps, from composition through to fine detail. They interact, and most of the 887 million combinations distort the image, which is why almost nobody touches them. All six are now modeled end to end (wire, saved metadata, StoryFlow config merges and sweeps), and the drawer gains an **XL Magic** section: a native port of wetcircuit's Draw Things script that constrains all three to one shared eight-entry table, so there are 512 sane combinations chosen with three sliders. StoryFlow's `xlMagic` instruction executes natively as part of the same work. Verified on the wire against a live server — the six values appear in the request log and Draw Things returns an image
- [x] Export All exports what the grid shows — bulk export walks the browser's grouped cells rather than raw database rows, so a five-clip project no longer writes ~1,285 loose frames named by rowid. When the export contains a clip, a sheet asks what a clip becomes (cover image / every frame as JPEG / one `.mp4` per clip with its soundtrack) — the same three choices Export Series offers for one clip, applied to all of them. The sheet, the folder panel and the final summary all count from the same plan the exporter executes, so the promise and the result cannot diverge. Verified end to end on Apple Silicon and on an Intel iMac
- [x] Metadata (raw) in the Focus Room drawer — the current image's metadata record exactly as it arrived, pretty-printed when it's JSON, verbatim otherwise, with Copy. Works for dropped files and gallery renders alike, and shows every key in the file including the ones Generate does not yet apply — the diagnostic half of the lossy-import roadmap item
- [x] Dashboard + Focus Rooms navigation (v0.9.25) — real home screen (Continue card, live system status, Quick Start presets, Recent Generations, Projects/Labs mini-lists) replaces landing straight in Generate; Focus Room's full-bleed canvas + single accordion drawer replaces the four stacked panels for everyday use. Full feature parity with the classic Generate view: LLM Assist, complete Actions (Save/Copy/Send/video export), error/warning surfacing, Paint/Crop/Color-Draw editing, Video Generations batch grouping + frame scrubber. Chosen after a layout-forks spike comparing three navigation concepts.
- [x] Draw Things-compatible PNG metadata, verified against DT's own writer — the short-key JSON now matches DT's schema field-for-field (`ImageConverter.imageData(from:)`), including LoRA entries under DT's own `model` key, DT's exact conditional gating for shift/mask-blur/tiling/refiner/SDXL fields, and a namespaced `tanque` object for the handful of fields DT has no key for. The old `v2` camelCase blob is gone — DT's own reader never consumed it. Fixes a real interop bug along the way: Tanque Studio's "Nvidia GPU Compatible" seed mode is now respelled to DT's exact "NVIDIA GPU Compatible" at the write boundary, so the setting survives a round trip through Draw Things instead of silently degrading to Scale Alike
- [x] Generate's metadata applier widened to the full field set — `applyMetadataToConfig` used to restore only 10 of the ~39 fields `DrawThingsGenerationConfig` and `PNGMetadata` both model (model/sampler/steps/guidanceScale/seed/seedMode/width/height/shift/strength); LoRAs, refiner, mask blur, hires fix, tiling, SDXL conditioning, TCD gamma, cfg-zero-star and resolution-dependent shift were parsed and silently discarded. Merging is additive — a field the source doesn't carry leaves the current config untouched rather than resetting it. Found and fixed two more interop gaps in the process: the gallery's own config round trip (`encodeConfig`/`decodeConfigJSON`) was missing hires-fix, tiling and refiner on the read side even though the write side already carried them, and a genuine Draw Things PNG's seed-mode spelling had no inverse mapping back to Tanque Studio's own picker strings
- [x] Story Studio configs, all four steps — "Use a saved config…" in Project Info picks from the app's saved `#config` workflow variables and copies the JSON in (snapshot, not a live reference, per the reproducibility call below); a Settings → Story Studio picker names which saved config new projects start from, retiring the rebuild-to-tune literal; a shared "Use as Story Studio Base…" menu reaches the same mechanism from the DT Project Browser, Generate, and a StoryFlow config variable's own editor; and that same menu's **New Project…** (step 4) starts a story from a render — a new project seeded with both the render's config and its image as the project's cover, the thing `StoryProject.coverImageData` never had a writer for until now. Not offered from the StoryFlow config-variable editor, the one call site with no image behind the config
- [x] Render queue — matrix in, job list out, replacing the Labs "Workflow Builder / Coming soon" stub. Define axes (prompt, negative prompt, model, sampler, seed mode, LoRA sets, steps, seed, guidance scale, strength, shift) over a base prompt/config, Expand into a flat list of concrete standalone jobs, then prune, reorder, pause, run. Each job's config is captured with `JSONEncoder` directly on the full config struct — every field, not a hand-maintained subset — so a row stays reproducible after the axes that produced it change, and LoRA sets get a `file@weight, file@weight` line syntax, the one axis sweep/scripting genuinely cannot express. Runs one direct render call per job rather than compiling to a StoryFlow workflow, since an already-expanded job has no loops or variables left to resolve — failure isolation (one bad job can't abort the rest) falls out of a plain per-iteration try/catch with no engine changes needed. Verified against a live remote Draw Things server: a real two-model queue ran end to end, both jobs resolved genuine (never `-1`) seeds and landed correctly in the gallery
- [x] README polish (text/structure) — StoryFlow, Story Studio, and Render Queue had no `## Features` entries at all despite being three of the app's six major surfaces; added one section each. Removed an exact duplicate bullet in Completed, corrected the Architecture tree (still named the retired "Workflow Builder" tab, and had no file listing for Story Studio or the Render Queue), and fixed the SwiftData schema description, stale since Story Studio's schema v2 landed. Screenshots and a demo GIF are still open — see Backlog
- [x] **StoryFlow Phase 4/5/polish, all three** — `enhance` executes natively, reusing the same `LLMService` call Story Studio's scene fields already make, and drops out of preflight's skipped list; `removeBkgd` and `maskFG` execute via `VNGenerateForegroundInstanceMaskRequest` on the live canvas, following the engine's existing `.crop` pattern; and a `.image`-type StoryFlow variable can finally have an image attached to it at all — there had been no drag-drop *and* no file picker, so the field the engine reads was unreachable from the UI. `interrogate` and the remaining Vision ops stay deferred for the reasons in Backlog: they need a multimodal LLM call that doesn't exist yet, or an API that doesn't cover the operation
- [x] **Multi-loop projects run correctly** — two real divergences from the StoryFlow Pipeline script, both of which only bite on a project with more than one loop block, which is why nothing had caught them. `globalLoopCounter` was never reset when a loop depleted, so a second loop block started at the first one's final count and every pass drew the *previous* item's card — six plausible, finished, uniformly mismatched renders with no warning. And `loopSave`/`loopLoad` had no executor at all, so a project that saved stills in one loop and read them back in the next rendered the first half and silently saved none of it. Both fixed, with `getDirectoryByIndex`'s numeric-then-alphabetical sort ported exactly rather than approximated — a different tie-break silently changes which saved image pairs with which pass. One deliberate deviation: loop paths resolve against the run's own timestamped output folder rather than `~/Pictures`, following the existing canvas save/load precedent, so a two-phase project must be run in a single pass in Tanque Studio
- [x] **Cast & Staging (Labs) — authoring a two-phase project without hand-writing JSON** — a cast table and a staging panel over a project folder's `bible.json` + `configs.json`, emitting the StoryFlow project and its Draw Things instruction array from them. The design decision underneath it is that the bible stays canonical and the emitted `.json` stays a build artifact: there is no editor for the emitted project, because hand-editing it is the only way this format's two silent failures get in. Validation ports every check into the panel, and a failure blocks emission rather than warning, since each one produces a finished, plausible-looking, wrong set of renders. The Python generator stays as the headless path and the fixture writer, pinned to the Swift emitter by a test that compares the emitted files **byte for byte** — a structural comparison would pass while the two disagreed on key order inside a wildcard's value string, and that string is the artifact
- [x] **Video handling — the general pass** — closes out the item. The two open scoping questions (a wider look at series outside the DT Project Browser; whether "expandable in place" from spec §7 is still wanted) were reviewed and dropped — the concerns they were tracking are already addressed by the clip playback, detail scrubber, and grouped browser cells shipped earlier. The one concretely-scoped piece — `VideoAssembler.swift`, the frame scrubber, the Export Frames/Export Video/Delete Series menu items, and `numFrames`'s clamping — is done: exported movies now embed the same DT-compatible metadata JSON a still PNG carries (the plumbing existed, neither call site was passing it); GenerateView's and FocusRoomView's near-identical scrubbers are now one shared `SeriesScrubberView`; "Export Video" is "Export Movie" everywhere, matching the DT Project Browser's existing vocabulary, and "Delete Series" states its frame count consistently; StoryFlow's word-count-derived frame count is capped at 257, Draw Things' own UI ceiling, while Generate's free-form field and JSON-paste path stay deliberately uncapped

- [x] **Palettes** — 0.9.59. A top-bar section after Style Browser for Sanzo Wada's 348 colour combinations (bundled from mattdesl/dictionary-of-colour-combinations, MIT): filters, colour values with Copy, Send to Generate's moodboard or canvas as a colour-block image, stars, palettes of your own with RGB/HSB/LAB sliders, and Extract Palette from an image with the closest Wada match by LAB distance

### Upcoming

- [ ] **Custom Style Browser categories** — follow-up to your own styles (shipped in 0.9.54): your own categories alongside the bundled ten. The overlay file already has room for a category list, so this needs no migration
- [ ] **Cast & Staging: keep the formatting inside an edited source file** — since 0.9.55, **Save Source** leaves a file whose content didn't change exactly as it was, so a cast-only edit no longer touches `configs.json`. A file you did edit is still rewritten through the structured serializer, which normalizes its whitespace (blank lines between blocks go, inline objects expand); content, keys and key order are unchanged. Fixing that means editing the source text in place rather than re-emitting the document

**Dropped, not deferred**: promptInstruction's "replace mode" toggle. StoryFlow already has a standalone **Clear Prompt** instruction (`WorkflowStepType.clearPrompt`), and Story Studio's own compiler already uses exactly this composition — a Clear Prompt step immediately before a scene's prompt — to reset rather than append. A toggle would just be a second way to do what two existing instructions already do. One real caveat carried forward: Clear Prompt runs correctly in TanqueStudio's own engine but is silently dropped on export to DT's actual pipeline format (`StoryFlowProjectCodec.swift:350` — DT only clears its accumulator as a side effect of an empty-prompt render), so a TS-authored "replace" sequence won't round-trip its clearing behavior back into DT's own scripting tool. Pre-existing limitation, unaffected by this decision either way.

### Backlog

- [ ] **README demo GIF** — a short GIF of one real workflow end to end. The four stills (Dashboard, Focus Room, DT Project Browser, Render Queue) are done — Screen Recording permission was granted to Claude 2026-08-01, `screencapture` works fine now
- [ ] StoryFlow: remaining Vision-framework ops — `maskBody` (no single Vision API covers per-body-part segmentation), `depthExtract`/`depthCanvas`/`depthToCanvas` (fidelity risk vs. DT's own depth model), `poseExtract` (Vision's joint names need mapping to DT's undocumented pose JSON shape), `askZoom`/`maskAsk` (they need an LLM to answer about the image, which `interrogate` now does, plus a mask or crop from its answer)
- [ ] **Style Browser: Reveal in Finder** on a rendered card's right-click menu. Reveals the full-size render, not its thumbnail. Renders live inside the app's own container (`~/Library/Containers/…/Application Support`), so Finder opens a deep Library folder; and a render renamed or moved there leaves a blank card, since the set records each file by relative path
- [ ] **Labs → Library, later phases** — the prototype (0.9.59), projects (0.9.62), and NSFW tags with the prompt check (0.9.71) are in. Still to come from the plan: characters with reference images, Takeout albums as projects, a lexicon with manual and bulk tagging, and AI tagging against it. Also a picture check for images whose prompt says too little, after a 200-image accuracy trial. Plan: `Docs/library-plan.md`
- [ ] Soft-edged inpaint brush (mask transport is binary today)
- [ ] **Palettes: palette into prompt** — append the palette's colour names to the Generate prompt
- [ ] **Palettes: export the colour-block image** — save the image Send to already draws (for img2img or an edit model elsewhere) as a PNG
- [ ] **Palettes: layout pages** — use a palette for page backgrounds and lettering
- [ ] **Generate's right sidebar** — redesign it to match Draw Things' own right sidebar layout more closely (Ned's ask, 2026-12-12)

---

## Known Limitations

- ~~Model list may be empty on a shared-secret-protected server.~~ **Fixed.** The gRPC `Echo` call now sends the shared secret ([upstream PR #16](https://github.com/euphoriacyberware-ai/DT-gRPC-Swift-Client/pull/16), merged 2026-07-03), so the model/LoRA inventory loads correctly on protected servers.

---

## Acknowledgments

- [Draw Things](https://drawthings.ai) by Liu Liu
- [DT-gRPC-Swift-Client](https://github.com/euphoriacyberware-ai/DT-gRPC-Swift-Client) — Swift gRPC client library for Draw Things
- [dtm](https://github.com/kcjerrell/dtm) by KC Jerrell — FlatBuffer schemas and database parsing approach that informed the DT Project Browser; its clip playback design (decode once, blit one frame per display tick, index derived from elapsed time); and its `.mp4` export, which is where the audio-tensor layout, the AAC and BT.709 choices, and embedding the generation config in the exported file all come from. dtm reaches those through `ffmpeg` and Tanque Studio uses AVFoundation.
- wetcircuit (Cutscene Artist): [StoryFlow](https://cutsceneartist.com/DrawThings) (the project format, the instruction set and the Pipeline script that Tanque Studio's StoryFlow engine follows, including its wildcard tracker) and the XL Magic Config script whose size tables the XL Magic section uses. Used with permission.
- The Style Browser's library of 414 style prompts was compiled by u/Dear-Spend-2865 and is used with credit as requested
- [clio-style-preview](https://github.com/lumenastrum/clio-style-preview) by lumenastrum (MIT) — the curated `styles.json`, its prompt template, and the idea of a style gallery rendered from it
- [dictionary-of-colour-combinations](https://github.com/mattdesl/dictionary-of-colour-combinations) by Matt DesLauriers (MIT) — the colours and palettes of Sanzo Wada's *A Dictionary of Color Combinations* behind the Palette Browser, bundled from commit `c142bd0bc804`
- **Third-party licenses** — the license text and NOTICE file of every bundled package and resource are in [`THIRD_PARTY_NOTICES.txt`](DrawThingsStudio/Resources/THIRD_PARTY_NOTICES.txt) (generated by `Scripts/make_notices.py`) and in the app under Tanque Studio → Acknowledgements… and Settings → About

## License

[MIT License](LICENSE)

Tanque Studio is an independent project. It isn't made by, affiliated with or endorsed by Draw Things or Liu Liu; the Draw Things name is used only to say which app it works with.

# Recipe drawer — plan (UX prototype 2)

Branch `feature/recipe-drawer`, worktree `.claude/worktrees/recipe-drawer`, cut from `main` at
`6191a0c` (0.9.64). Spec: "Tanque Studio: nine UX prototypes", board **2 Recipe drawer**
(<https://claude.ai/artifact/QnG6hecpVtNiRTVopJJMVw>, `project/P2-RecipeDrawer.dc.html`).

**Status: waiting for Ned's OK.** No code is written yet.

---

## 1. What the board claims, checked against the code

| Board says | Code says |
|---|---|
| "Twelve accordion sections" | **True.** `FocusRoomDrawer` (`DashboardFocusPanels.swift:41–58`) has Prompt, Assist, Model, LoRAs, Canvas Size, Parameters, Hires Fix, Tiling, XL Magic, img2img & Moodboard, Actions and Metadata (raw). "Compose" isn't a section: it's the composer sheet that opens from Prompt. |
| "Draw Things has 83 config keys" | **True, once `id` is left out.** DT's `JSGenerationConfiguration` (`draw-things-community/Libraries/Scripting/Sources/ScriptModels.swift:100–184`) has 84 properties; `id` isn't a setting. |
| "…of which the app models about half" | **Exactly half.** `DrawThingsGenerationConfig` (`DrawThingsProvider.swift:71`) covers **41** of the 83. The other **42** never reach Draw Things (list in §4). |
| "Loading a config silently overwrites what you had" | **True** for Choose Config… → Apply, Paste Config from DT, Send Config / Send All, and the cross-screen Send to Generate buttons. None of them show what changes. |
| "+ Parameter makes the unmodelled half reachable without new UI per key" | **True, and cheaper than the board guesses.** See §4: the gRPC client already has a settable field for every key. |
| Rough cost "1–2 weeks, mostly the key catalog" | Fair. Part A is mostly logic plus one new drawer section; Part B is mostly the catalog. |

The DT source checkout is from 2026-07-25 (`3dc01fe5`, 5 months old), so a newer DT may have
added keys. The client the app links (`DT-gRPC-Swift-Client` at `2e44f4f`, pinned in
`project.pbxproj:687`) has fields for all 83, so its schema is at least as new as this checkout.

---

## 2. Where the pieces go

The drawer keeps all twelve sections exactly where they are. One new section, **Recipe**,
goes between Assist and Model. Prompt stays on top, Assist and the composer stay beside it,
and Generate stays pinned at the bottom.

```
PROMPT              (unchanged)
ASSIST              (unchanged)
RECIPE  ·  vs Krea 2 Turbo q6p (recommended)      ← new, open by default
  [12 steps] [Euler A Trailing] [2 LoRAs] [seed 1934 locked] [hires fix on]
  + 9 at recommended
  + Parameter  [ shift, tiled, refiner, fps… ]    ← Part B
  SAVED RECIPES                    [Save current…]
    Krea quick       saved in Generate · 18 Dec   [Load]
    Harbor portrait  from harbor_03.png · 12 Dec  [Load]
    More ▾  (Your Draw Things configs · Draw Things presets)
MODEL … METADATA    (unchanged, in today's order)
[ Generate ]        (pinned, unchanged)
```

Every chip opens a small popover with the value, what it's recommended at, a quick editor
where the key is a plain number or switch, **Reset to recommended**, and
**Open ‹section›**. Open expands that section and scrolls to it. That's the "second way in":
the chips never replace a section, they jump to it.

---

## 3. Part A: the recipe ("what differs") and the load diff

### 3a. What it differs from

**Draw Things' own "recommended settings" for the model, the way DT's CLI works them out.**
DT already defines this: `RecommendedSettingsResolver`
(`Apps/DrawThingsCLI/DrawThingsCLI.swift:1025–1190`) starts from
`GenerationConfiguration.default` (`Libraries/DataModels/Sources/Defaults.swift`: 20 steps,
CFG 4.5, UniPC AYS, Scale Alike, CLIP skip 1, mask blur 1.5, refiner start 0.85…) and overlays
the best-matching community config. It matches on:

1. the exact model filename,
2. the same *prefix*, meaning the filename with trailing `_f16 _svd _q5p _q6p _q8p _i8x`
   tokens stripped, so `krea_2_turbo_i8x.ckpt` matches `krea_2_turbo_q6p.ckpt`,
3. a prefix that starts the model's prefix,
4. the same `ModelVersion`.

At each step it prefers a config whose LoRAs include the ones in use.

I'll port steps 1–3 as written. I'll **drop step 4**: the app doesn't keep model versions
(`DrawThingsModel` holds a name and a filename only), and guessing one from the name is how
wrong-model bugs start.

**Where the configs come from:**
- the 49 bundled DT presets, `Resources/community_models_configs.json` (37 models);
- the six `builtInConfigSpecs` (`StoryFlowStorage.swift:614`). These matter because the
  bundled snapshot has no Krea 2, and Krea 2 Turbo is what Ned renders most.

**What I ruled out:**
- *DT's model metadata from gRPC echo* carries architecture facts (version, default scale,
  hires-fix scale), not recommended steps or CFG, and the app throws it away today anyway.
- *Building our own catalog of per-model values* would be a second, drifting copy of DT's.
- *Fetching `models.drawthings.ai/configs.json` live*, as the CLI does, is a new network
  dependency; it's a follow-up.

When nothing matches, the header says **"vs Draw Things defaults (no preset for this model)"**.
The header always names what it compared against.

**Keys only count where they take effect.** Otherwise the recipe fills with phantom
differences:
- refiner start counts only with a refiner set;
- Hires Fix sizes and strength count only with Hires Fix on;
- tile sizes count only with that tiling on;
- SSS counts only with the TCD samplers (DT's own gating, as `ImageStorageManager` already
  follows it);
- Shift doesn't count while Resolution Dpt. Shift is on;
- SVD FPS counts only for SVD;
- the XL Magic sizes count only when non-zero.

CFG Zero\* and Resolution Dpt. Shift left on "auto" (`nil`) count as recommended, in Part A
and Part B alike: nobody chose "auto", so it can match whatever is recommended (Ned's call,
2026-12-20). That holds even where the model turns the setting on, e.g. CFG Zero\* on a Turbo
model. Their effective value (§4d) still decides what is sent and whether Shift counts, but
never makes the toggle itself a difference. The T5 text encoder extra follows the same rule.
Seed compares Randomize against a fixed seed: presets never fix one.

### 3b. The chips

One chip per key that differs, worded like the board ("12 steps", "CFG 3.5",
"seed 1934 locked", "2 LoRAs", "896×1152", "hires fix on"). Each chip's popover gives:

| Key kind | Quick edit in the popover | Open goes to |
|---|---|---|
| steps, CFG, shift, SSS, strength, refiner start, hires strength, mask blur | ±stepper with the section's own step, plus a value field | Parameters / Model / Hires Fix / img2img & Moodboard |
| toggles (CFG Zero\*, Res. Dpt. Shift, Hires Fix, tiling, preserve original) | switch | its section |
| model, sampler, seed mode, LoRAs, size, refiner model | none, the value is shown | Model / Parameters / LoRAs / Canvas Size |
| seed | Lock / Randomize | Parameters |

"+ N at recommended" lists the keys that match, as plain chips with the same popover.

### 3c. Saved recipes, reusing the stores that exist

| Store | What it is | Use |
|---|---|---|
| StoryFlow `#config` variables (`StoryFlowStorage`, one JSON file each in `Application Support/TanqueStudio/WorkflowVariables/`; `WorkflowVariable` has name, DT-shaped `configJSON` and notes) | Already Ned's saved configs (`ZIT1.0`, `cyberrealpony`…) plus the six built-ins. Already listed by "Use a saved config…" in the Render Queue, Story Studio and Cast & Staging. | **"Your recipes" lives here.** Save current… writes a `.config` variable. |
| Your `custom_configs.json` (bookmark, `DTConfigImporter.customRawFromBookmark`) | Draw Things' own file. | Listed read-only under More ▾. We never write DT's file. |
| Bundled DT presets (`DTConfigImporter.builtInRaw`) | 49 presets. | Listed under More ▾. |
| `GenerateConfigStore` (UserDefaults `tanqueStudio.generateConfig`) | Generate's current config. | Unchanged. |
| Story Studio base configs, Render Queue job snapshots, Style Browser sets | Per-project snapshots. | Not listed: they're configs *of* something, not recipes. |

**No new store and no new UserDefaults key.** Recipes saved from Generate also appear in the
Render Queue's and Story Studio's "Use a saved config…" menus straight away, which is the point
of reusing the store.

**Provenance** goes in the variable's existing `notes` as its first line, e.g.
`From harbor_03.png's metadata · 18 Dec 2026`, `From Draw Things preset "FLUX.2 [klein] 4B"`,
`From the Draw Things clipboard`, or `Saved in Generate`. The drawer tracks where the config
last came from for the loads it handles. If the config has changed since that load, it says
`Edited in Generate` rather than claim a source it no longer matches. A typed `provenance`
field on `WorkflowVariable` would be tidier, but it changes a model StoryFlow persists. Notes
needs no schema change.

**Delete** sits on a row's context menu, behind a confirmation dialog (the house pattern).
Built-ins can't be deleted. Rename and edit stay in StoryFlow's Variables panel.

### 3d. The load diff ("This replaces N settings")

**Rule:** the diff runs the load path's own projection on a copy, then diffs current against
proposed. What it shows is exactly what Replace will do, because it's the same function.

- **Saved recipes → Load** (new): `projecting(dtJSON:keepingCanvasFrom:)`, a new pure function
  in `DTConfigImporter.swift` built on `DTConfigExporter.mergeDTClipboard` onto a fresh config
  (refresh semantics, like `applyDTConfig`). A recipe that carries width and height applies
  them, and the diff shows that first.
- **Choose Config… → Apply** (`ConfigPickerSheet.swift:112`): `applyDTConfig`'s body moves into
  a pure `projecting(dtConfig:keepingCanvasFrom:)` in `DTConfigImporter.swift`.
  `GenerateViewModel.applyDTConfig` calls it, so behaviour is unchanged and a test pins that.
  The diff shows **inside** the picker sheet, replacing the list until Cancel or Replace, so no
  sheet stacks on a sheet.
- **Actions → Paste Config from DT** (`DashboardFocusPanels.swift:1723`):
  `mergeDTClipboard` on a copy.
- **Actions → Send Config / Send All** (`:1760`, `:1777`):
  `DrawThingsGenerationConfig.projecting(metadata:)`, which already exists. The footer adds
  "and sets the img2img source to the displayed image", since these buttons do that too.
- **Assist → Config / Both** (`AssistTabView.swift:405–422`): the same as Send Config. This one
  is optional; it's inside the drawer.

The sheet follows the board: "Load ‹name›", "This replaces N settings", rows of
*label · old (struck) · new*, then "Prompt and canvas stay as they are. Everything not listed
already matches." Buttons: Cancel, and **Replace N** as the default.

After Replace, a toast reads **"Replaced N settings · Undo"**, and Undo restores the previous
config. That makes a load reversible, which is why Replace can safely be the default button.
If nothing differs, there's no sheet, just "Already matches".

**Left as they are in this prototype:** the cross-screen Send to Generate buttons (Library,
Project Browser, Style Browser, Story Studio). You already chose to send when you pressed
them, and a modal on arrival in Generate would be a surprise. The follow-up is the same toast
after the fact ("Replaced 7 settings from Project Browser · Undo").

---

## 4. Part B: "+ Parameter" and the key catalog

### 4a. How an unmodelled key reaches Draw Things today

The chain, traced:

1. `DrawThingsGenerationConfig` (`DrawThingsProvider.swift:71`), 41 DT keys.
2. `DrawThingsGRPCClient.convertConfig` (`:838`) builds the client's `DrawThingsConfiguration`
   (`:907`), passing about 45 arguments.
3. `DrawThingsConfiguration` (`DT-gRPC-Swift-Client/Sources/DrawThingsClient/Configuration.swift`)
   has a **`public var` for every one of DT's 83 keys** (plus `name` and two helpers). The rest
   take its init defaults, which match DT's `GenerationConfiguration.default`.
4. `toFlatBufferData()` writes every field into `GenerationConfigurationT`. A field equal to the
   schema default is omitted, and DT reads the same default back. That one call feeds both the
   high-level path and the inpaint/audio path (`DrawThingsGRPCClient.swift:394` and `:480`).

**So no key needs its own plumbing.** The cost:

- **`extras: [String: DTConfigValue]`** on `DrawThingsGenerationConfig`, holding DT camelCase
  key → bool, int, double or string. It decodes tolerantly (`?? [:]`), so every saved config,
  StoryFlow project and Style Browser set still loads. It persists inside the existing
  `tanqueStudio.generateConfig` value, so no new key.
- **One applier**, `DTConfigExtras.apply(_:to:)`, called once at the end of `convertConfig`
  (one hunk). It's a switch with one line per key (~41 lines) setting the matching `var`.
  Three keys need translating, all confirmed in DT's source:
  - `causalInference` → `causalInferenceEnabled = value > 0` (`ScriptModels.swift:263`);
  - `compressionArtifacts` → `disabled/h264/h265/jpeg`;
  - `colorCalibration` → `none/lab`.
- **Import and export pass extras straight through.** DT's JSON keys are already the catalog's
  keys:
  - `mergeDTClipboard` and `DTConfigImporter.parse` file every unmodelled catalog key under
    extras;
  - `encodeDTClipboard` writes extras back, so Copy Config for DT and Copy CLI command (built
    on it) carry them;
  - PNGs get them in the existing `tanque` namespace as `tanque.extras` (DT ignores it), and
    `PNGMetadataParser` reads them back, also picking up unmodelled keys from a DT-made PNG's
    `v2` blob.
- **Modelled keys never go in extras.** "+ Parameter" on a modelled key opens its section
  instead, so there's always one source of truth per key.

**What I'd cut:** `controls` (ControlNet). It's an array of structs that needs hint images,
which makes it a feature of its own. That leaves **41 of 42** reachable.

**A behaviour change Ned should know about:** loading a DT preset today drops its unmodelled
keys. Anima's `clipSkip: 2` and FLUX's TeaCache settings never arrive. With Part B they're
loaded into extras and sent, so a preset renders the way it does in Draw Things. The load diff
shows those rows ("CLIP skip 1 → 2") before anything is replaced.

### 4b. The catalog

`DTConfigKeyCatalog`: one row per key, 83 rows. Part A ships the 41 modelled rows, since the
chips need their labels. Part B adds the 42. Each row has:

| Field | Source |
|---|---|
| `key` | DT's JSON name, as in `JSGenerationConfiguration` and `custom_configs.json` |
| `label` | DT's UI wording where the app already uses it (Text Guidance, Resolution Dpt. Shift, CFG Zero\*), DT's own name otherwise (CLIP Skip, Sharpness, Image Guidance, TeaCache…) |
| `kind`, `range`, `step` | the wire type from DT's schema. Ranges come from DT where it clamps (e.g. compression quality 0–100, `ScriptModels.swift:277`) and from the drawer's existing sliders. **Otherwise they're our bounds, marked as such in the file.** Every slider stays at 150 steps or fewer (the Intel hang rule). |
| `default` | `GenerationConfiguration.default`, then the schema default |
| `section` | the drawer section that edits it (modelled keys only) |
| `activeWhen` | the gating in §3a |
| `usedBy` | a one-line caption such as "SDXL refiner", "FLUX.1 guidance embedding", "SVD", "Stable Cascade stage 2" or "Kandinsky image prior". It informs and never blocks, in line with the app's "warn, never block" rule. |
| `aliases` | search words: "tile" → tiled decoding and diffusion, "fps" → SVD FPS, "cfg" → Text Guidance… |

The 42 unmodelled keys: aestheticScore, negativeAestheticScore, causalInference,
causalInferencePad, cfgZeroInitSteps, clipSkip, clipWeight, clipLText, openClipGText, t5Text,
colorCalibration, compressionArtifacts, compressionArtifactsQuality, controls (cut), cropLeft,
cropTop, expandPromptToJson, faceRestoration, guidanceEmbed, speedUpWithGuidanceEmbed,
guidingFrameNoise, imageGuidanceScale, imagePriorSteps, negativePromptForImagePrior,
motionScale, startFrameGuidance, separateClipL, separateOpenClipG, separateT5, sharpness,
stage2Steps, stage2Guidance, stage2Shift, t5TextEncoder, teaCache, teaCacheStart, teaCacheEnd,
teaCacheThreshold, teaCacheMaxSkipSteps, upscaler, upscalerScaleFactor, zeroNegativePrompt.

`upscaler` and `faceRestoration` get pickers from DT's own upscaler and face-restorer
filenames (from its zoo source), with free text as a fallback.

### 4c. The "+ Parameter" field

A search field under the chips:

- Typing filters the catalog by label, key and alias.
- **↑/↓/Return/Esc go through an `NSEvent` local monitor**, because the field editor eats them
  before `.onKeyPress` (the command-bar lesson).
- Rows show the label plus "in Parameters" (modelled: Return opens and scrolls to the section)
  or "new" (unmodelled: Return adds it at its recommended value and opens its chip popover).
- An added extra is a chip like any other, with a **Remove** button in its popover.

### 4d. Comparing what's actually sent

In Part B, unmodelled keys appear in the recipe when **what the app will send** differs from
the recommendation, extras or not. Pick Anima Preview 3 in the Model section without loading
its preset and the recipe shows "CLIP skip 1", because its preset says 2. Reset fixes it in
one click.

To compare honestly, the effective values of `t5TextEncoder`, Resolution Dpt. Shift and CFG
Zero\* (today decided by model-family guesses inside `convertConfig`) move into static helpers
on `DrawThingsGenerationConfig`. `convertConfig` calls the same helpers, so behaviour is
unchanged and a test pins it. The toggles themselves still read "auto" and count as recommended (§3a):
the helpers say what is sent, not whether the recipe lists it.

---

## 5. Files

**Part A**

| File | Change |
|---|---|
| `Dashboard/DashboardFocusPanels.swift` (mine) | Recipe section between Assist and Model; `ScrollViewReader` and section ids so chips can open and scroll to a section; Paste / Send Config / Send All go through the diff |
| `DTConfigImporter.swift` (mine) | `projecting(dtConfig:)`, `projecting(dtJSON:)` |
| `ConfigPickerSheet.swift` (unlisted) | Apply shows the diff in-sheet first; the button stays where it is |
| `AssistTabView.swift` (unlisted, optional) | Config / Both go through the diff |
| `GenerateViewModel.swift` (**shared**) | **One hunk:** `applyDTConfig`'s body calls the shared projection instead of doing the work itself. No new stored properties. |
| new `Recipe/RecipeCatalog.swift` | modelled-key rows: label, section, formatter, gating |
| new `Recipe/RecipeBaseline.swift` | the port of DT's resolver |
| new `Recipe/RecipeDiff.swift` | current vs baseline, current vs proposed |
| new `Recipe/RecipeLibrary.swift` | lists the four sources; builds and saves a `.config` variable |
| new `Dashboard/Recipe/RecipeSection.swift`, `LoadDiffSheet.swift`, `ChipFlowLayout.swift` | UI |
| `README.md` | one line under Upcoming |

**Part B**

| File | Change |
|---|---|
| `DrawThingsProvider.swift` (mine) | `extras` with tolerant decode; effective-value helpers |
| `DrawThingsGRPCClient.swift` (unlisted) | `convertConfig`: apply extras, use the helpers (1–2 hunks) |
| `DTConfigImporter.swift`, `DTConfigClipboard.swift`, `PNGMetadataParser.swift` (mine) | extras in and out |
| `ImageStorageManager.swift` (unlisted) | write `tanque.extras` (one hunk) |
| `Dashboard/DashboardFocusPanels.swift` | the "+ Parameter" field, extras chips |
| `Recipe/RecipeCatalog.swift` | the 42 rows |
| new `DTConfigExtras.swift` | `DTConfigValue` and the applier |
| new `Dashboard/Recipe/ParameterSearchField.swift` | the field with its key monitor |

**Not touched:**
- `DashboardRootView.swift`: the picker's diff lives inside its own sheet.
- The render ledger's files. `StoryFlowEngine` is only *called*, never edited.
- `@Model` types.
- `StoryFlowModels.swift`: provenance goes in notes.

**For the render-ledger session:** `DrawThingsGRPCClient.convertConfig` gains one hunk, and
`DrawThingsGenerationConfig` gains `extras` in Part B. If the ledger compares asked against
got, extras are part of "asked". I'm leaving a note in the shared folder.

---

## 6. Hard stops that need Ned's OK

1. **Reshaping the Generate drawer:** a new Recipe section between Assist and Model, open by
   default. Nothing existing moves.
2. **`DrawThingsGenerationConfig` gains `extras`** (Part B). It's not `@Model`, but every screen
   persists this struct. Tolerant decode means old data loads unchanged.
3. **PNG metadata gains `tanque.extras`** (Part B). It's in TS's own namespace, which DT ignores.
4. **Behaviour changes on existing buttons:**
   - Choose Config… Apply, Paste Config from DT and Send Config / Send All show the diff before
     replacing. The buttons themselves don't move.
   - In Part B, loaded presets keep their unmodelled keys.

**Not needed:**
- no `@Model` changes;
- no new UserDefaults keys;
- no new observable state on `GenerateViewModel`;
- no file deletes or renames;
- no merges.

The saved-recipe store is the existing StoryFlow one, so no new store.

---

## 7. Tests (`TanqueStudioTests`)

**Part A**
- `RecipeBaselineTests`:
  - the prefix rule cases from DT's code (`krea_2_turbo_i8x` → the Krea 2 Turbo q6p built-in,
    `qwen_image_edit_2511_q6p` exact, a prefix-of case);
  - exact beats prefix;
  - a LoRA-subset preference;
  - no match → DT defaults, equal to `Defaults.swift`.
- `RecipeDiffTests`:
  - same config → 0 rows; one change → 1 row with the right wording;
  - each gating rule;
  - LoRAs order-insensitive;
  - seed against Randomize.
- `RecipeLoadTests`:
  - `projecting(dtConfig:)` equals what `applyDTConfig` produced before the move (fixture);
  - applying a proposal then re-diffing gives 0 rows (the diff tells the truth);
  - Paste merges only present keys;
  - the provenance line;
  - the saved variable's JSON round-trips through `mergeDTClipboard`.
- Builders only: **no test writes the real `WorkflowVariables` folder or touches
  `AppSettings.shared`** (Randomize lives there).

**Part B**
- `DTConfigKeyCatalogTests`:
  - the catalog equals DT's 83 keys (the list pinned in the test with its source line);
  - no key both modelled and extra;
  - every slider at 150 steps or fewer.
- `DTConfigExtrasWireTests`: **checks the encoded bytes, not the parameters.** For each of the
  41 keys, set a non-default value, apply it, run `toFlatBufferData()`, decode
  `GenerationConfiguration` and assert the field. A control case with empty extras gives bytes
  identical to today's.
- `ExtrasRoundTripTests`:
  - clipboard export → import;
  - `GenerateConfigStore` on a throwaway suite;
  - PNG metadata write → parse;
  - old JSON without `extras` still decodes.
- `ParameterSearchTests`: "tile", "fps", "clip", "tea" rank as expected.
- The effective-value helpers equal the old `convertConfig` behaviour.

**The gate:** the full suite with `-parallel-testing-enabled NO`. Baseline 815 passed,
8 skipped, 0 failed. I'll report passed and skipped, and grep the new test names to confirm
they ran.

---

## 8. How Ned checks each part

Each check runs in the Debug build launched by path after `pgrep -lf "Tanque Studio"`. Ned's
Generate state is noted first and put back after.

**Part A**
1. Pick Krea 2 Turbo i8x. The header reads "vs Krea 2 Turbo q6p (recommended)".
2. Set Steps to 12. The chip "12 steps" appears.
3. Click it: the popover shows "recommended 8". Reset removes the chip. Open Parameters
   expands Parameters and scrolls to it.
4. Save current… as "Recipe test". It shows under Your recipes, and in the Render Queue's
   "Use a saved config…".
5. Load a Draw Things preset from More ▾. The diff lists N rows. Replace, then Undo restores.
6. Choose Config… → Apply, and Paste Config from DT: both show the diff first.
7. VoiceOver reads each chip as "Steps 12, recommended 8". With Reduce Motion on, Open jumps
   without animating.

**Part B**
1. Type "tea" in + Parameter, then ↓ and Return. A "TeaCache on" chip appears.
2. Render through the DT+ bridge. The request log shows `teaCache=true`.
3. A visible end-to-end proof: the same seed rendered at Sharpness 0 and Sharpness 6 differs.
   I'll A/B it with `dtcli` too.
4. Copy Config for DT contains `"teaCache":true`. Pasting it back round-trips.
5. Pick Anima Preview 3 without loading its preset. The recipe shows "CLIP skip 1"; Reset makes
   it 2.

---

## 9. What I'd skip

| Skipped | Why |
|---|---|
| `controls` / ControlNet | A feature of its own. |
| Thumbnails on saved recipes | The board's art is placeholder; it would need an image beside each variable. |
| Live `configs.json` fetch; matching by `ModelVersion` | A network dependency; no version data in the app. |
| StoryFlow, Render Queue and Story Studio honouring extras | Their config merge is `StoryFlowEngine`, the render ledger's file. A follow-up once both branches merge: until then a recipe with extras renders its modelled keys there, as today. |
| The diff on cross-screen Send to Generate | The after-the-fact "Replaced N · Undo" toast is the follow-up. |
| "Make this my baseline" per model | It would need a store. |
| Per-model ranges, longer help text | Not needed for the prototype. |

## 10. Open questions for Ned

1. **Baseline** = Draw Things' own recommended settings (the CLI's resolver). OK? The
   alternative is "what changed since the last loaded recipe".
2. **A recipe with a fixed seed while Randomize is on:** today `applyDTConfig` keeps Randomize
   on, so the seed is re-rolled at render. I'd have a fixed-seed load turn Randomize off,
   because that's what "seed 77812 locked" means, and show that in the diff.
3. **Recipes apply width and height** when they carry them (shown in the diff), while
   Choose Config… keeps today's "size stays" behaviour. OK, or make them match?
4. Skip the diff on cross-screen Send to Generate for now, as recommended?

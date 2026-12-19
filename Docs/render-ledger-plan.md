# Prototype 4: render ledger + activity strip, plan

Branch `feature/render-ledger`, from `main` at `6191a0c` (v0.9.64). Spec: the claude.ai Design canvas
"Tanque Studio: nine UX prototypes", board `P4-RenderLedger` (read only). Written 2026-12-18.

**In one paragraph.** Every Draw Things render in the app already goes through one function,
`DrawThingsGRPCClient.generateImage`, so the asked-vs-got check lives there, once, and no surface can
skip it. Each surface wraps its call in a small *ticket* ("Render Queue · 8 of 12, 4 more queued"), so
the check knows who asked. Each render leaves one row in an append-only JSONL file beside
`request_log.txt`, **not** in SwiftData. Part A records the rows and shows them in a new **Ledger** tab
in Labs. Part B adds the **activity strip** to the top bar, fed by the same recorder while a render runs.

---

## 1. The spec's claims, checked against the code

The board is a mockup with placeholder data. Each claim below was checked against the code.

| Spec says | What's true | Source |
|---|---|---|
| Short returns "happened on 771 of 798 logged video requests" | **Wrong, and already corrected.** 771/798 came from a parse that filtered on `numFrames > 1`, which matches every still whose config carries the field. Filtering on the *model* gave **47 video renders, 20 short, 27 full** (2026-09-09). The figure was not re-measured this session: the container's `request_log.txt` can't be read from an agent shell (checked: `Operation not permitted`). | Claude memory `short_returns_and_window_sizing.md`. Its one-line index entry still repeats 771/798; I'll fix that entry. |
| "A stage can sit 11 minutes and still finish" | True. `imageEncoding` sat unchanged for 11 min and the render finished at 19.3 min. | memory `static_stage_is_not_a_stall.md` |
| "Asked FLUX.2 klein … Draw Things rendered Krea 2 Turbo instead" | **Can't be known.** DT never says which model it used. The response's `tags` field only names the server that answered, and the client library returns bare images, so even that isn't surfaced. Wrong-model detection can only be **inferred** (§3). The ledger never names a "got" model. | `imageService.pb.swift` `ImageGenerationResponse` |
| "Rows go in SwiftData" | Possible, but not recommended (§6). A main-schema change made by a Debug build can make Ned's installed 0.9.64 fail to open the store, and on that failure `TanqueStudioApp` **wipes the store**. | `TanqueStudioApp.swift:139-147` |
| "A slim strip … replaces the busy dots" | Ned's rule is "don't move or remove existing UI", so the nav-button dots **stay**. The strip is a second way in. Removing the dots is Ned's call, later. | `DashboardTopBar.navButton` |
| "ETA from past renders of the same model and size" | Feasible once the ledger exists. Before the first render of a model and size there's no history, so the strip shows no ETA rather than a guess. | §4 |
| "Reuses RequestLogger, ModelAvailability, RenderQueueController, StoryFlowEngine" | Yes, plus `DrawThingsGRPCClient`, which is the real funnel. RequestLogger's stage trace and stall data come from that client's progress poller and `ProgressHeartbeat`; the recorder taps the same two places. | `DrawThingsGRPCClient.swift:421-445, 495-503` |
| "Re-run on Studio Mac, which has it" (fix buttons) | Skipped (§11). Each fix is a surface-specific re-run. **Send to Generate** covers retry for every row. | |

## 2. Every render surface, and the one funnel

Every caller of `generateImage` (grep for `.generateImage(`; `createDrawThingsClient()` returns only `DrawThingsGRPCClient`):

| Surface | Call site | Saves output to |
|---|---|---|
| Generate (txt2img, img2img, video) | `GenerateViewModel.generate(in:)` :483 | gallery `TSImage`: auto-save, a mid-navigation gallery save, or a video series |
| Generate inpaint | `GenerateViewModel` inpaint :920 | same |
| Render Queue | `RenderQueueController.run` :109 | `TSImage` poster (+ `.mp4` for clips) |
| StoryFlow | `StoryFlowEngine.executeGenerate` :1156 | StoryFlow output folder (`savedURL`) |
| Story Studio scenes | the **same** `StoryFlowEngine`, owned by `StoryStudioRenderController` | engine output folder, then a `TSImage` variant |
| Style Browser | `StyleBrowserController.startLoop` :340 (via the protocol's convenience overload) | the set folder inside the container |

No other path renders. The other `createDrawThingsClient()` callers (Settings, the asset manager,
`RenderQueueView`, Generate's connection probe) only echo or fetch models.

**Design: record at the funnel, tag at the call site.**

- `RenderLedger.Ticket`: surface (`.generate`, `.inpaint`, `.renderQueue`, `.storyFlow`, `.storyStudio`,
  `.styleBrowser`), a label ("Render Queue · 8 of 12"), `remaining` (renders this surface will start after
  this one; it feeds the strip's "queued" count), and an id.
- Bound with a `@TaskLocal` (`RenderLedger.$ticket.withValue(ticket) { try await client.generateImage(…) }`).
  No protocol or signature changes, and fake clients in tests just ignore it. A render with no ticket
  still records, as "Other".
- Inside `generateImage`, after the existing `logGRPCDeadline`, I add
  `let rec = RenderLedger.shared.begin(config:prompt:host:port:hasSource:hasMask:timeout:)`. It also
  calls `rec.observe(description)` beside each `heartbeat.observe(description)` (both paths), and
  `rec.finish(…)` on success, empty result, timeout, cancel or error. A `finishIfOpen()` in the existing
  `defer` is the safety net.
- After saving, a surface calls `RenderLedger.shared.attachOutput(ticket.id, path:)`, which links the
  row to its output. This is optional: Generate with auto-save off saves nothing, and the row's own
  thumbnail is then the only copy.
- `DrawThingsGRPCClient.fetchModels()` hands each fetched list to `RenderLedger.shared.noteModelList(_:host:port:)`
  (one line). The funnel can then check availability per server with no extra RPC. Every surface
  already fetches the list, so it's warm by the first render.

## 3. Asked vs got: what can be measured

**Asked** comes from the config actually sent (after seed roll, 64-snap and RDS shift): model, w×h, steps,
`numFrames`, batch size and count, hires fix, source and mask present, seed, LoRA count, server
`host:port` and the preset whose address matches.

| Check | Measurable? | How | Flag |
|---|---|---|---|
| **Image count** | Yes | Stills: expected = batchSize × batchCount. Generate and StoryFlow already send `batchCount = 1` per call. | **More than expected** (amber): it's the substitution signature already on record, where DT answered 1 asked with 9 (`dt_substitutes_unknown_models`). Fewer than expected (amber). |
| **Frames vs `numFrames`** | Yes, video models only | "Is video" is `config.isVideoModel`, never `numFrames > 1`. That exact mistake produced the junk 771/798. DT floors frames to its latent grid: `latent = (n−1)/8 + 1` (LTX) or `(n−1)/4 + 1` (Wan and others) (`LocalImageGenerator.swift:3774, 4138`; DT checkout dated 2026-07-25), so 120 asked legitimately returns 113 on LTX. The check uses the most lenient grid: expected ≥ `((n−1)/8)·8 + 1`. Common counts (25, 81, 97, 121) sit on both grids. | **Short clip** (amber) when got < that floor. If the ask was off-grid, an info note says "DT rounds 120 → 113". |
| **Image size** | Yes | Pixel size of the first returned image vs the w×h sent. The app sends no upscaler field, so no scale factor applies. | **Size differs** (amber) |
| **Model listed** | Partly | `ModelAvailability.isAvailable` against the server's last fetched list. An empty list means "couldn't check" and never warns, the rule already in that file. | **Model not listed** (amber, worded as a *maybe*: Bridge Mode often serves unlisted models). |
| **Empty result** | Yes | Zero images returned without an error. | **Nothing returned** (red-amber), with `DrawThingsDiagnostics.noImageReturned` as the explanation. |
| **Timeout / stall** | Yes | `DrawThingsError.generationTimedOut`, plus the recorder's last stage and idle time (the same signal the stall log line uses). | **Timed out**: "no progress for 5m in text encoding". |
| **Error / cancel** | Yes | Catch arms in `generateImage`. | **Failed** (message) / **Cancelled** (grey, not a flag) |
| **Which model DT used** | **No** | Not in the response; the client returns bare images. | Inferred only: *likely substituted* when **not listed + extra images**, *possibly* when only one of those holds. The definitive check is the substitution render test (same prompt and seed with a nonsense filename, then diff); that's a follow-up, not v1. |
| Audio present | Not checked in v1 | | |
| Stage timing | Yes | The recorder timestamps each change of stage name. Per-stage durations go in the row (the mock's stage bar). | |

The verdict logic is one pure function, `RenderVerdict.evaluate(asked:outcome:modelListed:)`, unit-tested
case by case.

## 4. The activity strip (Part B)

**Where:** `DashboardTopBar`, between the `Spacer()` and the ⌘K pill. The top bar is on every screen.

**When it shows:** only while a render is live, or while flagged rows exist that arrived since the
Ledger was last opened in this session. Idle, the top bar looks exactly as it does today. "Seen" is kept
in memory only, so it needs no new UserDefaults key.

**Collapsed:** `1 running · 4 queued ▕▇▇▇░░▏ 40s` and, if any, `· 2 flagged` in amber. It's a styled
Button that opens a `.popover` (a `Menu` only takes clicks on its title; see the context notes).

**Popover:** one card per live render, from every section:
- the ticket label and model · size
- a progress bar (sampling step s of S, otherwise it holds)
- the stage in plain words ("encoding text", "sampling, step 12 of 30", "decoding")
- elapsed time and ETA
- the health line

Then "Render Queue: 4 more queued", the last few flags from this session, and **Open Ledger**.

**Running and queued:** live renders come straight from the recorder (`RenderLedger.live`, `@Observable`).
Queued is the sum of `ticket.remaining`. Each surface already knows its own number: Render Queue pending
jobs after this one, Generate batch iterations left, Style Browser `queue.count`, Story Studio chapter
scenes left. StoryFlow can't know it ahead of time (loops, wildcards), so it reports none. **No surface's
view model gains a published property for this.**

**ETA:** from the ledger's own history, so it only exists after the first render of a model and size.
- **History key:** model + w×h + steps + frames + hires fix + server. Takes the median and the p25 to p75
  of up to the last 10 OK rows ("usually 9 to 12m here").
- **Before sampling:** ETA = history median − elapsed. Past the median it reads "longer than usual
  (usually 9m)".
- **During sampling:** the step rate so far × the steps left, plus the history's median for the stages
  after sampling.
- **No history:** no ETA, only elapsed time.

**"Still moving" vs "no progress":** this follows the evidence rule *"to tell stalled from slow, find a
signal whose size differs between the two; if none, say 'can't tell yet' and let the timeout decide"*.
- **Still moving · last update 3s ago:** progress (a new step or a new stage) arrived within
  `max(20s, 3 × the median step interval so far)`.
- **Within what this stage has taken before (up to 6m):** no progress lately, but the idle time is still
  under the longest this stage took in matching history rows.
- **No new progress for 4m in text encoding · gives up at 5m:** past both. The watchdog allowance is the
  same derived budget `ProgressHeartbeat` already measures against. The strip never says "stuck".

## 5. The Ledger tab (Part A)

`LabsTab.ledger`, the last tab after Writing Desk. Because the ⌘K command list iterates
`LabsTab.available`, ⌘K gains "Ledger" automatically.

- **Header:** "Render ledger". Chips: All · Flagged · Running. Rows are newest first with day headers.
- **Rows:** When · From · Asked · Got · Stages (a three-segment bar plus total time) · Status. Flagged rows
  get an amber tint and running rows update live. Rows are a `LazyVStack` in the paper theme, not a system
  `Table`, which can't take the tints.
- **Detail panel (right, about 290 pt):**
  - thumbnail
  - Asked / Got / Server (preset) / Took
  - stage breakdown with durations
  - the flag text in plain words, in an amber box
  - buttons:
    - **Reveal Output in Finder**: under the right security scope (the Generate folder bookmark, the
      StoryFlow base, or none inside the container). Disabled when nothing was saved.
    - **Send to Generate**: prompt, negative and config, randomize seed off, the same as the Style
      Browser's send. It replaces the current Generate settings, as every other "Send to Generate" does.
    - **Copy Config for Draw Things**: calls the existing `DTConfigClipboard.copyPanelConfig`.
    - **Go to *Render Queue***: whichever surface made the row.
    - **Open Request Log**: the existing `RequestLogger.openLog()`.

## 6. Where the rows live: options, and my recommendation

| | Main SwiftData store | Separate SwiftData store (`ledger.store`) | **Append-only JSONL** (recommended) |
|---|---|---|---|
| Hard stop | `@Model` change to the shared schema | New `@Model` class (own container) | **None** |
| Risk to Ned's data | **High.** The installed 0.9.64 opens a store migrated by the Debug build. If that fails, `TanqueStudioApp` wipes the store, and with `schemaVersion` already bumped the backup-before-migration branch doesn't run. | Low: 0.9.64 never opens it. It must not be named `default.store`, which the wipe also deletes. | **None.** 0.9.64 never reads it. |
| Queries | Free | Free | Filtered in memory. 1,000 rows load in milliseconds. |
| Edits after the fact | Free | Free | Appended as patch lines (`{"op":"output",…}`) and folded on load |
| Readability | Opaque | Opaque | Plain text beside `request_log.txt`, and greppable when exported |
| Code | Container plumbing in the app entry point (core) | A second container and its context | A small serial-queue writer, like `RequestLogger` |

**Recommendation: JSONL.** Files: `Application Support/TanqueStudio/RenderLedger/ledger.jsonl`, plus
`thumbs/<id>.jpg` (about 200 px, from `ImageStorageManager.makeThumbnailData`). Both live inside the
container, so they're always readable, and a thumbnail never touches the user's folders.
- **Format:** one JSON line per finished render, written at finish, then patch lines for outputs.
- **Config:** stored as its JSON string. When it's read back it goes through the same tolerant
  `StoryFlowEngine.mergeDict` path the Render Queue uses, so if the recipe-drawer session adds config
  fields, old rows still load.
- **Cap:** the newest **1,000** renders. On launch, if the file holds more, it's rewritten atomically
  and orphaned thumbnails go (all inside our own folder). That's roughly 3 to 4 MB of JSONL plus about
  15 MB of thumbnails.
- **Concurrency:** one serial write queue, and only one app copy runs at a time (session rule).
- **Debug and installed builds share the container.** Rows written by test renders will still be there
  when Ned installs 0.9.65. They're real renders, so I'd leave them. A Clear button is skipped (§11).

**Ned decides.** If you prefer a separate SwiftData store, Part A grows by about a day and needs the
`@Model` OK. I wouldn't use the main store.

## 7. Parts

**Part A: recording + Ledger tab.**
- `RenderLedger` core: types, verdict, JSONL store, ticket, recorder, thumbnails
- the funnel hooks and `noteModelList`
- tickets and `attachOutput` at all six surfaces, including `remaining`, so Part B touches no call site
- `LabsTab.ledger` and `RenderLedgerView` with its detail panel and actions
- tests

The recorder already keeps `live` entries in A, and the tab shows running rows.

**Part B: activity strip.**
- the ETA estimator and health classifier (pure, tested)
- `ActivityStripView` and its popover in `DashboardTopBar`
- root-view wiring for **Open Ledger** (switch to the Ledger tab)

Each part builds, runs and is checked by Ned on its own, then gets its own commit.

## 8. Files

**New (no pbxproj edits: synchronized folders):**
- `DrawThingsStudio/RenderLedger/RenderLedger.swift`: the `@MainActor @Observable` singleton (`rows`,
  `live`), `begin`, `attachOutput`, `noteModelList`, the `@TaskLocal` ticket
- `DrawThingsStudio/RenderLedger/RenderLedgerModels.swift`: `LedgerRow`, `Asked`, `Outcome`, `StageSpan`,
  `Flag`, `RenderVerdict.evaluate`, the frame-grid math
- `DrawThingsStudio/RenderLedger/RenderLedgerStore.swift`: JSONL append, patch fold, compaction, thumbnails
- `DrawThingsStudio/RenderLedger/RenderLedgerView.swift`: the Ledger tab and detail panel
- `DrawThingsStudio/RenderLedger/RenderETA.swift` (Part B): the ETA and health classifier
- `DrawThingsStudio/Dashboard/ActivityStripView.swift` (Part B): the strip and popover
- `TanqueStudioTests/RenderLedgerVerdictTests.swift`, `RenderLedgerStoreTests.swift`,
  `RenderLedgerRecorderTests.swift`, `RenderETATests.swift` (Part B)

**Edited, owned by this session:**
- `DashboardLabsPage.swift`: the `.ledger` case and its view, plus an `onNavigate` closure for "Go to …"
- `DashboardTopBar.swift` (Part B): the strip between the Spacer and the ⌘K pill, plus an `onOpenLedger`
  closure
- `RenderQueueController.swift`: the ticket ("Render Queue · i of n", remaining = pending after this) and
  `attachOutput(poster.filePath)`
- `StoryFlowEngine.swift`: the ticket (`ledgerSurface`, default `.storyFlow`), label "StoryFlow ·
  <step label>", and `attachOutput(savedURL)`
- `StyleBrowserController.swift`: the ticket ("Style Browser · <style>", remaining = `queue.count`) and
  `attachOutput`
- `RequestLogger.swift`, `ModelAvailability.swift`: **no change expected.** The recorder reuses
  `ModelAvailability.isAvailable` as it is.

**Edited, shared (small, additive, separate hunks):**
- `GenerateViewModel.swift`:
  - wrap the two `generateImage` calls in a ticket ("Generate", "Generate · 2 of 4" for batches,
    "Generate · inpaint")
  - one `attachOutput` line in each of the three branches that save a `TSImage`

  About 12 lines in all, with no new properties.
- `DashboardRootView.swift`: pass `onNavigate` to `DashboardLabsPage` (A) and `onOpenLedger` to
  `DashboardTopBar` (B). About 6 lines.

**Edited, on neither ownership list (please confirm):**
- `DrawThingsGRPCClient.swift`: about 12 lines inside `generateImage` (begin, observe ×2, finish arms,
  `finishIfOpen` in the existing defer) and 1 line in `fetchModels`. **`convertConfig` is not touched.**
  If the recipe drawer edits `convertConfig` there, our hunks are far apart. I'll leave a note in the
  shared notes folder.
- `StoryStudioRenderController.swift`: 1 line, `engine.ledgerSurface = .storyStudio`.

**Used, not edited (owned by the recipe drawer):** `DTConfigClipboard.copyPanelConfig`, and
`DrawThingsGenerationConfig` fields and `isVideoModel` in `DrawThingsProvider.swift`.

**Not touched:** `TanqueStudioApp.swift` (no container change), `DataModels.swift` / any `@Model`,
`DashboardDS.swift` / `TanqueDS.swift` (existing tokens only: `orange` for amber, `green`, `brass`),
`DashboardFocusPanels.swift`, `AppSettings.swift`, the `CommandBar/` folder.

## 9. Hard stops this plan needs your OK for

1. **Top-bar strip** (Part B): a core navigation and design-system surface. It's additive, nothing
   moves, and the nav dots stay.
2. **New Labs tab "Ledger"** (Part A): a navigation change that also appears in ⌘K.
3. **Storage choice.** JSONL needs no hard stop. A separate SwiftData store needs the `@Model` OK. I
   advise against the main store.

Not needed: no `@Model` change (with JSONL), no `@Published` on a shared view model (the new
`RenderLedger` singleton is `@Observable` and new), no new UserDefaults key, and no file deleted or
renamed. Merging waits for you.

## 10. Tests (`TanqueStudioTests`), and how Ned checks each part

**Unit tests:**
- **Verdict:** each row of §3's table, including:
  - still, 1 of 1 → ok; 9 for 1 asked → extra images
  - video 97 of 121 → short; LTX 113 for 120 asked → ok, with the grid note
  - `numFrames = 14` on a *still* model → no frame check (the 771/798 trap)
  - size mismatch; empty; timeout carrying its stage; cancel = not flagged
  - empty model list → never "not listed"; unlisted + extra images → "likely substituted"
- **Store:** append then reload round-trips; a patch line folds onto its row; a corrupt or partial last
  line is skipped, not fatal; compaction keeps the newest N and removes orphaned thumbnails; a config JSON
  with unknown keys still decodes through `mergeDict`. All in a temp folder, never the real container,
  and never `AppSettings.shared`.
- **Recorder:** begin, observe a stage sequence, finish gives the right stage spans and durations
  (injected clock); a ticket bound with `withValue` reaches the recorder; no ticket gives "Other";
  `remaining` sums into the queued count.
- **ETA / health (B):** no history → no ETA; median and p25 to p75 from history; a sampling step rate
  extrapolates; "still moving" vs "within past range" vs "no new progress"; the watchdog figure.
- **Gate:** the full suite as the brief says. The baseline is 815 passed / 8 skipped / 0 failed; I'll
  report the new counts by unique test name.

**How Ned checks Part A** (Debug build; I launch it by path after `pgrep`):
1. Render one still from the **Render Queue** (one small job) and one **Style Browser** card. Labs →
   Ledger shows two rows, From / Asked / Got / Stages / Status = ok. Click one: the thumbnail, server and
   preset, per-stage times, Reveal Output, Copy Config, Go to Render Queue.
2. **The flag case:** one Render Queue job with a deliberately unlisted model filename, small canvas.
   On record, DT substitutes rather than fails. The row goes amber: "not listed", plus "N images for 1
   asked → likely substituted" if DT does what it did on 2026-09-07.
3. **Generate:** Ned renders one himself, because a Generate run in the Debug build writes back the seed
   into his saved Generate config. The row appears as "Generate".
4. Quit and relaunch: the rows are still there.

**How Ned checks Part B:**
1. Queue 3 jobs of the same model and size. The strip appears top right on every screen ("1 running ·
   2 queued"). The popover shows a card with the stage in words, step progress, "still moving · last
   update Ns ago", and from the 2nd job an ETA from the 1st. **Open Ledger** jumps to the tab.
2. When the queue finishes the strip disappears, or shows "1 flagged" if one was.
3. VoiceOver reads the strip ("1 render running, 2 queued, opens activity") and each ledger row as one
   sentence. Under Reduce Motion nothing animates: the bars are drawn without animation anyway.

Before handing each part over, I'll run these same steps in the running build myself and look. Test
renders go through the Render Queue and Style Browser (rows in your store and container), with jobs
removed afterwards only on your say-so.

## 11. Skipped in v1, on purpose

- **Per-row fix buttons** ("Re-run on Studio Mac", "Re-run clip 2 with 121 frames", "Retry this card"):
  surface-specific re-runs. Send to Generate is the generic retry.
- **Naming the substitute model, or proving substitution:** needs the substitution render test, a
  doubled render. A later "Verify model" button could do it.
- **The response `tags`** (which server answered): needs a DT-gRPC-Swift-Client change.
- **Clear Ledger:** a destructive action would need the confirmation-dialog pattern. The 1,000-row cap
  keeps the file bounded.
- **Opening an output inside the app** (selecting it in the Focus Room gallery): needs gallery-selection
  plumbing in `GenerateViewModel`. Reveal in Finder for v1.
- **Recording requests that never got sent** (server offline before connect): they fail before the
  funnel's begin point. The surface's own error still shows.
- **Removing the nav-button busy dots**, the strip's dock-badge twin, and keyboard navigation in the
  ledger list.

## 12. Rollback

Each part is one commit on `feature/render-ledger`. `git revert` removes it whole. Deleting the
`RenderLedger/` folder in the container removes every trace of the data. Nothing touches the SwiftData
schema or UserDefaults.

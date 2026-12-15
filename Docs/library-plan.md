# Labs → Library — plan

An image library inside Tanque Studio: index folders of images (Draw Things output first, any
images after), organise them into projects, search their generation settings and metadata, and
tag them with a local vision model against a lexicon you edit.

Status: **plan agreed 2026-12-10** (Labs tab + Swift package). Nothing built yet. Phase 0 is next.

This is the first piece of a wider direction: Tanque Studio keeps working with Draw Things, but
grows into a studio for creative projects whether or not they started in Draw Things.

---

## The library it has to handle

Counted 2026-12-10 on `/Volumes/T9/Draw Things` (3.2 TB, exFAT, drive 98% full):

| Folder | Images | Videos | DT project DBs |
|---|---:|---:|---:|
| DT Archive | 56,652 | 2,924 | 11 |
| DrawThingsImages (monthly folders) | 48,479 | 5,197 | 8 |
| DrawThingsMISC | 15,119 | 8 | – |
| DT discord | 4,491 | 57 | – |
| DrawThingsVideo | 4,106 | 292 | – |
| Everything else in the folder | ~7,450 | ~110 | ~430 (old projects, zSQL archives) |
| **Draw Things output, total** | **~136,000** | **~8,600** | **~450** |
| GoogleTakeoutKS (re-uploaded DT output; 11 extracted folders + 17 zips) | 126,000 extracted | 288 | – |

- By type: 307k PNG, 4.2k WebP, 1.2k JPEG across the whole folder.
- The ~450 project databases hold many more generations as thumbnails (~590 GB of DBs).
  The DT Project Browser already reads them.
- Not counted: images elsewhere on the T9 (Photos, Photomator, ComfyUI, Invoke, DiffusionBee…).
- The 2026-11 DT Archive survey found **98.9% of images carry DT metadata**, there is no
  generation timestamp in it (file dates are the only date), and many PNGs are video frames.
  Its scan scripts (`DT Archive/_survey/scripts/`) ran at ~90 images/s with 4 workers.

**Design target: 150,000 images in one library**, with a path to 500,000.

## Principles

1. **Index, don't own.** Files stay where they are. The library is an index next to them,
   never a managed copy.
2. **Never write to the originals.** No tags, renames or metadata rewrites in image files.
   Removing files is a separate, deliberate step (see *Culling*): the app moves them aside,
   you delete them yourself.
3. **Tags live in the library's own database**, with provenance: *you*, *AI* (model + lexicon
   version + confidence), or *metadata*. Your tags always beat AI tags.
4. **Metadata tags are free.** Model, LoRAs, sampler, size, steps, seed, prompt words come from
   the PNG metadata with no AI at all.
5. **Closed vocabulary.** The AI picks from your lexicon's terms; it never invents tags.
   New terms arrive as suggestions you accept, rename, merge or reject.
6. **Everything long-running is resumable, cancellable, and in the background.**
7. **Works without AI.** Phases 1–3 stand on their own.

## Projects and characters are things, not tags

A **project** is yours and overarching, e.g. *Tanque Manor*: not a Draw Things project file.
A **character** has a name, aliases, reference images, an optional LoRA and prompt fragment, and
belongs to one or more projects. Both are first-class objects in the library, not lexicon terms.

- An image can belong to many projects and show many characters.
- A project can pull images in by hand, by folder, by rule ("LoRA = manor_v3", "prompt contains
  Ezra") and by linking Draw Things project databases.
- **Story Studio's characters** (name, prompt fragment, LoRA, reference image) can be imported
  as library characters, so a Story Studio project and its library project share a cast.
- Google Photos albums in the Takeout (204 of them) can be imported as projects in one step.

## The lexicon for phase 0

Three categories: **Subject**, **Style**, **Character**. Subject and Style are ordinary closed
lists, judged by the vision model alone. **Character is different**: a generic vision model can
say "an old man with a beard" but has never met *your* characters. So Character is decided by
three signals, strongest first:

1. **Metadata:** the character's LoRA was used, or its name/prompt fragment is in the prompt.
   Free and near-certain, and probably covers most DT images.
2. **Reference images:** the model is shown the character's 1–3 reference images next to the
   candidate and asked "same character?". Slower; the spike measures whether it's reliable.
3. **You:** anything below the confidence bar goes to the review queue.

Phase 0 measures 1 and 2 separately so we know which carries the weight.

## Culling (moving files out)

Culling is two steps, so nothing disappears by accident:

1. **Pick / reject while reviewing.** Keyboard flags (P / X / U, Lightroom-style) in the grid.
   Rejecting only marks the image in the index; nothing on disk changes, undo is instant.
   Filters like "rejected", "unflagged" and "**has a copy elsewhere**" (same prompt + seed + model in
   another root: the Takeout case) do the heavy lifting.
2. **Move rejected to the Cull folder.** A deliberate batch with a summary ("2,314 files,
   18.2 GB, from 41 folders"). Files are **moved on the same drive** into
   `<Library folder>/Tanque Cull/<date>/`, keeping their original folder structure, with a
   manifest of where each came from. A move on the same drive is instant and needs no extra space.
   *(Built 2026-12-12. First planned at the drive's root, but the sandbox only grants the folder
   you added, so it sits inside each Library folder; scans skip it. Takeout `.json` sidecars stay
   where they are, so deleting a Cull folder leaves those behind.)*
   - **Restore** in the app puts files back from the manifest.
   - **You delete the Cull folder yourself** in Finder when you're sure. The app never
     deletes.
   - Space is **not freed until you do**, which matters on a 98%-full T9; the summary says so.

Why not the macOS Trash: emptying it also empties everything else in it, Finder's *Put Back*
doesn't reliably work for files trashed by another app, and on the T9 it's a hidden
`.Trashes` folder. A visible Cull folder with a manifest is easier to check before deleting.
Moving needs **read-write** access to the root folder. As built, folders are added read-write
(the app's existing file entitlement), so there is no separate prompt.

### The Google Takeout case

**The image files lost their metadata, but the JSON sidecars kept it** (checked 2026-12-10):

- 245 of 251 sampled Takeout ".png" files are really JPEGs that Google re-encoded, with no
  Draw Things metadata left. So **content hashes can't match them** to the DT originals.
- But every image has a Google `.json` sidecar next to it (Ned's tip). Across all 126,000 extracted
  images, **98% of the sidecars hold the full DT parameter string** in `description`: prompt,
  steps, sampler, guidance, **seed**, size, **model**, strength (and LoRAs in about half). `title`
  is the original DT filename, which also ends in the seed. `photoTakenTime` is the original
  file date, a better date than anything the T9 copy has.
- **Pair sidecar to image by `title`, not by filename**: Google truncates the two differently
  (`…_shimmerin(1).json` belongs to `…_shimmering(1).png`; the `(1)` moves).
- So **"has a copy elsewhere" = same prompt + seed + model (+ size)** in the DT folders, an exact
  match, with perceptual similarity only as the fallback for the ~2% without a sidecar.
- `url` points at the Google Photos item; worth keeping in the index, never fetched.

Counts: 126,000 images in the 11 extracted `Takeout*` folders, plus the 17 original zips
(which may hold more that was never extracted). Suggested order:

1. Index the extracted `Takeout*` folders as their own root, reading sidecars as metadata;
   import albums as projects.
2. Filter "has a copy elsewhere" → those are already safe in the DT folders → reject in bulk.
3. Review what's left album by album; pick the keepers.
4. Move rejects to the Cull folder; delete the zips yourself once the keepers are safe.

## Where tags live (decision: in-app)

| Option | Verdict |
|---|---|
| **Library database (chosen)** | Fast, holds provenance/confidence/lexicon version, works on any disk, touches no files. Downside: tags exist only inside Tanque Studio, so the DB needs a backup/export. |
| Finder tags | Visible in Finder and Spotlight, but they're extended attributes: on the **exFAT** T9 each tagged image grows a `._` sidecar file (you purged ~20,000 of those in July), Spotlight doesn't index external exFAT anyway, and they can't carry confidence or source. |
| Writing into the image (XMP/PNG) | Portable, but rewrites 136k originals on a nearly-full drive, risks the DT metadata (Draw Things reads that block back), changes file dates (the only date these images have), and breaks the duplicate hashes from the archive survey. |

Later, optional: **export** tags as XMP sidecars or a CSV for other tools, on demand, to a folder
you choose. Never automatic.

## Architecture

- **`TanqueLibraryKit`**: a Swift package (like TanqueLoopsCore), no UI. Index, scanner,
  metadata extraction, lexicon, tagger, search. Unit-tested on its own.
- **Index store: SQLite (GRDB or plain SQLite with FTS5)**, not SwiftData. 150k rows plus
  full-text prompt search and faceted filters need real indexes and FTS; SwiftData would also
  tangle with the existing `TSImage` store. One DB per library in Application Support.
- **Thumbnails as files** in a cache folder, keyed by content hash. Never as DB blobs.
- **File identity**: exFAT has no stable file IDs, so a file is keyed by path + size + mtime,
  with a content hash (computed lazily) to recognise moves and duplicates.
- **Folder access**: one security-scoped bookmark per root folder, checked at launch, with a clear
  "reconnect this drive" state when the T9 isn't mounted. An unmounted drive must never look like
  deleted images.
- **Tagger**: talks to a vision model through the existing LLM presets (Ollama / Msty Nexus /
  OpenAI-compatible), with structured output: one JSON field per category, restricted to that
  category's terms, plus a confidence.
- **UI**: Labs → Library tab: a sidebar of roots/projects/saved searches, a grid, a detail pane
  with metadata and tags, and a review queue for AI tags. Actions reuse what exists: load
  settings into Generate, use as source, send to Render Queue, reveal in Finder.

## Phases

| # | Phase | Done when |
|---|---|---|
| **0** | **Spike: is AI tagging good enough?** | A throwaway script (outside the app) tags 200 hand-picked T9 images with 2–3 local vision models against the Subject / Style / Character lexicon, with Character tested by metadata and by reference images separately. Ned marks the right answers; we measure accuracy per category, seconds per image, and memory next to a Draw Things render. Output: model choice, or a decision to stop at phase 3. |
| 1 | Index + metadata search | Add a root folder; background scan with progress and resume; thumbnails; filter by model, LoRA, prompt text, size, date; one-click "load into Generate". Handles the T9 being unplugged. |
| **2a** | **Projects you can use** *(started 2026-12-15)* | See *Phase 2a* below. |
| 2 | Projects, characters, culling | Your own overarching projects (manual, folder, rule and DT-database membership); characters with reference images, linked to projects, importable from Story Studio; Takeout albums importable as projects; pick/reject flags, "has a copy elsewhere", Cull folder with restore. |
| 3 | Lexicon + manual tags | Lexicon editor (categories, terms, descriptions, synonyms); keyboard tagging, bulk tagging; tags as filters; lexicon versioned and exportable. |
| 4 | AI auto-tagging *(on hold, Ned 2026-12-10: prototype first)* | Background job per project/folder, pause/resume; review queue sorted by lowest confidence; bulk accept/correct; your corrections are kept and never overwritten. |
| 5 | Adaptive lexicon | Suggested-terms tray with counts; merge/rename/split terms; re-tag only what a lexicon change affects. |
| 6 | Visual search *(optional)* | "More like this" and text-to-image search via embeddings, only if Find Images.app doesn't already cover it well enough. |

## Things to avoid

- Moving, renaming or rewriting originals; deleting anything on the T9 (a library delete
  removes it from the index only).
- Free-form AI tags; silent lexicon growth.
- Trusting a vision model untested (llava takes one image, `gemma4:12b-mlx` rejected images,
  `muse-glimmer` is text-only, and the LLM server's address moves). Phase 0 exists for this.
- Tagging the whole library in one go; any scan or tag pass that blocks the UI.
- Thumbnails or full images in the database; re-parsing metadata on every launch.
- Treating an unmounted drive as missing files.
- A big vision model next to Draw Things on the 16 GB laptop: default the tagger to the M4.
- Seeding a starter lexicon only into an empty library (Assist's "new built-ins never reached
  existing users" bug); version it so updates merge.
- Counting video frames as separate images by default: group frame sequences the way the
  DT Project Browser groups series.
- Indexing the Google Takeout folder by accident: the first root added should be one Ned picks,
  not "all of T9".

## Prior art to check before building

- **Find Images.app** (ceveyne): local multimodal search over DT projects and PNG metadata,
  using Qwen3-VL embeddings. Covers much of phase 6; try it on the T9 before building search.
- **dtm** (KC Jerrell): viewer over the same DT databases.
- **DT Archive survey scripts** on the T9: scanning, metadata extraction and dHash duplicate
  detection already proven on 45k images.

## Open questions

- Vision models on the M4 (Ollama at `http://neds-macbook-pro:11434` over Tailscale; the
  LAN address moves): `qwen3-vl:latest` (6.2 GB) **works**: a JSON-schema classification of
  one image took 18 s cold (4 s load, 5 s generation). `gemma4:26b` (18.7 GB) is the
  second candidate; image support unverified. Send `"think": false`.
- Phase 0 used four recurring characters from the archive, chosen for contrast: one with a
  character LoRA and training images, one with neither, and two whose names double as
  style-trigger words in prompts (so matching the word alone gives false positives).
  Per-character notes are kept privately, outside the repo.
- **Keep tagging local.** The archive is private: it never goes to a cloud model. Some local
  vision models refuse or describe some images badly, which the spike has to measure, not
  assume away.
- Whether DT project databases are first-class library roots in phase 1 or join in phase 2.

## Phase 0 outcome (2026-12-10, stopped early)

AI tagging is **on hold until Ned has seen a working prototype** of the library itself. What the spike
measured before it stopped (195 images Ned labelled; local models on the M4):

- Subject: 86–89% agreement with Ned for both `qwen3-vl` and `gemma4:26b`. Usable.
- Style: 33–34% as worded. Mostly vocabulary: Ned's *comic* means comic-art linework (incl.
  coloured-pencil and painted-look variants, panels irrelevant), which the models call
  *illustration*. 61–62% if comic = illustration, 77–79% if all drawn/painted styles merge.
  If Style comes back, give it a main style plus an optional second one.
- Speed: `gemma4` looked ~6× faster than `qwen3-vl` (~3 s vs ~19 s per image), but its timing was
  taken under contention. Re-measure before choosing.
- Character results were never scored: the descriptions were wrong in the first run and the corrected
  run never ran. Comparing against reference pictures took ~1 min per image, so at most a fallback.
- Spike files (kept outside the repo): `~/Documents/TanqueLibrarySpike/`, `RESUME.md`.

## Phase 2a: projects you can use (started 2026-12-15)

The prototype shipped phase 1 and the culling half of phase 2, but nothing for grouping images.
Phase 2 as written (four kinds of membership, characters, DT databases, Takeout albums) is too
much for one step, so 2a is the part that makes the Library useful for organising:

1. **Select several images.** Cmd-click toggles, Shift-click selects a range; X / P / U act on
   the whole selection.
2. **Projects.** A sidebar section with New, Rename, Notes and Delete (deleting a project never
   touches images). Add the selection, or **every image the current search matches**, to a
   project; remove images from it. One image can be in many projects. A cover image (chosen, or
   the first one added).
3. **Smart projects = saved searches.** Save the current filters under a name; picking it puts
   the filters back. Covers "LoRA = manor_v3" and "prompt contains Ezra" without a rules engine.
4. **Actions on a selection or a whole project:** add to Generate's moodboard, and *Copy to
   folder…* (copies out; originals untouched).

Design rules:

- **Membership is keyed by the folder's path plus the file's path inside it, never by row id.**
  SQLite reuses image and root ids (the thumbnail bug of 2026-12-12), so an id-keyed project
  would lose or swap images after a folder is removed and added again. Keyed by path, a project
  survives that, a rescan, and a Cull → Restore round trip.
- An offline drive's images stay in their projects and still show (their index rows and
  thumbnails remain).
- Project ids use `AUTOINCREMENT` so a deleted project's id is never handed to a new one.

Not in 2a: sending to the Render Queue (it needs gallery records, a bigger change), characters,
DT database links, Takeout albums as projects, tags.

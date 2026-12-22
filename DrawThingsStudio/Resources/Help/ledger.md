---
title: Render Ledger & activity strip
order: 14
---

# Render Ledger & activity strip

Two views of the renders the app sends to Draw Things: the **activity strip** in the top bar for what's happening now, and **Labs → Ledger** for everything that has happened.

## Activity strip

While anything renders, a strip appears in the top bar. It shows what's running and from which section, how many are queued behind it, a progress bar and the time left. When nothing is rendering, it disappears.

- **Time left** comes from your past renders of the same model and size, so it gets better the more you render.
- **Health** — a line says whether the render is still moving, quiet but normal for this stage, or making no progress.
- **Click the strip** for a card per render and **Open Ledger**. Renders flagged since you last opened the Ledger are counted in amber.

## The Ledger

**Labs → Ledger** lists every render from every section — Generate, inpainting, the Render Queue, StoryFlow, Story Studio and the Style Browser — newest first. Each row shows when it ran and from where, what was asked, what came back, and how long each stage took.

**Flags** mark a render that came back different from what was asked:

- extra or missing images;
- a clip shorter than Draw Things' frame grid allows;
- the wrong size;
- a model the server doesn't list;
- an empty result, a timeout or an error.

Select a row for its thumbnail and stages, then:

- **Reveal Output in Finder**;
- **Send to Generate** — replaces Generate's prompt and settings with this render's;
- **Copy Config for Draw Things**;
- **Go to** the section that made it.

A render made from a source image says so; the Ledger doesn't keep the source. **Open Request Log** shows the raw requests, stages and stalls behind the rows, for troubleshooting.

The Ledger keeps your last 1,000 renders, in its own files outside the app's database. To forget them, prompts and previews included, use **Settings → Diagnostics → Render history → Clear…**. Images saved in your gallery are kept, and so are renders still running.

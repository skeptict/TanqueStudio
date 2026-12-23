---
title: Troubleshooting
order: 17
---

# Troubleshooting

## "Draw Things returned no image"

The server accepted the request but produced nothing. The usual causes, in order of likelihood:

- **The model isn't downloaded in Draw Things.** Presets and pasted configs happily reference models you don't have. Open Draw Things and download it.
- **The sampler isn't supported by this model.** Try the model's default sampler.
- **The shared secret doesn't match.** Fix it in Settings → Draw Things Connection.

## Empty model list

A connection or shared-secret problem — see *Connecting to Draw Things*. It is not a sign of a broken install.

## A model isn't on this server

The config names a model the connected Draw Things doesn't have. The message says where else Tanque Studio looked:

- **"DT+ has it, if Bridge Mode is on"** — Draw Things' cloud lists the model. It renders correctly only if Bridge Mode is on in Draw Things and your DT+ plan covers the render. Tanque Studio can't see whether Bridge Mode is on.
- **"isn't on this server or on DT+"** — neither lists it. Pick another model, or download this one in Draw Things.
- **"DT+ couldn't be checked"** — Tanque Studio hasn't been able to get DT+'s list.

You're never stopped from rendering, and Tanque Studio never swaps the model itself. When Draw Things can't find a model, though, it renders with a different one and doesn't say so.

## Inpaint won't start

- **"Paint a region to inpaint first"** — the mask is empty.
- **"The painted region was fully erased"** — everything you painted was erased again; paint a fresh region.

## Gallery images showing a placeholder

Gallery entries whose files were deleted or moved on disk are hidden or fail to load. If your images live in a custom save folder (Settings → Image Folder), the folder must still be reachable — reselect it if access was lost.

## Where things live

- **Generated images** — `~/Library/Application Support/TanqueStudio/GeneratedImages/`, unless you set a custom folder in Settings.
- **Request log** — every request to Draw Things is logged for debugging at:

```
~/Library/Application Support/TanqueStudio/request_log.txt
```

When reporting a problem, the tail of that file usually tells the story.

## Known limitations

- Very long video renders arrive fully in memory (≈1 GB for 450 frames) — see *Video generations*.
- The inpaint mask is binary; there is no soft-edged brush yet.
- Intel Macs: a launch failure exists with an unknown root cause (low priority — Apple Silicon unaffected).

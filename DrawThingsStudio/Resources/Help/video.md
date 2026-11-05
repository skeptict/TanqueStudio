---
title: Video generations
order: 6
---

# Video generations

Draw Things video models (Wan, LTX, …) return one image per frame. Tanque Studio captures the whole series as a single grouped gallery item.

## Rendering a video

1. Pick a video-capable model (several bundled presets set frame counts already).
2. In the left panel's **Advanced** section, set **Frames** (anything above 1 is a video render) and optionally **FPS** (0 = model default).
3. Generate. Every frame is saved as one gallery **series** — JPEG frames sharing one group.

**Frames is a free-form field on purpose.** Draw Things' own client UI stops at 121 frames, but the gRPC server accepts more — Tanque Studio talks gRPC directly, so 450 frames is a legitimate value, whether typed or pasted as `{"numFrames":450}`.

## The series in the gallery

A series appears as one cell with a **▶ N** badge (N = frame count). Selecting it shows frame 0 on the canvas with a **frame scrubber** at the bottom — slider, frame counter, and single-frame step buttons. Each frame is an ordinary gallery image: zoom, pan, inpaint, or crop any individual frame as usual.

## Export

Right-click the series cell (or use the Actions tab with the series selected):

- **Export Frames…** — writes every frame as numbered JPEGs (`…_f0001.jpg`) into a folder you pick.
- **Export Movie…** — assembles an H.264 `.mp4`. Frame rate comes from the config's FPS; when unset, a per-family default is used (LTX 25 fps, Wan 16 fps, otherwise 16).
- **Score & Export Movie…** (Actions tab) — exports the movie with a soundtrack you choose. See *Score this clip* below.
- **Delete Series** — removes all frames after one confirmation.

## Score this clip

**Score & Export Movie…** opens a sheet with two sources at the top.

- **Loop** — a TanqueLoops loop (`.tanque.json`, shared from the phone or saved from TanqueLoops on the Mac). **Import Loop…** or drop the file on the sheet. Pick the chain or one pattern and the bar to start on; the loop repeats to the clip's length.
- **YuE2** — an instrumental from YuE2 Studio, the song generator, running at the address in **Settings → Audio** (**Test** there checks it). Write a style line — genre, instruments, mood, tempo, e.g. *ambient synth pad, slow, warm, instrumental, 70 BPM* — or press **✨ Draft from prompt** to have your LLM write one from the clip's prompt. Leave **Seed** blank for a random one. **Generate** queues the job; the sheet shows its stage and how long it has run. A song takes minutes (one 3:22 song took 5 minutes on an M1 Pro) and is far longer than a clip, so pick where the excerpt starts: the stepper moves a second at a time, **+5 s** skips YuE2's quiet intro.
  - Every score is filed in YuE2's **Tanque Studio scores** project, on a track named after the clip, so you can find it in YuE2's own library too. **Use an existing score…** lists that project's finished scores, so a score can go on another clip or be re-cut without a new job.
  - **Cancel Job** (or the sheet's **Cancel**) cancels the job in YuE2. **Close, Keep Job** closes the sheet and leaves it running; its score turns up under **Use an existing score…** when it's done. Tanque Studio never deletes YuE2 jobs or songs.
  - YuE2's model weights are licensed **CC BY-NC 4.0**: scores are for non-commercial use only.

Both sources share the rest of the sheet. When the clip has its own Draw Things audio (LTX), the **Draw Things audio** slider mixes it under the score; at 0% the score replaces it. **▶ Preview** plays exactly what will be exported. The finished movie's metadata records the source — the loop itself, or the YuE2 job, seed, style and excerpt — and the export message says which soundtrack it got.

## Memory note

Frames arrive from Draw Things in memory all at once — a 450-frame render spikes RAM by roughly a gigabyte while the response lands. Long renders on low-RAM machines: keep an eye on it.

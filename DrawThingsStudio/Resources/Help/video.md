---
title: Video generations
order: 6
---

# Video generations

Draw Things video models (Wan, LTX, HunyuanVideo, …) return one image per frame. Tanque Studio saves the whole run as a single grouped gallery item, a **series**.

## Rendering a video

1. Pick a video model in the drawer's **Model** section.
2. In the drawer's **Parameters** section, set **Frames** — anything above 1 is a video render; 0 or 1 is a still. A note under the field confirms the frames will be saved as one series.
3. Generate. Every frame is saved as a JPEG, and the frames are grouped into one series.

**Frames is a free-form field on purpose.** Draw Things' own app stops at 121 frames, but its server accepts more — Tanque Studio talks to the server directly, so 450 frames is a legitimate value, whether typed or pasted as `{"numFrames":450}`.

If Frames is above 1 but the model isn't a video model, an orange note warns you: some image models render every frame, which takes minutes. Set Frames to 0 for a still.

**SVD FPS**, just below Frames, only matters for Stable Video Diffusion: it's the frame rate SVD imitates, which shapes how much moves between frames. Other models ignore it, and it does not set the playback speed.

## The series in the filmstrip

A series appears as one cell with a **▶ N** badge (N = frame count). Click it to load frame 0 onto the canvas with a **frame scrubber** at the bottom — slider, frame counter (`3 / 121`), and previous / next frame buttons. The scrubber shows in View mode. Each frame is an ordinary image: zoom, pan, inpaint or crop any one of them as usual.

## Export

Right-click the series cell, or use the drawer's **Actions** section while the series is selected:

- **Export Frames…** — writes every frame as numbered JPEGs (`…_f0001.jpg`) into a folder you pick.
- **Export Movie…** — assembles an H.264 `.mp4`, played at the rate Draw Things itself uses for that model: LTX 25 fps, Wan 16 fps (Wan 2.2 5B 24), HunyuanVideo 30 fps, and 30 for a model Draw Things has no rate for. If the render came with a soundtrack, the movie includes it; the message after export says which.
- **Score & Export Movie…** (Actions section) — exports the movie with a soundtrack you choose. See *Score this clip* below.
- **Cancel Export** (Actions section) stops an export in progress.

The right-click menu also has **Reveal in Finder** and **Delete Series**, which removes every frame after one confirmation.

## Score this clip

**Score & Export Movie…** opens a sheet with two sources at the top.

- **Loop** — a TanqueLoops loop (`.tanque.json`, shared from the phone or saved from TanqueLoops on the Mac). **Import Loop…** or drop the file on the sheet. Pick the chain or one pattern and the bar to start on; the loop repeats to the clip's length.
- **YuE2** — an instrumental from YuE2 Studio, the song generator, running at the address in **Settings → Audio** (**Test** there checks it). Write a style line — genre, instruments, mood, tempo, e.g. *ambient synth pad, slow, warm, instrumental, 70 BPM* — or press **✨ Draft from prompt** to have your LLM write one from the clip's prompt. Leave **Seed** blank for a random one. **Generate** queues the job; the sheet shows its stage and how long it has run. A song takes minutes (one 3:22 song took 5 minutes on an M1 Pro) and is far longer than a clip, so pick where the excerpt starts: the stepper moves a second at a time, **+5 s** skips YuE2's quiet intro.
  - Every score is filed in YuE2's **Tanque Studio scores** project, on a track named after the clip, so you can find it in YuE2's own library too. **Use an existing score…** lists that project's finished scores, so a score can go on another clip or be re-cut without a new job.
  - **Cancel Job** (or the sheet's **Cancel**) cancels the job in YuE2. **Close, Keep Job** closes the sheet and leaves it running; its score turns up under **Use an existing score…** when it's done. Tanque Studio never deletes YuE2 jobs or songs.
  - YuE2's model weights are licensed **CC BY-NC 4.0**: scores are for non-commercial use only.

Both sources share the rest of the sheet. When the clip has its own Draw Things audio (LTX), the **Draw Things audio** slider mixes it under the score; at 0% the score replaces it. The clip's audio is first matched to the score's loudness, so 100% means as loud as the score and 40% sits clearly underneath, however quietly Draw Things rendered it. **▶ Preview** plays exactly what will be exported. The finished movie's metadata records the source — the loop itself, or the YuE2 job, seed, style and excerpt — and the export message says which soundtrack it got.

## Memory note

Frames arrive from Draw Things in memory all at once, so a long render spikes RAM while the response lands. On low-memory machines, keep an eye on it.

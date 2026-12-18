# Tanque Studio 0.9.64

**A command bar, soundtracks for clips, and patterns as a source.** Press ⌘K anywhere to run an
action by typing its name. Give a video clip a soundtrack from a TanqueLoops loop or a YuE2 song.
Start an image from a geometric star pattern. Also fixes Draw Things projects that showed 0 images.

If you're on 0.9.54 or later, **Tanque Studio → Check for Updates…** finds this version. On 0.9.53
or earlier, download it from the releases page.

## ⌘K command bar

- **Opening it:** press **⌘K** on any screen, or click **Do anything… ⌘K** in the top bar, left of
  the server menu.
- **Using it:** type part of a name, like "pal", "dt+" or "render q". ↑ and ↓ choose, Return runs,
  Esc or a click outside closes. The cursor goes back where it was.
- **What it runs:**
  - Go to any section or Labs tab.
  - Switch the Draw Things server preset or the LLM preset.
  - Generate, or Cancel while a render runs. Copy Config for Draw Things.
  - Pick an Assist operation. It opens Generate's Assist section on that operation; nothing is
    sent until you press Run.
  - With an image on Generate's canvas: Use as img2img Source, Add to Moodboard, Extract Palette.
  - Open a Draw Things project by name.
  - When nothing matches, **Search Library for "…"** searches Labs → Library for what you typed.
- **Order:** on Generate with an image, the image actions come first; elsewhere, navigation and
  presets do. With the field empty, the commands you ran recently are at the top. That list resets
  when you quit.
- Every action already had a button or menu. Nothing has moved.

## Score this clip

- **Score & Export Movie…** in Generate's Actions section, and in the Project Browser for a clip,
  exports the movie with a soundtrack you choose.
- **Loop:** a TanqueLoops loop (`.tanque.json`). Import it or drop it on the sheet, pick the chain
  or one pattern and the bar to start on, and it repeats to the clip's length.
- **YuE2:** an instrumental from YuE2 Studio, running at the address in **Settings → Audio**.
  - Write a style line, or press **✨ Draft from prompt** to have your LLM write one from the
    clip's prompt.
  - A song takes minutes and is longer than the clip, so you pick where the excerpt starts.
  - Scores are filed in YuE2's **Tanque Studio scores** project, and **Use an existing score…**
    reuses one without a new job.
  - YuE2's model weights are licensed CC BY-NC 4.0, so scores are for non-commercial use only.
- **Draw Things audio:** when the clip has its own audio (LTX), a slider mixes it under the score.
  At 0% the score replaces it. The clip's audio is matched to the score's loudness first.
- **▶ Preview** plays exactly what will be exported, and the movie's metadata records the source.

## Pattern source

- **Pattern…** in Generate's **img2img & Moodboard** section makes a square or hexagonal star
  pattern at the canvas size, with a live preview. Contact angle, repeats, line weight, and ground
  and line colours are adjustable, with Light and Dark presets.
- **Use as Source** sets it as the img2img source. If Strength is outside 0.85–0.90, it moves to
  0.88 and says so, with **Revert**. Lower strengths copy the pattern; higher ones lose it.
- The colours steer the material: a light ground tends to give a light render, a dark one a dark
  render.
- Prompts that describe a flat, head-on surface (a wall panel, a tabletop) suit a pattern better
  than one seen in perspective, like a floor.

## Fixes

- **Draw Things projects that showed 0 images** now open. A project copied without the `-wal` and
  `-shm` files next to it couldn't be read, and the browser showed it as empty instead of saying
  so. This was the open item in the 0.9.63 notes.

## Checked before release

- Test suite: 815 passed, 8 skipped, 0 failures.
- **Command bar, checked in the app:** ⌘K and the pill, filtering, ↑/↓/Return/Esc, focus into the
  field and back, preset switching, opening a project, the Library search, the order on Generate,
  an Assist operation opening without running, Use as img2img Source and Extract Palette.
- **Score this clip:** a loop-scored export's audio matches a direct render of the loop, and the
  Draw Things mix was listened to at 40% and 100%. A YuE2-scored export was listened to.
- **Pattern source:** one live render on Krea 2 Turbo through the app, at 2048×1152 and strength
  0.88. The pattern came back exact. Revert and Remove worked.
- **0 images fix:** checked on a project copied without its `-wal` and `-shm` files, which now
  shows its 4 images.
- **Not checked:**
  - In the command bar: **Copy Image's Config** (it appears only when the image's config differs
    from the panel's), Add to Moodboard, and opening an Assist operation while already on Generate.
  - Picking a score from **Use an existing score…** with a real mouse.
  - Once, mid-render, the Generate button's progress bar looked taller than it should, filling much
    of the settings panel. It was seen in one background capture and may not be real. If you see
    it, please open an issue.

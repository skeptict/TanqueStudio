---
title: StoryFlow (Labs)
order: 13
---

# StoryFlow (Labs)

StoryFlow is a **workflow engine**: instead of one prompt → one image, you build a list of steps that accumulate a config and a prompt, then generate — repeatedly, with loops and variables. Good for series work: same scene at ten seeds, one character in five settings, style sweeps.

StoryFlow, its project format and its Draw Things Pipeline script are by wetcircuit (Cutscene Artist): [cutsceneartist.com/DrawThings](https://cutsceneartist.com/DrawThings). Tanque Studio opens, edits and runs StoryFlow projects.

## The three panels

- **Variables** (left) — reusable pieces, referenced by prefix in step text:
  - `#config` — a saved generation config, the same as a recipe in Generate
  - `@prompt` — a text fragment
  - `@image` — an image reference
  - `@lora` — a LoRA filename + weight
  - `$wildcard` — a random pick from pipe-separated options (`red|green|blue`)
- **Steps** (center) — the workflow, executed top to bottom. Drag to reorder.
- **Output** (right) — run controls, progress, and results.

## How steps accumulate

A **Config** step sets or merges generation settings; a **Prompt** step appends (or replaces) prompt text — `@var` and `$wildcard` tokens resolve at run time. A **Generate** step renders with whatever has accumulated so far. Between generates you can keep stacking changes — that's the accumulator model.

Other step types: **Loop / End Loop** (repeat a block N times — wildcards re-roll each pass), canvas operations (load/save/clear canvas, move/scale, crop), moodboard operations (add image, canvas to moodboard, clear), and **Note** for annotations.

**Prefix** puts text in front of the accumulated prompt; **Concat** adds it to the end. Neither adds a space or comma for you.

## Video lengths

Each video model only accepts certain lengths:

- **Wan**: 5, 9, 13… frames, at 16 fps
- **LTX**: 9, 17, 25… frames, at 25 fps
- **H3**: 22, 39, 56… frames, at 24 fps

In **Video Frames**, pick the model and drag to a length; the seconds are shown beside it. You can type any number, including longer ones. If it doesn't fit, the step names the nearest lengths that do and sends yours as typed.

**Frames by Dialog** works out a length from the quoted words in the prompt. For Wan and H3 it uses the model's own frame rate and rounds up to a length the model accepts, padding included. For H3 that can differ by a few frames from what the Draw Things script picks. Put the Config step with your model before it: with no model set, it uses LTX timing.

## Folders in loops

A folder step takes one image each time it runs:

- **loop** — in order, then round again
- **once** — in order, then stays on the last one
- **shuffle** — every image once in random order before any repeats
- **random** — any image each time

Files saved earlier in the same run are included. Each loop starts the order again. **Add to Moodboard** and **Load Mask** folder steps have the same modes, but only Draw Things runs those two.

**Save Image** in a loop numbers its files from its own **Start at**, so two of them can count separately. In older projects the start number is on the Loop, and those still number the same way until you change **Start at**.

## Projects

Workflows and variables save as JSON files. Projects export and re-import losslessly, and workflows can also export as a Draw Things pipeline.

Projects from a newer StoryFlow Editor open too. Anything Tanque Studio doesn't recognise stays in the list, is skipped when you run, and is written back unchanged when you save. The note above the steps says what a run will skip.

Steps switched off in the Editor show **Off** here. They aren't run or exported, and stay off when you save. A **group**'s steps run in order as part of the workflow. A **Selector** is kept, but a run skips it and all its options, and says so first.

If a file can't be opened, a message says why and your open workflow stays as it was.

If a project uses a variable name you already have, such as `#base`, runs use the version in your library. Saving the project keeps the file's own version unless you change yours after loading it.

Wildcards and sweeps set to **menu** or **combobox** ask you to choose in Draw Things. Tanque Studio goes through their options in order instead, and says so before the run.

Generated images land in the regular gallery.

Story Studio builds on this same engine — it compiles scenes into StoryFlow workflows under the hood.

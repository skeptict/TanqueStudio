---
title: Render Queue (Labs)
order: 15
---

# Render Queue

**Labs → Render Queue** turns one prompt and config into a list of renders and runs them one after another. Use it to try several models, seeds or prompts, or to animate a set of stills, without waiting at your Mac.

## Getting started

1. Under **Base**, write a **Prompt** and set **Base Config**. **Use a recipe…** copies in Generate's current settings or a recipe.
2. Press **Add Axis**, choose what to vary, and type the values, one per line. For three seeds, choose **Seed** and type three numbers.
3. Check the job count on the **Expand** button, then press it. Each combination becomes a job in the list.
4. Delete any jobs you don't want, then press **Run**.

Finished images go to your gallery.

## Base

Every job starts from the Base settings, and an axis replaces them for the setting it varies.

- **Negative Prompt** — leave it empty to keep the config's own.
- **Source Image** — optional. Every job renders from it, unless you add a Source Image axis.
- **Fit canvas to source image** — reshapes each job's canvas to match its source, at about the same pixel count. With it off, Draw Things stretches the source to fill the canvas.

## Axes

An axis can vary the prompt, negative prompt, model, sampler, seed mode, LoRA set, steps, seed, guidance scale, strength, shift or source image.

- **Prompts with line breaks** — put a line of `---` between prompts, and each one can run over several lines.
- **Generate Ideas**, on a Prompt axis, asks your LLM for up to 30 prompts on a topic and adds them to the axis.
- **LoRA sets** — one set per line, as `file@weight, file@weight`. A blank line means no LoRAs, so a stray one at the end adds jobs.
- **Models, samplers and seed modes** need their exact names. For models, use the file name.
- **Numbers** — a line that isn't a valid number still makes a job, using the base config's value.

### Cross and Pair

**Cross** tries every value against every value of the other axes: 3 prompts and 2 step counts make 6 jobs.

**Pair** moves axes along together: image 1 with prompt 1, image 2 with prompt 2. Set it on both axes, because one paired axis on its own acts like Cross. If their lengths differ, pairing stops at the shorter one.

With two or more axes, the line above **Expand** shows how the count was reached, such as `Prompt 3 × Steps 2 = 6 jobs`. For video, the button also shows the total frames, which is the better guide to how long a run will take.

## Jobs

Each job keeps its own prompt, config and source image. Changing the Base or the axes later doesn't change jobs already in the list, and pressing **Expand** again adds more jobs below them.

- **Run** renders the pending jobs in list order. If one fails, the rest carry on, and its row says why.
- **Pause** lets the current job finish, then stops. **Resume** carries on from there.
- **Stop** ends the run now and puts the current job back to pending.
- **The arrows** at the left of a row move it up or down.
- **↺** puts one finished or failed job back to pending. **Reset** does it for all of them.
- **✕** removes a job, and **Clear All** empties the list. Images already made stay in the gallery.

A seed of `-1` is random. The job picks a number when it first renders and keeps it, so running that job again uses the same seed.

You can leave the Render Queue while it runs. The activity strip in the top bar shows its progress.

## After a run

- **Compare Results** opens 2 to 16 finished images side by side. To compare only some, ⌘-click those jobs first. Video clips can't be compared.
- **Use Results as Sources** puts the finished images into a Source Image axis, in list order.

A video job saves its frames to the gallery as one series, with an `.mp4` beside them. If its row says *frames only, no movie*, the frames are safe and you can still export the movie from the gallery.

## Example: make stills, then animate them

1. With an image model in **Base Config**, add a **Prompt** axis with one line per picture. Press **Expand**, then **Run**.
2. When they're done, press **Use Results as Sources**.
3. Switch **Base Config** to a video model.
4. Replace the prompts with one line of motion for each still, in the same order, and set that axis to **Pair**.
5. Check that **Expand** shows one job per still, press it, then **Run**. The finished stills aren't rendered again.

## If something looks wrong

- **A model warning above Expand** means your server doesn't list that model. If it's on Draw Things+, turn on Bridge Mode in Draw Things. Otherwise Draw Things may use a different model without saying so, so test one render before a long run.
- **"Draw Things returned no image"** — check that you're signed in to Draw Things+.
- **Far more jobs than you expected** — two axes are probably on **Cross** that should be on **Pair**.

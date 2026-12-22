---
title: Presets, LoRAs & pasted configs
order: 7
---

# Presets, LoRAs & pasted configs

## Built-in presets

**Parameters → Choose Recipe…** lists every recipe in one searchable place: your own, the configs you saved in Draw Things, and Draw Things' own presets. **Load** shows what it will change first.

The Draw Things presets are the same list Draw Things itself uses. Tanque Studio downloads it once a day, so presets for new models appear without an app update; offline, it uses the last copy it has. A preset names a specific model file (e.g. `flux_1_dev_q5p.ckpt`), so it renders only if Draw Things has that model.

## Your Draw Things configs

In **Choose Recipe…**, click **Pick custom_configs.json…** to list the configs you saved in Draw Things itself. The file lives in the Draw Things container:

```
~/Library/Containers/com.liuliu.draw-things/Data/Documents/custom_configs.json
```

You pick it once. It's read again each time, so configs you add in Draw Things later show up too.

To copy a single config over instead, use **Paste as Recipe…** (see *Recipes, change list & Undo*).

## LoRAs

The **LoRAs** section lists the active LoRAs with per-LoRA weight sliders. The + button opens a picker fed by the connected server's inventory; you can also type a filename manually. LoRAs travel with configs — presets, pasted configs, and *Send Config* from the inspector all carry them.

## Pasted configs

To keep a config copied in Draw Things without loading it, use **Recipe → Paste as Recipe…**.

**Actions → Paste Config from DT** accepts a config JSON copied from Draw Things (or written by hand) and applies it to the left panel. Two things make this more than a convenience:

- Values are passed through **without clamping to Draw Things' client UI limits**. `{"numFrames":450}` really renders 450 frames — the gRPC server accepts values the DT client's own sliders stop short of.
- Pasted configs carry the settings added with **+ Parameter** too (CLIP Skip, TeaCache and the rest), and so does Copy Config for DT.
- Pasting shows **This replaces N settings** first, with each old and new value, and **Undo** afterwards. Choose Recipe… → **Load** works the same way. See *Recipes, change list & Undo*.
- **Copy Config for DT** goes the other way: the current left-panel state as JSON, pasteable into Draw Things.

---
title: Film Finish
order: 16
---

# Film Finish

**Labs → Film Finish**, or the Film Finish tile on the Dashboard, adds a filmic finish to a finished image: **halation**, the red-orange glow that film gives bright highlights, and a **LUT**, a colour look from a `.cube` file. It works on a copy. Your original file is never changed.

Use it last, after any edit-model pass. Edit models such as Klein, Qwen Image and Fibo tend to strip film character out of an image.

## Getting started

1. **Open Image…**, or drop a PNG or JPEG onto the canvas.
2. Adjust halation, add a LUT if you like, and **press and hold "Hold to see Before"** to compare with the original.
3. **Export PNG…** saves the finished image at full size as `<name>-finished.png`. A Draw Things render keeps its prompt and settings, so it still opens with them.

## Halation

Halation picks out the brightest parts of the image and spreads a tinted glow around them. It shows most on night scenes, neon, lamps and bright edges against dark areas.

- **Threshold** — how bright a spot must be to glow. Lower catches more of the image.
- **Softness** — how gradually the glow fades in around the threshold. 0 is a hard cut.
- **Radius** — how far the glow spreads, as a fraction of the image's shorter side. The preview and the full-size export match.
- **Strength** — how bright the glow is.
- **Core protection** — keeps the highlight itself clean, so the colour sits around it rather than on it.
- **Tint** — the glow's colour. Film's is red-orange.
- **Blend** — **Screen** adds the glow gently and never pushes anything past white. **Add** is hotter: highlights flare and clip sooner.

The arrows beside each value nudge it by one step in its last digit. **Reset halation** goes back to the defaults.

### The halation layer on its own

Tick **Show halation only** to see just the glow, on black. The export button becomes **Export Halation PNG…**, which saves that layer at full size as `<name>-halation.png`, with no LUT. In another editor, place it over the original and set its blend to **Screen** or **Add**. You can then mask it, recolour it or change its strength there.

## LUTs

**Open .cube…** loads a colour look. Its own **Strength** slider blends the look with the image underneath. **Clear** removes it. The LUT is applied after halation, so the glow takes on the look too.

Film Finish reads **3D** `.cube` files with an input range of 0–1. It refuses 1D LUTs and says why. Many LUTs are meant for log footage from a camera and will look wrong on a render; looks made for Rec.709 or sRGB suit renders best. DaVinci Resolve installs some film emulations, such as *Rec709 Kodak 2383 D65*, in `/Library/Application Support/Blackmagic Design/DaVinci Resolve/LUT/Film Looks/`.

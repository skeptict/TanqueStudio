# Tanque Studio 0.9.60

**Generate's settings now read like Draw Things'.** The Focus Room drawer lists its settings in
the same order and under the same names as Draw Things' own settings sidebar. This release also
fixes the img2img preview, which showed only part of a tall source image, and brings Help up to
date with the Focus Room.

If you're on 0.9.54 or later, **Tanque Studio → Check for Updates…** finds this version. On 0.9.53
or earlier, download it from the releases page.

## Generate

- **Draw Things' order:** from Model down, the drawer follows Draw Things' *Settings → All*
  sidebar: Model, LoRAs, Canvas Size, Parameters, Hires Fix, Tiling. XL Magic, which has no Draw
  Things row, comes last. Inside Parameters the order is Seed, Seed Mode, Steps, Text Guidance,
  CFG Zero*, Sampler, SSS, Resolution Dpt. Shift, Shift, Batch Size. Tiled Decoding now comes
  before Tiled Diffusion.
- **Draw Things' names:** *CFG* is now **Text Guidance**, *CFG-Zero\** is **CFG Zero\***, and
  *Res. Shift* is **Resolution Dpt. Shift**. The Project Browser's detail panel says Text
  Guidance too.
- **One difference from Draw Things:** Draw Things puts Seed above Image Size. Here, Seed stays in
  Parameters, after Canvas Size. The canvas works as before: the main canvas shows the current
  image, and the img2img source has its own slot in the *img2img & Moodboard* section.

## Fixes

- **The img2img preview showed only a strip of a tall image.** The preview box cropped a
  portrait source to its middle, so a palette sent at a portrait canvas size seemed to have only
  one colour. Draw Things always received the whole image; only the preview was wrong. It now
  shows the whole image. Checked in the app on this Mac with a 960×1280 three-colour palette; the
  iMac where it was reported hasn't run this build yet.

## Help

- The **Generate**, **Canvas** and **Video** topics now describe the Focus Room, not the old
  four-column Generate screen: the filmstrip and its menus, the drawer's sections and Actions,
  where Frames and SVD FPS live, and how video export works.

## Checked before release

- Test suite: 698 passed, 8 skipped, 0 failures.
- The drawer's order and new names, the Project Browser's Text Guidance row, and the img2img
  preview were each checked in the app. The Help rewrites are text only and weren't read through
  in the app's Help window.

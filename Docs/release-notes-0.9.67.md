# Tanque Studio 0.9.67

**Film Finish, and a fix for Intel Macs.** A new Labs tool gives a finished render the glow that
film gives bright highlights, and a colour look from your own `.cube` LUTs. On an Intel iMac,
clicking a deleted image no longer pushes the window off the bottom of the screen.

If you're on 0.9.54 or later, **Tanque Studio → Check for Updates…** finds this version. On 0.9.53
or earlier, download it from the releases page.

## Film Finish

**Labs → Film Finish**, or the new tile on the Dashboard. Open or drop an image, and it works on a
copy; the original file is never changed. Use it last, after any edit-model pass: edit models such
as Klein, Qwen Image and Fibo tend to strip film character out of an image.

- **Halation** spreads a red-orange glow around the brightest parts of the image. Threshold,
  softness, radius, strength, core protection (keeps the highlight itself clean), tint, and a
  **Screen** or **Add** blend. Screen is gentle and never goes past white; Add is hotter and
  clips sooner. Each slider has arrows that nudge it by one step.
- **LUTs**: load a 3D `.cube` file and set how strongly it applies. 1D LUTs are refused, with a
  message saying why. Looks made for Rec.709 or sRGB suit renders best; DaVinci Resolve installs
  some film emulations, such as *Rec709 Kodak 2383 D65*.
- **Hold to see Before** compares with the original.
- **Export PNG…** saves the finish at full size, and a render keeps its Draw Things prompt and
  settings.
- **Export Halation PNG…**: tick *Show halation only* and the export saves just the glow, on
  black, at full size. Layer it over the original in another editor with Screen or Add to mask or
  recolour it there.

A new Help topic covers each control.

## Fixes

- **A missing image no longer grows the window past the screen (Intel Macs).** Clicking a gallery
  thumbnail whose file had been deleted showed "Image file not found at: …", and on an Intel iMac
  the window then extended below the bottom of the display. The long file path, wrapping at a very
  narrow width, was setting the window's minimum height. The Generate canvas no longer sets the
  window's size, and the error shows three lines with the middle of the path cut (hover for all of
  it). **Confirmed on the Intel iMac** where it happened.

## Known issues

- Talk's toast counts a prompt change as one of the "settings" it replaced.
- Text copied out of the change list can carry invisible zero-width spaces after the underscores in
  long LoRA names. Paste into a plain-text editor to strip them.
- Film Finish forgets its image, settings and LUT when you leave it for another tab or section.
  Export before you go.

## Checked before release

- Test suite: 1098 run, 14 skipped (live-server tests), 0 failures, including 17 Film Finish tests
  and 3 for the window fix (one fails on the old error banner). Third-party notices unchanged.
- **Film Finish, in the app:** halation and the slider arrows, Export PNG, Export Halation PNG,
  loading a LUT (*Rec709 Kodak 2383 D65*), Hold to see Before, and the Help topic.
- **Window fix, on the Intel iMac:** a notarized test build (0.9.66.1) with a deleted image in the
  gallery — the window kept its size. On an M-series Mac, the error banner on the Generate canvas
  with the layout unchanged.
- **Not checked:**
  - VoiceOver on Film Finish's arrows and on the error banner's dismiss button.
  - Film Finish with very large images (8K) for preview speed, and with HEIC or TIFF files.
  - A long Talk error on the Intel iMac. The same canvas change covers it, but nobody tried it
    there.

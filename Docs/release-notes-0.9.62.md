# Tanque Studio 0.9.62

**Projects come to the Library.** In Labs → Library you can now gather images into projects,
save a search as a smart project, and select many images at once to act on them together. This
release also adds Copy and Clear buttons to the prompt boxes, and finer control over img2img
Strength.

If you're on 0.9.54 or later, **Tanque Studio → Check for Updates…** finds this version. On 0.9.53
or earlier, download it from the releases page.

## Library: projects and multi-select

- **Projects:** create a project, add images to it, give it a cover and notes, rename it or
  remove it. A project remembers its images by file, so it survives rescans, Cull/Restore,
  and removing and re-adding a folder.
- **Smart projects** save a search. They fill themselves from whatever matches, and you can
  update the search later.
- **Multi-select:** ⌘-click and ⇧-click pick several images, and ⌘A picks them all. A selection
  panel then lets you:
  - add them to a project
  - send up to 8 to Generate's moodboard
  - copy them out to a folder (a name that's already taken gets a suffix; nothing is
    overwritten)
  - mark them all at once

## Copy and Clear on prompt boxes

- Every prompt box now has two small brass buttons just above it:
  - **Copy all** puts the box's text on the clipboard. A checkmark confirms it.
  - **Clear all** empties the box. For 5 seconds afterwards the button becomes **Undo clear**
    and puts the text back.
- **Where:**
  - Generate's prompt and negative prompt
  - Assist's input
  - the Prompt Composer's prose
  - the Style Editor
  - Writing Desk Assist
  - every Story Studio text field
  - StoryFlow's approval sheet
  - the Render Queue's base prompts

## Smaller things

- **img2img Strength** moves in 1% steps instead of 5%, and has ‹ › buttons to nudge it by 1%.
- **Library:** Rename now opens with the project's current name filled in.

## Checked before release

- Test suite: 724 passed, 8 skipped, 0 failures.
- Checked in the app:
  - **Library:** multi-select, ⌘A, marking several images at once, the moodboard, copying out
    (including name clashes), new/rename/notes (kept after a relaunch), cover, remove and
    updating a smart project.
  - **Copy and Clear:** copy, clear and undo, and the placement above the boxes.
  - **Strength:** the ‹ › buttons.
- **Not checked in the app:**
  - **Library:** copying out to a drive that's offline, and removing and re-adding a folder
    (a test covers it).
  - **Copy and Clear:** every box except Generate's.

  If any of these misbehave, please open an issue.

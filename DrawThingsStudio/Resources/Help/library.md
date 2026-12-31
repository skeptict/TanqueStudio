---
title: Library (Labs)
order: 16
---

# Library

**Labs → Library** searches folders of images by the prompts and settings saved in them. Use it to find old renders, sort the good from the bad, and group images into projects.

Your image files are never changed, and the app never deletes them. Marks, tags and projects are kept in the Library's own records.

## Getting started

1. Press **Add folder…** and choose a folder of images. Folders inside it are included.
2. Wait for the scan. If you stop it or unplug the drive, scan again and it picks up where it left off.
3. Type in the search box. Results must contain every word you type, in any order.
4. Click an image to see its prompt and settings on the right.

The Library reads the settings that Draw Things, A1111 / Forge and ComfyUI save in PNG files, and the `.json` files that come with a Google Takeout export. Images without either still appear, marked "no metadata".

After adding images to a folder, select it and press **Scan for changes**. **Remove** takes a folder out of the Library and leaves its images alone.

When a drive isn't connected, you can still search, mark and tag its images. You'll see a small saved preview if the image has been shown before.

## Finding images

The search box covers prompts, models, LoRAs and file names. **Filters** in the sidebar narrow it further, by model, LoRA, size, mark, NSFW tag or date.

**Has a copy elsewhere** lists images whose prompt, seed, model, size and settings match another image. It leaves out one of each group, so marking everything it lists still keeps a copy.

## Looking at images

Double-click an image, or press **Space**, to view it large. Pinch to zoom, drag to move around, and double-click to reset. The arrow keys move between images, and **Esc** goes back to the grid.

From the panel on the right:

- **Load into Generate** puts the image on the canvas and its settings in Generate.
- **Add to Project** and the moodboard button send it elsewhere in the app.
- The folder button shows the file in Finder, and the palette button picks out its colours.

## Selecting several

- **⌘-click** adds or removes one image.
- **Shift-click** selects a range.
- **⌘A** selects everything loaded so far. Scroll down to load more.

Marks, tags and the buttons on the right then apply to all of them. To act on everything a search finds, loaded or not, use the **Mark all**, **Tag all** and **Add all** choices that appear under the filters.

## Keep, delete and cull

- **X** marks to delete.
- **P** marks to keep.
- **U** clears the mark.

With one image selected, marking it moves on to the next. A mark is only a note until you cull:

1. Press **Move … marked to Cull…** in the sidebar. The images move into a **Tanque Cull** folder inside their Library folder.
2. If you change your mind, press **Restore** to put them back.
3. When you're sure, delete the Cull folder in Finder. No space is freed until you do.

## Projects

A **project** holds the images you add to it. An image can be in several, and deleting a project leaves its images alone.

A **smart project** is a saved search that keeps itself up to date. Set the search and filters, then press the filter button beside **New project…**.

**Copy all to folder…**, above an open project, copies its images somewhere else. Hidden NSFW images are left out.

## NSFW tags

- **N** tags NSFW.
- **M** tags Maybe NSFW.
- **S** tags Safe.

Press the filled tag button again to clear a tag, or **Undo tag** above the grid to take back the last change. A tag covers only the image you gave it to, not its copies.

Images tagged **NSFW** or **Maybe NSFW** are hidden across the Library. The eye button above the grid shows or hides them and says how many are hidden. Images that haven't been checked always show.

**NSFW** and **Maybe NSFW** have a label on the image. **Safe** only has one while you're filtering by NSFW tag.

### Check prompts

**Check prompts…**, under the **NSFW tag** filter, sorts the whole Library by reading each saved prompt. It never looks at the pictures.

1. Choose a model and press **Check with model**. Prompts with a telling word, such as "nude" or "bikini", are sorted without it.
2. You can close the window while it runs. A large Library can take hours, and **Pause** keeps what's done.
3. Look through the samples for each group. **Shuffle** shows others, and pointing at one shows its prompt.
4. Press **Tag images…** to tag everything that's been sorted. Pause the check first if it's still running.

The samples are only for judging the results. To tag images one at a time, use the grid or the large view.

- **It only ever tags Safe or Maybe NSFW.** Only you can tag an image NSFW.
- **Your own tags are never changed.**
- **Unclear** images are left unchecked, as are images with no prompt.
- **Remove automatic tags…** takes its tags off again and keeps the results.
- **New images** aren't tagged by themselves. Scan, then check and tag again; only new prompts are read.

The check uses the LLM server chosen in Assist, and only one on this Mac or your own network, so your prompts aren't sent to a cloud service.

A prompt doesn't always match its picture, so expect some mistakes in both directions.

### If the results look wrong

Some mistakes are normal, so press **Shuffle** a few times before deciding. If only a few are wrong, tag the images anyway and correct those by hand.

If a group is often wrong, try another model on it:

1. Open the group and choose another model at the top of the window.
2. Press **Try on these 18**. Each sample shows what that model would answer, such as "Maybe → Safe". Nothing is saved.
3. Shuffle and try again, or try a different model, until you find one you trust.
4. Press **Check whole group again…** to have that model read every prompt in the group. This can take hours, and you can pause it.
5. Look at the samples again, then press **Tag images…**.

**Maybe, by word** was sorted by a single word, so for that group the model you used before is worth trying too. It will read the whole prompt this time.

If one subject or style is always wrong, search for it in the grid and use **Tag all** to set it yourself. If you've already tagged the images and don't like the result, **Remove automatic tags…** undoes it.

## If something looks wrong

- **Images are missing** — look at the eye button's count. They may be hidden by a tag.
- **"Offline" beside a folder** — connect its drive.
- **No model to choose in Check prompts** — start your LLM server, or choose another in Assist.
- **The check pauses by itself** — the server stopped answering, perhaps because that Mac went to sleep. Wake it, then press **Check with model** to carry on.

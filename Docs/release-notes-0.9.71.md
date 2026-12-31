# Tanque Studio 0.9.71

**A bigger, tidier Library: view images large, tag and hide NSFW, and sort by prompt.**

If you're on 0.9.54 or later, **Tanque Studio → Check for Updates…** finds this version. On 0.9.53
or earlier, download it from the releases page.

## Before you update

If you're coming from 0.9.68 or earlier, the first launch upgrades your gallery, after copying it to
`Application Support/TanqueStudio/StoreBackups` inside the app's container. **Don't open the gallery
in 0.9.68 or earlier afterwards.** Updating from 0.9.69 or 0.9.70 changes nothing in its format.

## Library (Labs)

- **View images large.** Double-click an image, or press Space. Zoom, move through images with the
  arrow keys, and mark or tag as you go. Esc takes you back to where you were.
- **NSFW tags.** Tag images **NSFW**, **Maybe** or **Safe** with N, M and S, with the buttons, or by
  right-clicking. The eye button above the grid hides or shows everything tagged NSFW or Maybe.
  Hiding is on to begin with; images you haven't tagged always show.
- **Clearer tiles.** Images marked to keep have a green edge and images marked to delete a red one,
  and a strip along the bottom names the mark and the tag.
- **Marking through a filter** no longer skips images as more load.

### Check prompts for NSFW

**Check prompts…** sorts your whole Library into Safe and Maybe by reading the prompts saved with
your images.

- It uses a word list, then the LLM server you've chosen in Assist. It only uses a server on your
  Mac or your own network, so your prompts aren't sent to a cloud service.
- **Nothing is tagged until you press Tag images…**, and **Remove automatic tags…** takes it all
  back. It never tags an image NSFW, and never changes a tag you set yourself.
- Look through samples of each group first. **Try on these 18** shows what another model would say,
  and **Check whole group again…** redoes a group with it.
- It runs in the background, and you can pause it. A large Library can take hours: in ours,
  the model read about 17,500 prompts in roughly six hours.
- It knows that Google Takeout joins the negative prompt onto the prompt, and leaves it out.

## Help

- New topics for the **Library** and the **Render Queue**.

## Project Browser

- Folders show where they are, with **Copy Path** and **Show in Finder**. The projects column can be
  made wider.
- Two folders with the same name no longer list each other's projects.

## Credits and licences

- Third-party credits are corrected and more complete, including wetcircuit's StoryFlow and XL Magic,
  and a missing licence notice for fpzip is in.
- Two pieces of code that had been ported from GPL-3.0 projects, recipe matching and the reading of
  prompts from old Draw Things projects, have been rewritten from scratch.

## Known issues

- **Check prompts** reads prompts, not pictures, so an image that came out differently from its
  prompt can be sorted wrongly. How often it's right hasn't been measured yet. Images with no prompt
  are left unchecked.
- An NSFW tag covers one image, not its copies.
- Video clips can't be compared.
- Panels marked *re-render* can't be rendered from the page yet.
- A page image with several panels in it isn't split up for you. Help has two ways to use one.

## Checked before release

- Test suite: 1248 passed, 14 skipped (live-server tests), 0 failures.
- **In the app, on a Library of about 182,600 images:** the large view, tagging and hiding, a full
  prompt check with pausing and resuming, tagging from its results and removing those tags, and
  trying a model on the samples.
- The rewritten code gave the same results as the old on 150,000 generated cases for each piece.
- **Not checked:**
  - Redoing a whole group was opened in the app but not run. It has a test.
  - The large view on an image whose drive is disconnected.
  - A render with this version. The code that sends renders to Draw Things hasn't changed.
  - Intel Macs and macOS 14.

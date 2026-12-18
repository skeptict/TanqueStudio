# Tanque Studio 0.9.63

**Full-size exports from Draw Things projects.** Until now, the Project Browser's image export
saved the small preview that Draw Things keeps for its own browser. For a large render, that
preview is often a quarter of the real width. Exports can now be full-size PNGs, decoded from
the image itself. You can also now export several whole projects at once.

If you're on 0.9.54 or later, **Tanque Studio → Check for Updates…** finds this version. On 0.9.53
or earlier, download it from the releases page.

## Full-size PNG export

- Every image export in the Project Browser now asks **Save images as:**
  - **JPEG, stored preview:** the previous behaviour.
  - **PNG, full size:** the new option.
- This applies to Export All, Export Selected, Export Series and Export This Frame. The choice is
  remembered.
- PNGs are decoded from the image data in the project and carry Draw Things–compatible
  generation metadata.
- If a generation has no full-size data, its export falls back to the stored preview. The summary
  says how many did.
- Movie export is unchanged and still builds from the previews.

## Multi-project export

- **Selecting projects:**
  - ⌘-click picks several projects.
  - ⇧-click picks a range.
  - ⌘A picks them all.
  - **Export…** is in the Projects header and in each project's right-click menu.
- **What you get:** each project is written as a clean, compacted copy into a new
  `DT-export-YYYY-MM-DD` folder inside the folder you choose. Your original projects are never
  changed.
- **How it works:**
  - Every copy is integrity-checked.
  - A name that's already taken gets " (2)", " (3)" and so on.
  - If Draw Things is running, a note suggests quitting it first, but you can carry on.
- **When it finishes,** a summary lists each project's original and exported size and whether it
  copied cleanly, with a Show in Finder button.

## Checked before release

- Test suite: 733 passed, 8 skipped, 0 failures.
- **Checked in the app, PNG export:**
  - Export All from a 3.4 GB project wrote 144 PNGs in about 100 seconds. 13 of them came out
    4096 to 6912 pixels wide, where the JPEG export gave 1024.
  - They match Draw Things' own previews in colour and aspect.
  - Export Selected and Export Series were also tried.
- **Checked in the app, multi-project export:** selecting projects, exporting them, and the
  summary.
- **Not checked:** two older projects in testing showed 0 images in the browser even though they
  hold generations. This happened before this release too and is unrelated, but if you see it,
  please open an issue.

# Tanque Studio 0.9.55

**A small release, and the first one Tanque Studio can install for you.** If you're on 0.9.54,
choose **Tanque Studio → Check for Updates…** and it finds this version, shows these notes, and
installs and relaunches. This release is mostly here to try that out on real machines.

## Updating from 0.9.54

This is the first update delivered from GitHub rather than a local test feed. On 0.9.54, **Check
for Updates…** should now offer 0.9.55 instead of saying you're up to date. Automatic checks find
it too, within about a day, if you turned them on.

On 0.9.53 or earlier, download this version from the releases page as usual.

If an update fails or asks for something unexpected, please open an issue with your Mac's model,
its macOS version, and whether your account is an administrator.

## Cast & Staging: Save Source keeps your formatting

**Save Source** used to rewrite both `bible.json` and `configs.json` every time, which flattened
the hand formatting of a file you hadn't touched: blank lines between blocks went, and inline
objects were expanded. Now a file whose content hasn't changed is left exactly as it was. Edit
only the cast, and `configs.json` keeps every blank line.

A file you did change is still rewritten in the standard layout. Keeping your formatting inside an
edited file is still on the roadmap.

## Notes

- A watchdog test that could fail when the whole suite ran at once now has room to spare. It
  tests the same thing: a render that keeps reporting progress isn't killed for taking long.
- Release zips no longer carry macOS's hidden `._` metadata files. Some unzip tools left those
  inside the app, where they broke its signature and Gatekeeper refused to open it. 0.9.54's zip
  was replaced the same day; this is the fix in the release script itself.

Test suite: 630 passed, 8 skipped, 0 failures.

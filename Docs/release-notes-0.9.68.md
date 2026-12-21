# Tanque Studio 0.9.68

**A Dashboard that opens every Labs tool, and Film Finish keeps your work.** Each Labs tool now
has its own panel on the Dashboard, and Film Finish no longer forgets your image when you look
somewhere else.

If you're on 0.9.54 or later, **Tanque Studio → Check for Updates…** finds this version. On 0.9.53
or earlier, download it from the releases page.

## Dashboard

- **A Labs section** with a panel for each Labs tool — StoryFlow, Cast & Staging, Story Studio,
  Render Queue, Library, Writing Desk, Ledger and Film Finish — each opening its own tab. (On
  macOS 14, Writing Desk is left out, as its tab is.)
- **Palettes** joins Project Browser and Style Browser under Features.
- **Quick Start's four preset panels are gone**, and so is the small Labs card at the bottom of
  the page, whose rows didn't open their own tabs.

## Fixes

- **Film Finish keeps its image, settings and LUT** when you switch Labs tabs or go to another
  section and come back. Quitting the app still clears them. This was a known issue in 0.9.67.

## Known issues

- Talk's toast counts a prompt change as one of the "settings" it replaced.
- Text copied out of the change list can carry invisible zero-width spaces after the underscores in
  long LoRA names. Paste into a plain-text editor to strip them.

## Checked before release

- Test suite: 1098 run, 14 skipped (live-server tests), 0 failures. Third-party notices unchanged.
- **Dashboard, in the app:** the Features and Labs panels, and each Labs panel opening its tab.
- **Film Finish, in the app:** an image, slider changes and a LUT surviving a switch of Labs tab
  and of section.
- **Not checked:**
  - The Dashboard on macOS 14 (seven Labs panels).
  - VoiceOver on the new Labs panels. They are the same buttons as the Features panels.

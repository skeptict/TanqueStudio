# Tanque Studio 0.9.54

**Tanque Studio can now update itself, and the Style Browser is yours to edit.** When a newer
release is out, the app shows you its release notes and offers to download, install and
relaunch. The Style Browser moves out of Labs into the main navigation and lets you add, edit
and hide styles, and you can flip through them with the arrow keys. Assist keeps running when
you leave Generate.

## In-app updates

- **Tanque Studio → Check for Updates…**, right under About, checks now.
- **Automatic checks** run in the background about once a day. The app asks for your permission
  the second time you open it, and checks nothing before you answer.
- **Settings → Updates** turns automatic checks on or off, and can let updates download and
  install on their own. **Check Now** and the last check time are there too.
- The update window shows the new version and its notes, with **Install Update**, **Remind Me
  Later** and **Skip This Version**.

Updates come from this project's GitHub releases. Each one is signed, and the app refuses one
whose signature doesn't match.

**Installing doesn't ask for your password** on an administrator account. On an account that
isn't an administrator, an app in `/Applications` needs an administrator's OK to update, the
same as any app there.

**Update by hand this one time.** Versions 0.9.53 and earlier can't update themselves, so
download 0.9.54 from the releases page as usual. From 0.9.54 on, the app finds newer releases
itself. 0.9.54 has nothing newer to find until 0.9.55 is out, so until then Check for Updates
reports that you're up to date.

**Verified** with two notarized test builds on a local feed: the newer one was found, its notes
shown, and it downloaded, installed and relaunched with a valid signature, without a password
prompt on an administrator account. **Not yet tried:** updating from GitHub itself (that first
happens when 0.9.55 is out), and updating on an account that isn't an administrator.

## Style Browser: a main section

The Style Browser is now in the top bar beside Generate and Project Browser, instead of under
Labs. It has its own breadcrumb, Dashboard tile and Help topic. A batch keeps rendering while you
work elsewhere, with a dot beside **Style Browser** while it renders or sits paused.

## Style Browser: your own styles

- **Add a style** with a name, a category and a style paragraph. **Edit** any style, including
  the bundled ones. **Hide** bundled styles you don't use, and **delete** your own.
- **Revert to original** undoes your edits to one bundled style. **Restore default styles**
  undoes them all, after telling you how many styles it will change.
- **MINE**, **EDITED** and **HIDDEN** badges, and an **All / Mine / Hidden** filter. A card tells
  you when its style paragraph has changed since it was rendered.
- Your changes are kept in their own file, `StyleBrowser/user-styles.json`, so the bundled style
  library is never modified. Your existing rendered sets and collections keep working.

## Style Browser: arrow keys

- In the grid, the **arrow keys** move a highlight, and **Return** or **Space** opens the style.
- In the preview, **←** and **→** (or the small **‹ ›** buttons) page through the styles in the
  grid's order and filters, stopping at the ends. **Esc** closes it and leaves the highlight on
  the last style you looked at.
- Text fields keep their arrow keys. **Tab** hands the keys back to the grid.

## Assist keeps running

Leaving Generate, or collapsing the Assist section, used to cancel a running Assist operation.
Now it keeps going, and its result or error is waiting when you come back. A **Stop** button
appears while it runs, and a dot beside **Generate** in the top bar shows that it's running.

**Verified in the app** against Splash and Draw Things: an Assist run surviving a trip away from
Generate, and Stop; a style of your own rendering end to end; edit, revert, hide, unhide and
restore defaults; existing sets and favourites still matching; the arrow keys at 4, 5 and 7
columns, the preview stopping at both ends, and the search field keeping its arrow keys.

## Notes

Test suite: 629 passed, 8 skipped, 0 failures. New tests cover Assist's background controller, the user-style
overlay (including that the bundled library is never written), arrow-key movement in the grid,
and the Style Browser's place in the screen-transition order.

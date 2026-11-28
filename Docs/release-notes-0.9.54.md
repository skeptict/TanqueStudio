# Tanque Studio 0.9.54

**Tanque Studio can now update itself.** When a newer release is out, the app shows you its
release notes and offers to download, install and relaunch.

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

**Installing asks for your Mac password or Touch ID.** macOS protects an app's files once it has
been opened, so the updater needs an administrator's OK to replace them. On an account that
isn't an administrator, download new versions by hand.

**Update by hand this one time.** Versions 0.9.53 and earlier can't update themselves, so
download 0.9.54 from the releases page as usual. From 0.9.54 on, the app finds newer releases
itself. 0.9.54 has nothing newer to find until 0.9.55 is out, so until then Check for Updates
reports that you're up to date.

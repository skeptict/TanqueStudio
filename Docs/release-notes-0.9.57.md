# Tanque Studio 0.9.57

**Switch Draw Things servers in one click.** Save each server you use (its host, port and shared
secret) as a named preset. Then switch between them from the connection status in the top bar,
with no need to retype anything in Settings.

If you're on 0.9.54 or later, **Tanque Studio → Check for Updates…** finds this version. On 0.9.53
or earlier, download it from the releases page.

## Server presets

- **Save a preset:** in **Settings → Server Presets**, type a name and click **Save as Preset**.
  It stores the connection currently filled in above it. Saving under an existing name updates
  that preset instead of adding a second one.
- **Switch from the top bar:** click the connection status (*connected · M4*) to see your presets,
  with a checkmark on the active one. **Edit Server Presets…** at the bottom opens Settings.
- **Switch from Settings:** click **Use** on a preset. The active preset shows **Reconnect**
  instead, which reloads it.
- **The model list follows the server.** Switching clears Generate's models and LoRAs and loads
  them from the new server, so you can't accidentally pick a model the new server doesn't have.
- **Rename a preset** by editing its name in place. The trash button deletes it.
- A preset counts as active when the connection fields match it exactly. If you edit a field by
  hand, no preset is checked until you save it as one.

A typical setup is one preset for Draw Things on this Mac (`localhost`, e.g. with Bridge Mode for
DT+ cloud) and one for another Mac by name, e.g. a Tailscale MagicDNS name like
`my-macbook-pro`, which stays the same when that Mac's LAN address changes.

**Checked before release:** two presets, one for a DT+ bridge on `localhost` and one for a
second Mac reached over Tailscale. Switching swapped the model list both ways, and a render
right after each switch completed on the server that had just been picked. Presets survive
relaunch.
**Not tested by hand:** choosing a server from the top-bar menu right before a render. It calls
the same code as **Use** in Settings, which was tested.

Test suite: 642 passed, 8 skipped, 0 failures.

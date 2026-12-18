# Tanque Studio 0.9.58

**LLM Assist presets, and the app now tells you whether a server answers.** Save each LLM
endpoint you use as a named preset and switch from the MODEL row. When you switch a Draw Things
or LLM server, you see right away whether it's reachable. The Render Queue gets a proper
prompt editor, a base negative prompt, and a line showing how the job count adds up.

If you're on 0.9.54 or later, **Tanque Studio → Check for Updates…** finds this version. On 0.9.53
or earlier, download it from the releases page.

## LLM Assist presets

- **Save a preset:** in **Settings → LLM Presets** (under the LLM Assist card), click **Save as
  Preset**. It stores the provider, base URL, API key and selected model. Saving under an
  existing name updates that preset.
- **Switch from the MODEL row:** once a preset exists, a small menu (*M4 Ollama ▾*) appears in
  the MODEL row that Assist and Compose share, with a checkmark on the active preset. Or click
  **Use** in Settings.
- **Choosing another model doesn't uncheck the preset.** A preset counts as active when the
  provider, URL and key match; applying one does set its model.
- These are separate from the Draw Things server presets in 0.9.57, so you don't have to save
  every pairing of render server and LLM.

## Is the server there?

- **Draw Things:** while the app checks a server, the top-bar status reads **checking…** instead
  of *offline*. After switching servers a short message says **Connected to M4** or **Couldn't
  reach M4 at host:port — is Draw Things running with its gRPC server on?**
- **LLM Assist:** a dot next to the preset name in the MODEL row is grey while checking, green
  when the server answers, red when it doesn't.
- **A dead LLM server is reported in about 10 seconds**, not a minute or more. The model-list
  request now gives up after 10 s.

## Render Queue

- **The base prompt box is multi-line.** Drag its bottom edge to make it taller.
- **Base negative prompt:** a new box under the prompt. Empty keeps the base config's own
  negative prompt; filled in, it replaces it. A Negative Prompt axis still overrides both.
- **Both boxes remember the height you dragged them to**, across relaunches.
- **Job breakdown:** with two or more axes, a line above **Expand** shows how the count adds up,
  e.g. *Prompt 3 × Steps 2 = 6 jobs*. Paired axes count as one factor:
  *Seed 2 × (Source Image ⇄ Prompt) 3 = 6 jobs*.

**Checked before release, in the app:** LLM presets save, switch and uncheck on hand edits; the
LLM dot went red for an unreachable server (in about 10 s) and green for a live one; switching
Draw Things servers showed *checking…* then *Connected to …*; the Render Queue boxes resize,
keep their height after a relaunch, and the breakdown matched the Expand count.
**Not tested by hand:** the Draw Things *Couldn't reach* message (no unreachable Draw Things
server was available to switch to), and picking an LLM preset from the MODEL-row menu with a
real click (it calls the same code as **Use** in Settings, which was tested).

Test suite: 657 passed, 8 skipped, 0 failures.

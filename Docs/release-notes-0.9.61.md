# Tanque Studio 0.9.61

**Assist comes to the Writing Desk.** In Labs → Writing Desk, Assist can now rewrite what you've
typed into an image prompt, either from a brass console on the desk or from a side panel. This
release also brings Generate's configs to the Render Queue, a choice of band direction when
sending a palette, full names on hover for cut-off models and LoRAs, and a top bar that zooms
the window on double-click.

If you're on 0.9.54 or later, **Tanque Studio → Check for Updates…** finds this version. On 0.9.53
or earlier, download it from the releases page.

## Writing Desk: Assist

- **Two ways to use it**, switched from the new Assist row or the **Settings** popover:
  - **On the machine:** pick an operation and press Run (or ⌘Return). The answer types itself
    onto the sheet as a new paragraph.
  - **Side panel:** operation, editable input, Run/Stop, the result, then Print on the sheet,
    Save or Send.
- **The console** sits beside the machine, and every part of it is clickable:
  - **Lever:** runs Assist (pull again to stop). It stays down, and the pilot lamp brightens,
    while Assist works.
  - **Dial:** turns to the next operation, named on the plate below it.
  - **SAVE / GEN / STYLE breakers:** save the prompt as a .txt in a folder you choose, put it in
    Generate's prompt, or start a new Style Browser set with it as the subject.
- **Focus** zooms in close enough to read the screen with the console still in frame.
- **Settings:** the mode, what Assist reads (the last paragraph or the whole sheet), the prompts
  folder, and the LLM model (shared with Generate's Assist). Text-only operations.

## Render Queue

- **Use a saved config…** now offers Generate's configs as well as StoryFlow's:
  - **Current Generate settings**, so you can tune a look in Generate and then queue it.
  - **Your Draw Things configs** from the `custom_configs.json` picked in Generate's Saved Configs.
  - The 49 bundled **Draw Things presets**.
- Draw Things configs are copied in whole, including fields Generate doesn't show. It's a
  one-time copy: later edits to the source don't change a queue already set up. Story Studio
  gets the same menu.

## Palettes

- **Send to → Generate Moodboard** and **Generate img2img Source** let you choose **Bands Across**
  (side by side) or **Bands Stacked** (one above the other). Before, the bands always ran along
  the canvas's long edge, so a portrait canvas always got stacked bands. The layout steers an
  img2img render, so it's your choice now.

## Smaller things

- **Full names on hover:** applied LoRA rows in Generate's drawer, the Library's filter buttons
  and the Render Queue's job summaries show the whole name when it's cut off. Tooltips appear
  after half a second.
- **Double-click the top bar** to zoom the window, following System Settings → Desktop & Dock →
  "Double-click a window's title bar to". Dragging the bar still moves the window.

## Checked before release

- Test suite: 719 passed, 8 skipped, 0 failures.
- Checked in the app:
  - **Writing Desk:** an answer from Ollama on another Mac typed itself onto the sheet when the
    lever was pulled; the lamp, lever and Run button reset afterwards. Also checked: the dial,
    hover descriptions, Focus framing, the side panel and Send to Style Browser.
  - **Render Queue:** the config menu opened with all its sections.
  - **Palettes:** both band layouts as the img2img source.
  - **Top bar:** double-click zoom.
- **Not checked in the app:**
  - **Writing Desk:** Save prompt and its folder picker, Send to Generate, and clicking the
    SAVE/GEN/STYLE breakers.
  - **Render Queue:** picking an item from the config menu (tests cover it).
  - **Palettes:** the Moodboard band choice.
  - **Hover names:** tooltips with a real mouse.
  - **Top bar:** the Minimize and Do Nothing double-click settings.

  If any of these misbehave, please open an issue.

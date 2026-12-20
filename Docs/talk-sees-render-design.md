# Talk sees the render — design

**Status:** draft for Ned's approval · 2026-12-20 · branch `feature/talk-sees-render`

Talk to the studio (0.9.66) proposes settings changes from words alone. It has never seen the
picture, so "less busy", "fix the hands" or "too dark" are guesses about an image it can't see.
This pass lets Talk send the image on the canvas along with the words, so the proposal answers
what is actually there.

## What already exists

Nothing new is needed below the bar:

- `LLMService.runOperation(images:)` sends OpenAI-style `image_url` content parts (Assist's
  describe-an-image, `c59a471`).
- `LLMImageEncoder` scales an image down to 1024 px on its longest edge and encodes it as an
  80 % JPEG `data:` URI.
- A text-only model answering 400 to an image becomes `LLMError.modelRejectedImage(model)`.
- Measured earlier on Ned's M4: `qwen3-vl` answers an image in about 10–18 s.

## Decisions

### 1. Opt-in, per ask: an eye toggle in the bar

- **The toggle:** an eye button sits at the left of the field, labelled *Look at the canvas*.
  - On, the next ask sends the canvas image.
  - Off, Talk behaves exactly as today.
- **The chip:** when it's on, a small thumbnail of what will be sent shows beside it, so there's
  no doubt which image goes.
- **Default:** off. The toggle remembers its state for the session only: no new UserDefaults key.
- **Why opt-in:**
  - An image costs time: 10–18 s to read one, and a thinking vision model took 91.5 s in all.
  - Many presets are text-only.
  - Some local vision models refuse adult content or describe it badly, so sending a render
    should be a choice, never a surprise.
- **Chips:** a fifth chip, *improve this?*, turns the toggle on and asks "what would improve this?". It shows only when there is an image.
- **Rejected alternative:** guessing from the words ("hands", "this", "busy") when to send the
  image. It's invisible, so the user can't tell why one ask took 15 s and the next took 3.

### 2. Which image: what the canvas shows

- **Source:** the image the Focus Room canvas is displaying in View mode: the selected render, or
  the current one. That is the one the bar floats over.
- **No image:** if the canvas is empty, the toggle is disabled, with the tooltip *Nothing on the
  canvas to look at*.
- **Video:** for a video, Talk sends the frame on screen, and the chip says *frame N*.
- **Not sent:** the moodboard, or several images. A pass later, if wanted.

### 3. What the model is told

- **System prompt:** gains one paragraph when an image is attached. The image is the latest
  render, made with the settings and prompt listed. Use it to judge what the user's words mean
  for this picture. Still answer only with setting changes in the same JSON, and don't
  describe the image back.
- **The note:** the model's `note` field already exists. The card shows it unchanged, and it
  will naturally say things like "the background is cluttered, so lower guidance and simplify
  the prompt".
- **The card:** shows the thumbnail with *Looked at the render* when the server confirms the
  model reads images, and *Sent the render with this ask* when it can't say (see §4).

### 4. When the model can't take images

- **The clash:** Talk already retries once without `response_format` when a server answers 400.
  With an image attached, `LLMService` reports that 400 as `modelRejectedImage`, so the two
  causes look the same.
- **Order:**
  1. Ask with image + JSON mode.
  2. On a 400 or `modelRejectedImage`, if JSON mode was on, ask again with the image and
     without JSON mode.
  3. Still rejected → it's the image.
- **What the user sees:** the failure card reads *{model} can't look at images. Ask without the
  image, or pick a vision model (qwen3-vl, gemma3, llava) in Settings.* It has two buttons:
  - **Ask without the image** (re-runs the same words, toggle off)
  - **Settings…**
- **Knowing ahead of time:** Ollama reports each model's capabilities (`POST /api/show`,
  `"vision"` among them), so Talk asks once per model, on the preset's own server, and remembers.
  - **No vision:** the eye is disabled with *"{model} can't see images"* and a pointer to
    Settings, the *improve this?* chip is hidden, and no image is sent.
  - **Vision:** the card says *Looked at the render*.
  - **Unknown** (any other server, or no answer): the eye works as before, and the card says
    *Sent the render with this ask*, because Talk can't confirm the model looked.
- **Correction, same day:** a draft of this section said a text-only model (`bonsai-2`) took the
  image silently and answered as if it had looked. It hadn't been text-only: Ollama lists
  `bonsai-2` with `vision`, and it answered "red" about a red-disc test image. No real case of a
  model silently ignoring an image has been seen.

### 5. What doesn't change

- **Endpoint:** the preset's own, and no new network destinations. The capability check goes to
  the same Ollama server, at `/api/show`.
- **Logging:** nothing about the image or prompt goes to os_log (RequestLogger's rule).
- **Timeout:** 180 s, unchanged. Measured: qwen3-vl took 91.5 s with an image, mostly thinking
  (its text-only asks took 60–90 s too).
- **The rest of Talk:** apply, Render, Undo and amber marks behave as today.

## Out of scope for this pass

- Comparing two renders ("make it more like the second one").
- Moodboard or reference images as input.
- Model and LoRA swaps (still Talk's own follow-up).

## Tests

- **Request content:** the request carries the image only when the toggle is on.
- **Retry order:** JSON-mode 400 with an image retries once, keeping the image; a second
  rejection becomes the *can't look at images* failure.
- **Ask without the image:** re-sends the same words with no image.
- **System prompt:** the image paragraph appears only with an image.
- **Live test:** gated by `TS_LIVE_LLM=1`, against `qwen3-vl`. "less busy" with a cluttered
  render returns a parseable proposal.

## Checked by eye before commit

- The toggle and chip in the bar, in the light Dashboard shell.
- One real ask with `qwen3-vl`.
- The text-only failure card with Ned's Local Code preset.
- VoiceOver labels on the toggle and the chip.

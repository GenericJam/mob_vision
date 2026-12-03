defmodule MobVision do
  @moduledoc """
  On-device text recognition (OCR) — a Mob plugin.

  Recognizes text in a still image file (a photo you captured with `mob_camera`
  or picked with `mob_photos`, or any local image). Runs entirely on device —
  **no network, no camera session, and no runtime permission** (it reads a file
  the app already has).

  Call `recognize_text/3`; the result arrives at `handle_info`:

      handle_info({:vision, :text, text}, socket)      # text :: String.t()
      handle_info({:vision, :words, words}, socket)    # only with words: true
      handle_info({:vision, :lines, lines}, socket)    # only with lines: true
      handle_info({:vision, :error, reason}, socket)   # reason :: String.t()

  - `text` — the full recognized text, lines joined by `"\\n"` in reading order
    (`""` when the image contains no detectable text). Always delivered first.
  - `words` / `lines` — `[%{text: String.t(), box: box, confidence: float}]`
    in reading order, delivered after `text` when asked for. A word is a
    whitespace-separated run of a recognized line.
    `box` is `%{x: float, y: float, w: float, h: float}`, normalized to `0..1`
    relative to the image **as displayed** (EXIF orientation applied), origin
    top-left. `confidence` is `0.0..1.0`; on iOS Vision scores whole lines, so
    each word carries its line's confidence.
  - `reason` (on `:error`) — a short reason string, e.g. `"no_image"` when the
    path is missing/unreadable, or the platform recognizer's error message.

  | Platform | Recognizer | Words / lines |
  |--|--|--|
  | iOS | `Vision` (`VNRecognizeTextRequest`, accurate) | `VNRecognizedText.boundingBox(for:)` per word, observation box per line |
  | Android | ML Kit `text-recognition` (bundled Latin model) | `Text.Element` / `Text.Line` bounding boxes and confidences |
  | Host (`mix test`) | none: answers `{:vision, :error, "unsupported"}` | — |

  For host tests, `config :mob_vision, backend: MobVision.Fake` answers with
  the device's messages; set what a path reads with `MobVision.Fake.put_words/2`.

  Built to grow: face and pose detection are planned on the same Vision / ML Kit
  seam under `MobVision`.
  """

  @doc """
  Recognize text in the image at `path` (a local file: JPEG / PNG / HEIC).

  Returns the socket unchanged (fire-and-forget); the result is delivered
  asynchronously as `{:vision, :text, text}` (`text` is the recognized text,
  a `String.t()`, lines joined with newlines) or `{:vision, :error, reason}`.

  Options:
    - `languages: [String.t()]` — BCP-47 language codes (e.g. `["en", "fr"]`).
      iOS recognizes in these languages, in priority order; a bare code such as
      `"fr"` selects the first regional variant Vision supports (`"fr-FR"`),
      and codes Vision does not support are dropped. Omit for Vision's default
      (English). ML Kit's Latin recognizer reads English, French and the other
      Latin-script languages without a hint and ignores this option.
    - `words: true` — also deliver `{:vision, :words, words}` (see the module
      doc), after `{:vision, :text, _}`.
    - `lines: true` — also deliver `{:vision, :lines, lines}`, after the words.
  """
  @spec recognize_text(Mob.Socket.t(), Path.t(), keyword()) :: Mob.Socket.t()
  def recognize_text(socket, path, opts \\ []) when is_binary(path) do
    MobVision.Backend.impl().recognize_text(path, opts)
    socket
  end

  @doc false
  # The JSON request the NIF expects — extracted so the option normalization is
  # unit-testable without a loaded NIF. Returns a binary JSON document with the
  # image path, the (stringified) language codes and which box levels to send.
  @spec encode_request(Path.t(), keyword()) :: binary()
  def encode_request(path, opts) do
    langs = opts |> Keyword.get(:languages, []) |> Enum.map(&to_string/1)

    IO.iodata_to_binary(
      :json.encode(%{
        "path" => path,
        "languages" => langs,
        "words" => Keyword.get(opts, :words, false) == true,
        "lines" => Keyword.get(opts, :lines, false) == true
      })
    )
  end
end

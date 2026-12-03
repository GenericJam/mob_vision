# mob_vision

On-device **OCR / text recognition** for apps built with [Mob](https://hexdocs.pm/mob).
Recognizes text in a still image file — a photo captured with `mob_camera`,
picked with `mob_photos`, or any local image. Runs entirely on device: no
network, no camera session, and **no runtime permission** (it reads a file the
app already has).

iOS: the `Vision` framework (`VNRecognizeTextRequest`). Android: ML Kit
`text-recognition` (the bundled Latin recognizer — no Play Services download).

Built to grow: face and pose detection are planned on the same Vision / ML Kit
seam under `MobVision`.

## Installation

```elixir
# mix.exs
{:mob_vision, "~> 0.2"}

# mob.exs
config :mob, :plugins, [:mob_vision]
```

## Usage

```elixir
def handle_event("scan_receipt", %{"path" => path}, socket) do
  {:noreply, MobVision.recognize_text(socket, path)}
end

def handle_info({:vision, :text, text}, socket) do
  # `text` is the full recognized text (blocks joined by "\n", "" if none)
  {:noreply, Mob.Socket.assign(socket, :ocr, text)}
end

def handle_info({:vision, :error, reason}, socket) do
  # reason :: String.t() — e.g. "no_image" when the path is unreadable
  {:noreply, socket}
end
```

`recognize_text/3` returns the socket unchanged (fire-and-forget); the result
arrives asynchronously.

Options:

- `languages: [String.t()]` — BCP-47 codes in priority order (e.g.
  `["en", "fr"]`). iOS recognizes in those languages (a bare `"fr"` picks
  Vision's `"fr-FR"`; unsupported codes are dropped); ML Kit's Latin
  recognizer reads English, French and other Latin-script text without a hint.
- `words: true` — also deliver `{:vision, :words, words}` after the text.
- `lines: true` — also deliver `{:vision, :lines, lines}` after the words.

Words and lines are `[%{text: String.t(), box: %{x:, y:, w:, h:}, confidence: float}]`
in reading order. Boxes are normalized to `0..1` relative to the image as
displayed (EXIF orientation applied), origin top-left:

```elixir
def handle_event("index_page", %{"path" => path}, socket) do
  {:noreply, MobVision.recognize_text(socket, path, words: true, languages: ["en", "fr"])}
end

def handle_info({:vision, :words, words}, socket) do
  # [%{text: "Invoice", box: %{x: 0.12, y: 0.08, w: 0.2, h: 0.03}, confidence: 0.98}, ...]
  {:noreply, Mob.Socket.assign(socket, :words, words)}
end
```

On iOS, Vision scores whole lines, so each word carries its line's confidence.

## Limits

- The default recognizer targets **Latin** scripts. Non-Latin scripts
  (Chinese/Japanese/Korean/Devanagari) need additional ML Kit models / Vision
  language config — a follow-up.
- A live-camera "read text through the viewfinder" mode is planned separately
  (it will need `mob_camera` for the `:camera` permission).

## Development

```bash
mix setup        # deps.get + activate the .githooks pre-push gate
mix test         # manifest + NIF-stub agreement (host-runnable; no device)
```

Native changes (`.m` / `.zig` / `.kt`) aren't exercised by `mix test` — verify
on device with `mix mob.deploy --native` of a host app.

On-device self-test: run `mix mob.selftest` from a host app that depends on
mob_vision (mob_dev >= 0.7.17); `MobVision.SelfTest` OCRs a generated image
of the word `LEFT` on the device.

## License

MIT

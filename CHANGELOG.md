# Changelog

All notable changes to **mob_vision** are documented here.

Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Versioning: [SemVer](https://semver.org/spec/v2.0.0.html).

---

## [0.2.0] - 2026-12-03

### Added
- **Chinese by script on iOS.** `languages: ["zh-TW"]` (also `zh-HK`, `zh-MO`,
  `zh-Hant-*`) selects Vision's `zh-Hant`, and `zh-CN` / `zh-SG` / `zh-Hans-*`
  select `zh-Hans`; before, any `zh-*` fell back to the first Chinese variant.
- **`MobVision.Fake` and a host answer** (MOB-603). `config :mob_vision, backend:
  MobVision.Fake` makes `recognize_text/3` answer in `mix test` with the device's
  messages (`Fake.put_words/2`, `Fake.put_text/2`). With the default backend the
  host no longer raises `nif_not_loaded`: it answers
  `{:vision, :error, "unsupported"}`.
- **Word and line boxes** (MOB-603). `recognize_text/3` takes `words: true`
  and/or `lines: true` and then also delivers `{:vision, :words, words}` and
  `{:vision, :lines, lines}` after the text: `[%{text, box: %{x, y, w, h},
  confidence}]` in reading order, boxes normalized to the displayed image with
  a top-left origin. iOS: `VNRecognizedText.boundingBox(for:)` per
  whitespace-separated word, the observation box per line. Android: ML Kit
  `Text.Element` / `Text.Line` boxes and confidences. `{:vision, :text, text}`
  is unchanged and still comes first.
- **Language codes on iOS.** `languages: ["en", "fr"]` now maps bare codes to
  the regional variants Vision supports (`"fr"` → `"fr-FR"`) and drops codes it
  does not support, instead of Vision failing the request.

### Changed
- Both platforms now apply the file's EXIF orientation before recognizing, so
  text in a photo taken sideways reads upright and boxes match the image as
  displayed (iOS hands the orientation to Vision; Android decodes the file and
  rotates the bitmap before ML Kit).

## [0.1.3] - 2026-10-09

### Added
- **On-device self-test** (MOB-418). `MobVision.SelfTest` implements
  `Mob.Plugin.SelfTest` and is declared in the manifest as `selftest:`. It
  writes a PNG of the word `LEFT` (block letters, rendered in Elixir) to
  `Mob.data_dir/0`, calls `recognize_text/1` on it and passes only when the
  native side delivers `{:vision, :text, text}` reading `LEFT`: Vision's
  `VNRecognizeTextRequest` on iOS, ML Kit's bundled Latin recognizer through
  `MobVisionBridge` on Android. Error deliveries (`no_activity`, `no_image`,
  the recognizer's message), other text and no answer in 15 s fail; the file
  is deleted afterwards. Run it with `mix mob.selftest` from a host app
  (mob_dev 0.7.17).

### Changed
- Requires mob >= 0.9.15 (was `~> 0.7`), for `Mob.Plugin.SelfTest`;
  `mob_version` in the manifest is now `~> 0.9` (was `~> 0.7`).
- **Android: an unregistered bridge no longer aborts the app.** `recognize_text/1`
  answers `{:error, :bridge_not_registered}` when
  `MobVisionBridge.register()` never ran or the method-ID lookup failed,
  instead of calling JNI with a null class / method ID.
  `MobVision.recognize_text/3` still returns the socket; with an
  unregistered bridge it now sends no `{:vision, _, _}` message. The
  self-test turns the error into a failure.

## [0.1.2] - 2026-10-04

### Changed
- **Signed with the shared mob first-party plugin key** (MOB-390).
  `priv/mob_plugin.pub` is now the key shared by the other first-party
  `mob_*` plugins (fingerprint
  `ed25519:nc56w+1Kx0gIt/4EkHxnMZCKHMzp4+S5kS/HoSzEZkg=`), the same key as the other
  first-party plugins. Trust is still recorded per plugin name: map
  `mob_vision: "ed25519:nc56w+1Kx0gIt/4EkHxnMZCKHMzp4+S5kS/HoSzEZkg="` in
  `config :mob, :trusted_plugins` or run `mix mob.plugin.trust mob_vision`. Hosts that
  recorded the old per-repo fingerprint for 0.1.1 will get a key-rotation
  error; re-run `mix mob.plugin.trust mob_vision` or switch the entry to the
  shared fingerprint.

## [0.1.1] - 2026-09-30

### Added
- **Signing public key now ships in the package** (`priv/mob_plugin.pub`,
  MOB-65). 0.1.0 was published without it, so no host could verify its
  signature. mob_vision is signed with its own key, not the shared key used by
  the other first-party `mob_*` plugins. Record trust with
  `mix mob.plugin.trust mob_vision`, or add
  `mob_vision: "ed25519:xQWce2LIF0VQ1nb/1clGoTY/YEGgl+Ew6Z15QM+XTpE="` to
  `config :mob, :trusted_plugins`. The fingerprint shared by the other
  first-party plugins will not match.

### Changed
- **Re-signed with plugin envelope v2** (MOB-287). mob_dev 0.7.2+ verifies
  this signature before evaluating the manifest. mob_dev 0.7.0 / 0.7.1 can't
  read v2 signatures and report this release as `invalid signature` —
  upgrade the host app to `{:mob_dev, "~> 0.7.2", only: :dev, runtime: false}`.
  No plugin code changes.

## [0.1.0] - 2026-07-05

### Added
- Initial release: on-device **OCR / text recognition** via `MobVision.recognize_text/3`.
  Recognizes text in a still image file — no camera, no network, no runtime
  permission. iOS uses the `Vision` framework (`VNRecognizeTextRequest`);
  Android uses ML Kit `text-recognition` (bundled Latin recognizer). Results
  arrive at `handle_info` as `{:vision, :text, text}` or `{:vision, :error, reason}`.

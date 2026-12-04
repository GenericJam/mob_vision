# Agent instructions

This repo is a mob plugin (on-device OCR / text recognition; face/pose
planned). Conventions are mob's — read `~/code/mob/AGENTS.md` first, and
`~/code/mob/MOB_PLUGINS.md` for the manifest schema.

Pre-commit checklist (same as mob):

```bash
mix test
mix format
mix credo --strict       # includes ExSlop + jump_credo_checks
```

Native changes (.m / .zig / .kt) aren't exercised by `mix test` — they
need a `mix mob.deploy --native` of a host app (mob_plugin_demo) and a
device check before committing.

The pre-push hook (`.githooks/pre-push`, activated via
`git config core.hooksPath .githooks`) runs format/credo/compile on every
push and the full suite when mix.exs changes (release preflight).

Releases: mix.exs version bump on master triggers `.github/workflows/release.yml`
(tag + GitHub Release + Hex publish). See ~/code/mob/RELEASE.md for the
trigger model; do NOT bump versions without explicit permission.

## Observing a running app (Insider)

When a problem shows up only while the plugin runs inside an app (a reply that never arrives, a crash in a callback, a process that stalls or a mailbox that grows), observe the host app's dev node with [Insider](https://hexdocs.pm/insider) instead of guessing from the code:

1. Install the CLI once: `mix escript.install hex insider_lab`, and put Mix's escripts directory on `PATH`.
2. In the host app (e.g. `~/code/mob_plugin_demo`), deploy a dev build with `mix mob.deploy`. Its `config/config.exs` needs `if config_env() == :dev, do: config(:insider, :environment, :development)`: Insider only observes development nodes, and Mix doesn't run on a device. On Android, run `mix mob.connect --no-iex` first.
3. In the host app, `mix mob.insider` (mob_dev 0.7.37 or later) prints the node, the cookie file and the commands. The loop: `capabilities --load`, `start --component logger`, `mark`, exercise the plugin on the device, `digest --since-mark --human`, `stop`.

iOS simulators and Android devices only: a physical iPhone's node isn't on this Mac's loopback, and `insider-lab` refuses it. Release builds (`mix mob.release`) are refused too. Full walkthrough: [Observing a running app with Insider](https://hexdocs.pm/mob/agentic_coding.html#observing-a-running-app-with-insider).

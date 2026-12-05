# pi-small-agent

A setup for the [Pi coding agent](https://pi.dev) that helps small (~9B) models work on their own while using little context. The whole startup prompt, rules and tools included, is about 2.5–3k tokens.

| Path | What |
|---|---|
| `install.sh` | Installs, updates or removes the setup. |
| `lib/searxng.sh` | The installer's SearXNG part: checks an instance, or sets up a local one with podman. |
| `small-agent/` | Extension. It trims long output (bash, web_fetch) and keeps the full text in a file. A stuck nudge says "search the exact error" after repeated failures. A sudo guard pauses so the user can run root commands. Destructive commands need confirmation. It also adds a minimal `ask_user` tool, today's date, and the machine notes, and keeps llama.cpp context windows current. See its README. |
| `config/AGENTS.md` | Portable working rules: search before guessing, keep output small, never wait for input, back up and verify, keep notes. |
| `tests/` | A scripted mock model, for testing everything without API credit. |

Web search comes from [@blazer2k/pi-searxng](https://www.npmjs.com/package/@blazer2k/pi-searxng), pinned to the reviewed version 0.3.1. It needs a SearXNG instance with the `json` format enabled (`search.formats` in its `settings.yml`).

Compaction by percentage comes from [pi-auto-compact](https://www.npmjs.com/package/pi-auto-compact), pinned to the reviewed version 1.4.0.

## Install

Requires `pi` and `python3`.

```sh
git clone <this repo> ~/pi-small-agent    # or copy the folder anywhere
cd ~/pi-small-agent
./install.sh                              # asks how you want web search
```

Or non-interactively:

```sh
./install.sh --searxng-url http://<your-searxng>:8888 --allow-private-urls \
             --compact-at 70 --compaction openrouter/qwen/qwen3.5-9b:262144:48k
```

### Web search backend

web_search needs a SearXNG instance with JSON output enabled. If you give no flag, an interactive run asks which of these you want:

- **Use your own instance:** `--searxng-url URL`. The installer checks that it answers JSON searches; if not, enable `json` under `search.formats` in its `settings.yml`.
- **Set one up on this machine:** `--setup-searxng`. This creates a rootless podman [Quadlet](https://docs.podman.io/en/latest/markdown/podman-systemd.unit.5.html) unit, `searxng-pi`, listening on `127.0.0.1:8888`. Use `--searxng-port` / `--searxng-listen 0.0.0.0` to change the port or share it with your LAN. It needs podman 4.4+ and a systemd user session.
  - It starts when you log in. To start it at boot without logging in: `sudo loginctl enable-linger $USER`.
  - Manage it with `systemctl --user status|restart searxng-pi`. Its config is `~/.config/searxng-pi/settings.yml`.
  - The installer adds these commands to `MACHINE.md`, so the agent can manage it too.
  - Remove it with `./install.sh --remove-searxng`.
- **Skip:** web_search then tries `http://localhost:8888`. Rerun the installer later to set it.

### Compaction

By default, Pi compacts when the context is `reserveTokens` (16384) short of the model's window. That is a fixed number, so a 32k model compacts at half full and a 128k model at 87%. The installer adds pi-auto-compact, which compacts at a percentage of whatever model is active:

- **Threshold:** 78% by default. Set it with `--compact-at PCT` (30–98), or in Pi with `/compact-threshold PCT`. Run `/compact-threshold` with no argument to see the threshold and where Pi's own compaction kicks in. It compacts before a prompt is sent and between tool batches during a run.
- **Pi's own trigger** moves to `window - 4096`, so the percentage decides and Pi's check stays as a late safety net. The installer sets this only if `compaction.reserveTokens` isn't already in your settings.
- **Recent history kept verbatim** drops from Pi's 20k to 8k tokens (`--keep-recent TOKENS` to change), so compacting still frees room on a 32k window. This is also set only if you haven't set it yourself, unless you pass the flag.
- **llama.cpp router mode:** Pi's built-in `llama.cpp` provider takes each preset's window from the router. A loaded model reports its real `n_ctx`. An unloaded one uses the preset's `-c`/`ctx-size`; a preset without one counts as 128k until it is first loaded. So each preset gets its own threshold with no per-model setup. Connect Pi with `/login llama.cpp` (router URL, empty key): in Pi 1.8.0 the `LLAMA_BASE_URL` variable alone leaves the provider with no models. Pi stores each model's window and doesn't fetch it again by itself; small-agent asks the router at session start and after the first turn, so a changed preset is picked up.
- `--compaction` (below) still sets one model's trigger in tokens and beats the percentage for that model. Use it for a model whose advertised window is far bigger than what a small model can keep track of.
- `--no-auto-compact` skips all of this.

### Options

- **Safe to re-run.** `settings.json` is backed up before each run. An existing `AGENTS.md` is moved aside, not deleted.
- **The extension loads from this folder**, so keep the folder where it is. Updating it (`git pull`) updates Pi.
- **`--allow-private-urls`** lets web_fetch read LAN addresses. bash can `curl` them anyway.
- **`--compaction PROVIDER/MODEL:WINDOW:AT`** makes that model compact at `AT` tokens instead of near its advertised window. Small models lose track long before their limit. Use the exact `provider/modelId` Pi shows, and for a local model the context size you actually run it with, for example `llama.cpp/qwen3-27b:132k:80k`. Repeat the flag for more models.
- **Uninstall:** `./install.sh --uninstall`. It keeps `MACHINE.md`, the small config files and the compaction settings.

## Machine notes

`<agent dir>/MACHINE.md` holds facts about one machine. It is not part of this folder, so the folder stays portable.
- On first install, the script writes it from what it detects: OS, CPU/RAM/GPU, login shell, installed tools, and whether sudo needs a password.
- Add your other devices yourself. Write every command for another machine in full `ssh host '...'` form: a 9B model ran bare commands locally even with an ssh line right above them.
- The model reads this file every run, and adds to it when it learns something about the machine.

Project-specific notes go in each project's own `AGENTS.md`, which Pi loads automatically.

## Test

```sh
tests/run-tests.sh
```

The test installs into a throwaway Pi config dir. It runs a scripted mock model through Pi, checks the output cap, guards, stuck nudge, `ask_user`, date and machine notes, then uninstalls. No API credit is used and `~/.pi` is not touched.

## License

MIT, see [LICENSE](LICENSE). pi-searxng and pi-auto-compact, which the installer downloads, have their own licenses.

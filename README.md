# pi-small-agent

A setup for the [Pi coding agent](https://pi.dev) that helps small (~9B) models work on their own while using little context. The whole startup prompt, rules and tools included, is about 2.5–3k tokens.

| Path | What |
|---|---|
| `install.sh` | Installs, updates or removes the setup. |
| `lib/searxng.sh` | The installer's SearXNG part: checks an instance, or sets up a local one with podman. |
| `small-agent/` | Extension. It trims long output (bash, web_fetch) and keeps the full text in a file. A stuck nudge says "search the exact error" after repeated failures. A sudo guard pauses so the user can run root commands. Destructive commands need confirmation. It also adds a minimal `ask_user` tool, today's date, and the machine notes. See its README. |
| `config/AGENTS.md` | Portable working rules: search before guessing, keep output small, never wait for input, back up and verify, keep notes. |
| `tests/` | A scripted mock model, for testing everything without API credit. |

Web search comes from [@blazer2k/pi-searxng](https://www.npmjs.com/package/@blazer2k/pi-searxng), pinned to the reviewed version 0.3.1. It needs a SearXNG instance with the `json` format enabled (`search.formats` in its `settings.yml`).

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
             --compaction openrouter/qwen/qwen3.5-9b:262144:48k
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

### Options

- **Safe to re-run.** `settings.json` is backed up before each run. An existing `AGENTS.md` is moved aside, not deleted.
- **The extension loads from this folder**, so keep the folder where it is. Updating it (`git pull`) updates Pi.
- **`--allow-private-urls`** lets web_fetch read LAN addresses. bash can `curl` them anyway.
- **`--compaction PROVIDER/MODEL:WINDOW:AT`** makes that model compact at `AT` tokens instead of near its advertised window. Small models lose track long before their limit. Use the exact `provider/modelId` Pi shows, and for a local model the context size you actually run it with, for example `llama-cpp/qwen3-27b:132k:80k`. Repeat the flag for more models.
- **Uninstall:** `./install.sh --uninstall`. It keeps `MACHINE.md` and the small config files.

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

MIT, see [LICENSE](LICENSE). pi-searxng, which the installer downloads, has its own license.

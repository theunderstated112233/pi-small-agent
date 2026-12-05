# small-agent

A Pi extension that helps small (~9B) models work on their own while using little context.
It adds one tool, `ask_user` (about 110 tokens). Everything else is hooks, which cost no context.

| File | What it does |
|---|---|
| `output-cap.ts` | Trims long `bash` / `web_fetch` results to 150 lines / 8 KB. For bash it keeps the start, the end, and error-looking lines from the middle; for web pages it keeps the start. The full output goes to a file, and the model gets the path. When Pi's bash has already cut the output (it keeps the last 2000 lines), the trimmer scans Pi's full output file, so errors early in the output are still found. |
| `stuck-nudge.ts` | After 3 failed tool calls in a row, or the same failing bash command 3 times, it adds a note to the tool result. The first nudge says to `web_search` the exact error. If the model already searched, it says to step back and check assumptions. At 6 failures it tells the model to stop and report to the user. A successful bash/edit/write ends the streak. |
| `guards.ts` | **sudo guard:** Pi's bash has no terminal, so sudo can't ask for a password. Instead the session pauses, and you choose: run it yourself and paste the output back, let it run (works only with passwordless sudo), or decline with a reason. **destructive guard:** asks before `rm -rf`, `dd of=`, `mkfs`, `wipefs`, partitioning, writes to `/dev/sd*`/`mmcblk*`, `find -delete`, `git reset --hard`/`clean -f`/`push --force`, and `chmod/chown -R`. Without a UI (`pi -p`), both guards refuse. |
| `index.ts` | Adds today's date to the system prompt (about 20 tokens), because Pi's prompt has none. Without it, qwen3.5-9b searched for "latest release 2025". Also adds the machine notes file (`~/.pi/agent/MACHINE.md`) as a `<machine>` section, re-read each time you send a prompt. The model is told the path so it can add facts; if the file doesn't exist, the model is told to create it. |
| `ask-user.ts` | Minimal `ask_user(question, options?)`, built on Pi's select and input dialogs. The user can always type their own answer. |
| `llama-window.ts` | Keeps a llama.cpp model's context window current. Pi stores each router model's window and only fetches it again on `/login` or `/llama` (`pi update --models` skips it). So after you change a preset's context size, or the router picks one when it loads the model, Pi would compact against the old number. When the session's model is from llama.cpp, this asks the router again at session start, when you switch models, and after the first turn (by then the model is loaded). If the window changed, it switches the session to the refreshed model. The check is a local request that takes a few milliseconds; it is skipped with `PI_OFFLINE`, and if the router doesn't answer within 3 s Pi keeps its stored value. |

## Install

Use `../install.sh` (see the top-level README), or register it by hand in `~/.pi/agent/settings.json`:

```json
"extensions": ["/path/to/pi-small-agent/small-agent"]
```

Or for one run: `pi -e /path/to/pi-small-agent/small-agent`.

## Settings

Optional, in `~/.pi/agent/small-agent.json`. These are the defaults:

```json
{
  "sudoGuard": "ask",
  "destructiveGuard": true,
  "outputCap": { "tools": ["bash", "web_fetch"], "maxLines": 150, "maxBytes": 8192 },
  "stuckNudge": { "enabled": true, "afterFailures": 3 },
  "llamaWindowSync": true,
  "searxngUrl": "http://localhost:8888"
}
```

- `sudoGuard`: `ask` | `ignore` | `block`. You can change it for one session with `/sudo-guard ignore`.
- `searxngUrl`: a default for pi-searxng's `SEARXNG_URL`. An env var that is already set takes precedence.
- `machineFile`: where the machine notes live (default `~/.pi/agent/MACHINE.md`).

## Testing without API credit

Run `../tests/run-tests.sh`. It runs a scripted, OpenAI-compatible mock model through Pi in print mode. For the TUI dialogs (sudo pause, destructive confirmation, ask_user), point an interactive `pi` at the same mock and drive it in tmux. In print mode, run `pi -p ... </dev/null`; otherwise Pi waits for stdin.

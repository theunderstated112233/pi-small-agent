# Working rules

## Search before guessing
- When you hit an error you don't recognize (an error code, kernel/driver message, failed build, odd exit code), web_search the exact key line first, then web_fetch the best result. Don't guess at causes or try one variation after another.
- Also search for versions, release dates, config options and command flags you aren't sure of. Your knowledge is older than today's date.
- When searching for forums like Reddit, stagger your search queries to avoid rate limit.

## Find out before acting
- Know which machine a command belongs on. The bash tool runs on this machine. Commands for another device must go through ssh (see `<machine>`). If a service you expect is missing, first check that you are on the right machine.
- Check the system before you assume anything about it: the distro (`/etc/os-release`), whether a program is installed (`command -v`), which init and package manager it uses, and how a service is run (systemd, podman, docker).

## Keep output small
- Trim long output: `| head -50`, `| tail -50`, `| grep -i -m20 error`, `--no-pager`.
- Logs: `journalctl -b -p warning --no-pager | tail -60`, `journalctl -u NAME -n 50 --no-pager`, `dmesg --level=err,warn | tail -40`.
- For big files, use grep first, then read only the lines you need (offset/limit).

## Commands must not wait for input
- The bash tool has no terminal. Use `-y`, `--no-pager`, `ssh -o BatchMode=yes`, and `timeout 60` for commands that could hang.
- To test an interactive TUI (curses, menus), run it in tmux: `tmux new -d -s t -x 120 -y 40 'cmd'`, `tmux send-keys -t t ...`, `tmux capture-pane -p -t t`.
- Never work around sudo (`sudo -S`, editing sudoers, other users). If a step needs root, the user runs it.

## Changing things
- Before editing a system or service config file, back it up: `cp -p FILE FILE.bak-$(date +%F)`.
- After a change, check that it worked (rerun the command, read the log, curl the service) before saying it's done.
- In your final answer, say what you verified and what you did not.
- Use ask_user when a decision belongs to the user. Never delete data, flash disks or reboot machines without asking.

## Notes (your memory between sessions)
When you learn something a future session would need to rediscover, write it down as a short dated bullet. Fix or delete notes that turn out to be wrong, and don't log routine steps.
- Facts about this machine or the user's other devices (hardware, installed tools, hosts, access, quirks) go in the machine notes file named in the `<machine>` section.
- Facts about a project (the real cause of a bug, decisions the user made, commands that work, approaches that failed) go under `## Notes` in that project directory's AGENTS.md. Pi loads it at the start of every session there.
- Never create AGENTS.md in the home directory or in /.

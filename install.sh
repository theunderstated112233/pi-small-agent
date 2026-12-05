#!/usr/bin/env bash
# Install (or remove) the small-agent setup for the Pi coding agent.
#
#   ./install.sh [options]
#
# What it does (safe to re-run; files it replaces are backed up first):
#   1. installs the web tools pi-searxng (pinned to the reviewed version)
#   2. registers the small-agent extension from this folder in settings.json
#   3. links <agent dir>/AGENTS.md to this folder's config/AGENTS.md (portable rules)
#   4. writes a starter <agent dir>/MACHINE.md from what it detects (never overwrites)
#   5. web search backend: your SearXNG URL, or a local one it sets up (asks if run
#      interactively), plus optional LAN fetching and per-model compaction (see --help)
#   6. installs pi-auto-compact (pinned): compaction at a percentage of each model's window
set -euo pipefail

SEARXNG_PKG="npm:@blazer2k/pi-searxng@0.3.1"
COMPACT_PKG="npm:pi-auto-compact@1.4.0"
# Pi's own trigger (window - reserveTokens) only stays as a late safety net, so the
# percentage decides; and keep less verbatim history, so compaction frees room on 32k windows.
SAFETY_RESERVE=4096 DEFAULT_KEEP=8192
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXT="$REPO/small-agent"
RULES="$REPO/config/AGENTS.md"
STAMP="$(date +%Y%m%d-%H%M%S)"

usage() {
	cat <<EOF
Usage: $0 [options]

  --searxng-url URL        Use your SearXNG instance for web_search (it needs the json format
                           enabled), e.g. http://192.168.1.10:8888.
  --setup-searxng          Set up a SearXNG on this machine instead: rootless podman Quadlet
                           unit 'searxng-pi', starts with your session. With neither flag,
                           an interactive run asks which one you want.
  --searxng-port PORT      Port for --setup-searxng (default 8888).
  --searxng-listen ADDR    Address for --setup-searxng (default 127.0.0.1; 0.0.0.0 shares it
                           with your LAN).
  --remove-searxng         Stop and delete the local searxng-pi (with or without --uninstall).
  --allow-private-urls     Let web_fetch read LAN/Tailscale addresses (off by default in
                           pi-searxng; bash can curl them anyway).
  --compact-at PCT         Compact when context reaches PCT% of the model's window (30-98,
                           default 78). Works per model, e.g. llama.cpp router presets with
                           different context sizes.
  --keep-recent TOKENS     Recent history kept verbatim after compaction (default 8k; Pi's
                           own default is 20k, too much for a 32k window).
  --no-auto-compact        Skip pi-auto-compact; keep Pi's fixed compaction trigger.
  --compaction SPEC        Make one model compact at a token count (beats --compact-at for that
                           model). SPEC is PROVIDER/MODEL:WINDOW:AT, e.g.
                           openrouter/qwen/qwen3.5-9b:262144:48k (window 262144, compact at 48k)
                           or llama.cpp/qwen3-27b:132k:80k. Repeatable.
  --no-web                 Skip installing pi-searxng.
  --agent-dir DIR          Pi config dir (default: \$PI_CODING_AGENT_DIR or ~/.pi/agent).
  --uninstall              Remove the extension, pi-searxng, pi-auto-compact and the AGENTS.md
                           link. MACHINE.md, the small config files and compaction settings
                           are kept.
  -h, --help               Show this help.
EOF
}

say() { printf '  %s\n' "$*"; }
ok() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
warn() { printf '  \033[33m!\033[0m %s\n' "$*" >&2; }
die() { printf '  \033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

AGENT_DIR="${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}"
SEARXNG_URL="" ALLOW_PRIVATE=0 NO_WEB=0 UNINSTALL=0
SETUP_SEARXNG=0 SX_PORT=8888 SX_LISTEN=127.0.0.1 REMOVE_SEARXNG=0 SX_LOCAL=0
COMPACTIONS=() COMPACT_AT="" KEEP_RECENT="" NO_COMPACT=0
while [ $# -gt 0 ]; do
	case "$1" in
		--searxng-url) SEARXNG_URL="${2:?--searxng-url needs a URL}"; shift 2 ;;
		--setup-searxng) SETUP_SEARXNG=1; shift ;;
		--searxng-port) SX_PORT="${2:?--searxng-port needs a port}"; shift 2 ;;
		--searxng-listen) SX_LISTEN="${2:?--searxng-listen needs an address}"; shift 2 ;;
		--remove-searxng) REMOVE_SEARXNG=1; shift ;;
		--allow-private-urls) ALLOW_PRIVATE=1; shift ;;
		--compaction) COMPACTIONS+=("${2:?--compaction needs PROVIDER/MODEL:WINDOW:AT}"); shift 2 ;;
		--compact-at) COMPACT_AT="${2:?--compact-at needs a percentage}"; shift 2 ;;
		--keep-recent) KEEP_RECENT="${2:?--keep-recent needs a token count}"; shift 2 ;;
		--no-auto-compact) NO_COMPACT=1; shift ;;
		--no-web) NO_WEB=1; shift ;;
		--agent-dir) AGENT_DIR="${2:?--agent-dir needs a directory}"; shift 2 ;;
		--uninstall) UNINSTALL=1; shift ;;
		-h|--help) usage; exit 0 ;;
		*) usage >&2; die "unknown option: $1" ;;
	esac
done

command -v pi >/dev/null || die "pi is not installed or not on PATH (https://pi.dev)"
command -v python3 >/dev/null || die "python3 is needed to edit Pi's JSON settings"
[ -f "$EXT/index.ts" ] && [ -f "$RULES" ] || die "run this from a complete pi-small-agent folder ($REPO)"
[ -f "$REPO/lib/searxng.sh" ] || die "lib/searxng.sh is missing ($REPO)"
. "$REPO/lib/searxng.sh"
mkdir -p "$AGENT_DIR"
SETTINGS="$AGENT_DIR/settings.json"

# json FILE OP ARGS... : small JSON edits without needing jq. Creates FILE if missing.
json() {
	python3 -I - "$@" <<'PY'
import json, os, sys
path, op, args = sys.argv[1], sys.argv[2], sys.argv[3:]
data = json.load(open(path)) if os.path.exists(path) and os.path.getsize(path) else {}
base = os.path.dirname(os.path.abspath(path))

def ext_path(entry):
    """Resolve an extensions entry like Pi does: +/- prefix, ~, relative to the agent dir."""
    p = entry.lstrip("+-")
    if p.startswith(("!", "builtin:")): return None
    p = os.path.normpath(os.path.join(base, os.path.expanduser(p)))
    return p[: -len("/index.ts")] if p.endswith("/index.ts") else p

changed = True
if op == "get":  # get KEY (top level), prints "" if missing
    v = data.get(args[0], ""); print(v if isinstance(v, str) else json.dumps(v)); sys.exit(0)
elif op == "has-package":  # entries are "npm:..." or {"source": "npm:...", ...}
    pkgs = data.get("packages", [])
    sys.exit(0 if any(p == args[0] or (isinstance(p, dict) and p.get("source") == args[0]) for p in pkgs) else 1)
elif op == "add-ext":
    exts = data.setdefault("extensions", [])
    # Drop entries for a small-agent folder that no longer exists (the repo moved).
    stale = [e for e in exts if (p := ext_path(e)) and os.path.basename(p) == "small-agent"
             and p != args[0] and not os.path.exists(p)]
    for e in stale: exts.remove(e)
    # A plain path loads the extension; "+path"/"-path" are only include/exclude filters
    # (pi config writes those), so keep them but still make sure a plain entry exists.
    sources = [e for e in exts if not e.startswith(("+", "-", "!")) and ext_path(e) == args[0]]
    if not sources: exts.append(args[0])
    changed = bool(stale) or not sources
    if any(e.startswith("-") and ext_path(e) == args[0] for e in exts): print("disabled")
elif op == "rm-ext":
    exts = data.get("extensions", [])
    mine = [e for e in exts if ext_path(e) == args[0]]
    for e in mine: exts.remove(e)
    changed = bool(mine)
elif op == "set":  # set KEY JSON_VALUE (top level)
    value = json.loads(args[1])
    changed = data.get(args[0]) != value
    data[args[0]] = value
elif op == "compaction-default":  # compaction-default KEY VALUE [force]: global value, set only if unset
    block = data.setdefault("compaction", {})
    if args[0] in block and args[2:] != ["force"]:
        print(f"kept {block[args[0]]}"); sys.exit(0)
    changed = block.get(args[0]) != int(args[1])
    block[args[0]] = int(args[1])
elif op == "compaction":  # compaction MODEL RESERVE KEEP
    entry = {"reserveTokens": int(args[1]), "keepRecentTokens": int(args[2])}
    overrides = data.setdefault("compaction", {}).setdefault("modelOverrides", {})
    changed = overrides.get(args[0]) != entry
    overrides[args[0]] = entry
else:
    sys.exit(f"unknown op {op}")
if changed:
    with open(path + ".tmp", "w") as f:
        json.dump(data, f, indent=2); f.write("\n")
    os.replace(path + ".tmp", path)
print("changed" if changed else "unchanged")
PY
}

backup_once() { # copy FILE to FILE.bak-STAMP once per run, if it exists
	local f="$1"
	[ -f "$f" ] && [ ! -e "$f.bak-$STAMP" ] && cp -p "$f" "$f.bak-$STAMP" && say "backup: $f.bak-$STAMP"
	return 0
}

tokens() { # 48k -> 49152, 262144 -> 262144
	case "$1" in
		*[kK]) echo $(( ${1%[kK]} * 1024 )) ;;
		*[!0-9]*|"") die "not a token count: $1" ;;
		*) echo "$1" ;;
	esac
}

if [ "$UNINSTALL" = 1 ]; then
	echo "Removing small-agent from $AGENT_DIR"
	backup_once "$SETTINGS"
	[ "$(json "$SETTINGS" rm-ext "$EXT")" = changed ] && ok "extension unregistered" || say "extension was not registered"
	if json "$SETTINGS" has-package "$SEARXNG_PKG"; then pi --agent-dir "$AGENT_DIR" remove "$SEARXNG_PKG" >/dev/null && ok "pi-searxng removed"; fi
	if json "$SETTINGS" has-package "$COMPACT_PKG"; then pi --agent-dir "$AGENT_DIR" remove "$COMPACT_PKG" >/dev/null && ok "pi-auto-compact removed"; fi
	if [ -L "$AGENT_DIR/AGENTS.md" ] && [ "$(readlink "$AGENT_DIR/AGENTS.md")" = "$RULES" ]; then
		rm "$AGENT_DIR/AGENTS.md" && ok "AGENTS.md link removed"
		last=$(ls -t "$AGENT_DIR"/AGENTS.md.backup-* 2>/dev/null | head -1 || true)
		[ -n "$last" ] && say "your previous AGENTS.md is at $last"
	fi
	say "kept: MACHINE.md, small-agent.json, pi-searxng.json, pi-auto-compact.json, compaction settings"
	if [ "$REMOVE_SEARXNG" = 1 ]; then searxng_local_remove
	elif [ -f "$SX_UNIT" ]; then say "kept: local SearXNG (searxng-pi); remove it with --uninstall --remove-searxng"; fi
	exit 0
fi
if [ "$REMOVE_SEARXNG" = 1 ]; then
	searxng_local_remove
	exit 0
fi

echo "Installing small-agent into $AGENT_DIR"
backup_once "$SETTINGS"

# 1. web tools
if [ "$NO_WEB" = 1 ]; then
	say "skipping pi-searxng (--no-web)"
elif json "$SETTINGS" has-package "$SEARXNG_PKG"; then
	ok "pi-searxng already installed"
else
	pi --agent-dir "$AGENT_DIR" install "$SEARXNG_PKG" >/dev/null || die "pi install $SEARXNG_PKG failed"
	ok "pi-searxng installed ($SEARXNG_PKG)"
fi

# 2. extension
case "$(json "$SETTINGS" add-ext "$EXT")" in
	changed) ok "extension registered: $EXT" ;;
	disabled*) warn "small-agent is disabled in settings.json (a '-' entry); left as is. Re-enable it with 'pi config'." ;;
	*) ok "extension already registered" ;;
esac

# 3. portable rules
target="$AGENT_DIR/AGENTS.md"
if [ -L "$target" ] && [ "$(readlink "$target")" = "$RULES" ]; then
	ok "AGENTS.md already linked"
else
	if [ -e "$target" ] || [ -L "$target" ]; then
		mv "$target" "$target.backup-$STAMP" && say "moved your existing AGENTS.md to $target.backup-$STAMP"
	fi
	ln -s "$RULES" "$target" && ok "AGENTS.md -> $RULES"
fi

# 4. machine notes
machine="$AGENT_DIR/MACHINE.md"
if [ -e "$machine" ]; then
	ok "MACHINE.md exists, left as is"
else
	have() { command -v "$1" >/dev/null 2>&1 || [ -x "$HOME/.$1/bin/$1" ] || [ -x "$HOME/.local/bin/$1" ]; }
	login_shell=$(getent passwd "$(id -un)" 2>/dev/null | cut -d: -f7); login_shell=$(basename "${login_shell:-${SHELL:-bash}}")
	os=$(. /etc/os-release 2>/dev/null && echo "${PRETTY_NAME:-$NAME}" || uname -s)
	cpu=$(lscpu 2>/dev/null | sed -n 's/^Model name:[[:space:]]*//p' | head -1)
	ram=$(awk '/MemTotal/ {printf "%.0f GB", $2/1048576}' /proc/meminfo 2>/dev/null)
	gpu=$( (lspci 2>/dev/null | grep -iE 'vga|3d|display' | sed -E 's/^[0-9a-f.:]+ [^:]*: //' | head -2 | paste -sd ';' -) || true)
	have nvidia-smi && gpu="$gpu; VRAM $(nvidia-smi --query-gpu=memory.total --format=csv,noheader 2>/dev/null | head -1)"
	pm=""; for p in apt dnf pacman zypper apk; do have "$p" && { pm=$p; break; }; done
	tools=""; for t in python3 uv node npm bun gcc make go cargo tmux git podman docker ollama llama-server; do have "$t" && tools="$tools $t"; done
	missing=""; for t in node npm go cargo tmux; do have "$t" || missing="$missing $t"; done
	if sudo -n true 2>/dev/null; then sudo_note="sudo works without a password here."; else sudo_note="sudo asks for a password, so root steps go to the user."; fi
	cat >"$machine" <<EOF
# This machine: $(hostname)

- OS: $os ($(uname -m)), kernel $(uname -r). Package manager: ${pm:-unknown}.
- Hardware: ${cpu:-unknown CPU}, ${ram:-? RAM}${gpu:+, GPU: $gpu}.
- The user's login shell is $login_shell; your bash tool runs bash.
- Installed:${tools:- (none detected)}. Not installed:${missing:- -}.
- $sudo_note

# Other devices
<!-- Add how to reach the user's other machines and what runs on them. Write every
     command for another machine in full ssh form, e.g.
     ssh -o BatchMode=yes user@host 'systemctl --user status myservice'
     Small models run bare commands locally even when an ssh line is nearby. -->
EOF
	ok "MACHINE.md written from detected facts: $machine (review it; add your other devices)"
fi

# 5. web search backend
if [ "$NO_WEB" = 0 ]; then
	current=$(json "$AGENT_DIR/small-agent.json" get searxngUrl)
	if [ -n "$SEARXNG_URL" ]; then :
	elif [ "$SETUP_SEARXNG" = 1 ]; then searxng_local_setup "$SX_PORT" "$SX_LISTEN"
	elif [ -n "$current" ]; then ok "SearXNG URL already set: $current"
	elif [ -t 0 ] && [ -t 1 ]; then searxng_ask "$SX_PORT" "$SX_LISTEN"
	else warn "no SearXNG configured: web_search will try http://localhost:8888 (use --searxng-url URL or --setup-searxng)"
	fi
fi
if [ -n "$SEARXNG_URL" ]; then
	r=$(json "$AGENT_DIR/small-agent.json" set searxngUrl "\"$SEARXNG_URL\"")
	ok "SearXNG URL $SEARXNG_URL ($r)"
	searxng_ok "$SEARXNG_URL" && ok "SearXNG answers JSON searches" \
		|| warn "no JSON answer from $SEARXNG_URL (is it reachable, and is 'json' in search.formats in its settings.yml?)"
fi
if [ "$SX_LOCAL" = 1 ] && [ -f "$machine" ] && ! grep -q "searxng-pi" "$machine"; then
	python3 -I - "$machine" "$SEARXNG_URL" <<'PY'
import sys
path, url = sys.argv[1], sys.argv[2]
note = (f"- SearXNG for web_search runs on this machine ({url}) as a rootless podman Quadlet unit: "
        "`systemctl --user status searxng-pi --no-pager`, logs `journalctl --user -u searxng-pi -n 50 --no-pager`. "
        "Config: ~/.config/searxng-pi/settings.yml, owned by the container uid, so edit it with `podman unshare`. "
        "Update: `podman pull docker.io/searxng/searxng:latest && systemctl --user restart searxng-pi`.\n")
text = open(path).read()
i = text.find("\n# Other devices")
text = text[:i].rstrip("\n") + "\n" + note + text[i:] if i >= 0 else text.rstrip("\n") + "\n" + note
open(path, "w").write(text)
PY
	ok "noted the local SearXNG in MACHINE.md"
fi
if [ "$ALLOW_PRIVATE" = 1 ]; then
	ok "web_fetch may read private addresses ($(json "$AGENT_DIR/pi-searxng.json" set allowPrivateUrls true))"
fi
# 6. compaction by percentage
if [ "$NO_COMPACT" = 1 ]; then
	say "skipping pi-auto-compact (--no-auto-compact)"
	[ -z "$COMPACT_AT$KEEP_RECENT" ] || warn "--compact-at/--keep-recent ignored with --no-auto-compact"
else
	if [ -n "$COMPACT_AT" ]; then
		case "$COMPACT_AT" in *[!0-9]*|"") die "--compact-at wants a whole percentage, e.g. 70" ;; esac
		[ "$COMPACT_AT" -ge 30 ] && [ "$COMPACT_AT" -le 98 ] || die "--compact-at must be 30-98"
	fi
	[ -z "$KEEP_RECENT" ] || keep=$(tokens "$KEEP_RECENT")
	if json "$SETTINGS" has-package "$COMPACT_PKG"; then
		ok "pi-auto-compact already installed"
	else
		pi --agent-dir "$AGENT_DIR" install "$COMPACT_PKG" >/dev/null || die "pi install $COMPACT_PKG failed"
		ok "pi-auto-compact installed ($COMPACT_PKG)"
	fi
	if [ -n "$COMPACT_AT" ]; then
		ok "compacts at $COMPACT_AT% of the model's window ($(json "$AGENT_DIR/pi-auto-compact.json" set threshold "$COMPACT_AT"))"
	else
		t=$(json "$AGENT_DIR/pi-auto-compact.json" get threshold)
		ok "compacts at ${t:-78}% of the model's window (change: --compact-at PCT or /compact-threshold in pi)"
	fi
	r=$(json "$SETTINGS" compaction-default reserveTokens "$SAFETY_RESERVE")
	case "$r" in
		"kept $SAFETY_RESERVE") ok "Pi's own trigger already at window - $SAFETY_RESERVE (safety net)" ;;
		kept*) say "your compaction.reserveTokens (${r#kept }) stays; Pi compacts on its own at window minus that" ;;
		*) ok "Pi's own trigger moved to window - $SAFETY_RESERVE, as a safety net ($r)" ;;
	esac
	if [ -n "$KEEP_RECENT" ]; then r=$(json "$SETTINGS" compaction-default keepRecentTokens "$keep" force)
	else r=$(json "$SETTINGS" compaction-default keepRecentTokens "$DEFAULT_KEEP"); fi
	case "$r" in
		"kept $DEFAULT_KEEP") ok "keeps $DEFAULT_KEEP recent tokens after compacting (unchanged)" ;;
		kept*) say "your compaction.keepRecentTokens (${r#kept }) stays (change: --keep-recent)" ;;
		*) ok "keeps ${keep:-$DEFAULT_KEEP} recent tokens after compacting ($r)" ;;
	esac
fi
for spec in ${COMPACTIONS[@]+"${COMPACTIONS[@]}"}; do
	IFS=: read -r model window at <<<"$spec"
	[ -n "$model" ] && [ -n "$window" ] && [ -n "$at" ] || die "bad --compaction '$spec' (want PROVIDER/MODEL:WINDOW:AT)"
	w=$(tokens "$window"); a=$(tokens "$at")
	[ "$a" -lt "$w" ] || die "--compaction $spec: AT must be smaller than WINDOW"
	keep=$(( a / 3 ))
	r=$(json "$SETTINGS" compaction "$model" $(( w - a )) "$keep")
	ok "$model compacts at ~$a of $w tokens, keeps $keep recent ($r)"
done

echo
if [ "$NO_WEB" = 0 ]; then
	say "Done. Start pi: the startup list should show small-agent and @blazer2k/pi-searxng."
else
	say "Done. Start pi: the startup list should show small-agent."
fi
[ "$NO_COMPACT" = 1 ] || say "/compact-threshold in pi shows the threshold and where Pi's own compaction kicks in."

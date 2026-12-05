#!/usr/bin/env bash
# Tests install.sh and the small-agent extension against a scripted mock model.
# Uses a throwaway Pi config dir; costs no API credit and does not touch ~/.pi.
# The pi-auto-compact part downloads it from npm; OFFLINE=1 skips that part.
#
#   tests/run-tests.sh
set -euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
PORT="${PORT:-18765}"
MOCK=
trap '[ -n "$MOCK" ] && kill "$MOCK" 2>/dev/null; rm -rf "$TMP"' EXIT

echo "== install.sh into $TMP/agent"
"$REPO/install.sh" --agent-dir "$TMP/agent" --no-web --no-auto-compact --compaction mock/mock-9b:32768:24k
echo "== second run (should change nothing)"
"$REPO/install.sh" --agent-dir "$TMP/agent" --no-web --no-auto-compact --compaction mock/mock-9b:32768:24k | grep -E "\(changed\)|registered:|written" && { echo "FAIL: second run changed things"; exit 1; } || echo "  ok, nothing changed"

echo "== settings rewritten by Pi (+path filter only, stale entry from an old location)"
python3 -I - "$TMP/agent/settings.json" "$REPO/small-agent" <<'PY'
import json, os, sys
p, ext = sys.argv[1], sys.argv[2]
s = json.load(open(p))
rel = os.path.relpath(os.path.join(ext, "index.ts"), os.path.dirname(p))
s["extensions"] = ["+" + rel, "/nonexistent/old/place/small-agent"]
json.dump(s, open(p, "w"))
PY
"$REPO/install.sh" --agent-dir "$TMP/agent" --no-web --no-auto-compact >/dev/null
"$REPO/install.sh" --agent-dir "$TMP/agent" --no-web --no-auto-compact >/dev/null
python3 -I - "$TMP/agent/settings.json" "$REPO/small-agent" <<'PY'
import json, sys
exts = json.load(open(sys.argv[1]))["extensions"]
ok = len(exts) == 2 and exts[0].startswith("+") and exts[1] == sys.argv[2]
print("  ok, +filter kept, folder entry added once, stale entry removed" if ok else f"  FAIL: got {exts}")
sys.exit(0 if ok else 1)
PY

cat >"$TMP/agent/models.json" <<EOF
{ "providers": { "mock": { "baseUrl": "http://127.0.0.1:$PORT/v1", "api": "openai-completions", "apiKey": "x",
  "models": [ { "id": "mock-9b", "contextWindow": 32768, "maxTokens": 4096 } ] } } }
EOF
cat >"$TMP/script.json" <<'EOF'
[["bash", {"command": "seq 1 3000; echo \"modprobe: ERROR: could not insert 'brcmfmac': Invalid argument\"; seq 3001 6000; exit 1"}],
 ["bash", {"command": "sudo apt-get install -y foo"}],
 ["bash", {"command": "rm -rf /tmp/small-agent-test-nonexistent"}],
 ["bash", {"command": "ls /nonexistent-1"}],
 ["bash", {"command": "ls /nonexistent-2"}],
 ["ask_user", {"question": "Which one?", "options": ["a", "b"]}],
 null]
EOF

python3 -I "$REPO/tests/mock_llm.py" "$PORT" "$TMP/script.json" "$TMP/requests.jsonl" &
MOCK=$!
sleep 1
echo "== scripted run"
(cd "$TMP" && timeout 120 pi --agent-dir "$TMP/agent" --offline --provider mock --model mock-9b -p "run the test" </dev/null >/dev/null)

python3 -I - "$TMP/requests.jsonl" <<'PY'
import json, sys
reqs = [json.loads(l) for l in open(sys.argv[1])]
last = reqs[-1]
def text(m):
    c = m["content"]
    return c if isinstance(c, str) else " ".join(p.get("text", "") for p in c)
system = " ".join(text(m) for m in reqs[0]["messages"] if m["role"] in ("system", "developer"))
tools = [t["function"]["name"] for t in reqs[0]["tools"]]
results = [text(m) for m in last["messages"] if m["role"] == "tool"]
checks = [
    ("ask_user tool registered", "ask_user" in tools),
    ("rules (AGENTS.md) loaded", "Search before guessing" in system),
    ("date in prompt", "<current_date>" in system),
    ("machine notes in prompt", "Machine notes file:" in system),
    ("long output trimmed", "trimmed by the harness" in results[0] and len(results[0].splitlines()) < 200),
    ("error line from the middle kept", "brcmfmac" in results[0]),
    ("exit status kept", "Command exited with code 1" in results[0]),
    ("sudo blocked without UI", results[1].startswith("sudo is blocked")),
    ("rm -rf blocked without UI", "recursive/forced delete" in results[2]),
    ("stuck nudge after 3 failures", "[Harness note] 3 tool calls in a row have failed" in results[4]),
    ("no nudge before that", "[Harness note]" not in results[3]),
    ("ask_user without UI answers", "No user is available" in results[5]),
]
failed = 0
for name, ok in checks:
    print(f"  {'ok  ' if ok else 'FAIL'} {name}")
    failed += not ok
size = (len(system) + len(json.dumps(reqs[0]["tools"]))) // 4
print(f"  startup prompt + tools: ~{size} tokens")
sys.exit(1 if failed else 0)
PY

if [ "${OFFLINE:-0}" = 1 ]; then
	echo "== pi-auto-compact: skipped (OFFLINE=1)"
else
	echo "== pi-auto-compact install"
	A="$TMP/agent2"
	mkdir -p "$A" && echo '{"compaction": {"keepRecentTokens": 12000}}' >"$A/settings.json"
	"$REPO/install.sh" --agent-dir "$A" --no-web --compact-at 70 >/dev/null
	"$REPO/install.sh" --agent-dir "$A" --no-web --compact-at 70 | grep -E "\(changed\)|installed \(" && { echo "FAIL: second run changed things"; exit 1; }
	python3 -I - "$A" <<'PY2'
import json, sys
a = sys.argv[1]
s = json.load(open(f"{a}/settings.json")); t = json.load(open(f"{a}/pi-auto-compact.json"))
checks = [
    ("package pinned", "npm:pi-auto-compact@1.4.0" in json.dumps(s["packages"])),
    ("threshold 70", t.get("threshold") == 70),
    ("Pi's trigger moved to a safety net", s["compaction"].get("reserveTokens") == 4096),
    ("user's keepRecentTokens kept", s["compaction"].get("keepRecentTokens") == 12000),
]
for name, ok in checks: print(f"  {'ok  ' if ok else 'FAIL'} {name}")
sys.exit(0 if all(ok for _, ok in checks) else 1)
PY2
	"$REPO/install.sh" --agent-dir "$A" --no-web --keep-recent 6k >/dev/null
	grep -q '"keepRecentTokens": 6144' "$A/settings.json" && echo "  ok   --keep-recent overrides" || { echo "FAIL: --keep-recent"; exit 1; }
	"$REPO/install.sh" --agent-dir "$A" --no-web --compact-at 99 >/dev/null 2>&1 && { echo "FAIL: --compact-at 99 accepted"; exit 1; }
	echo "  ok   --compact-at 99 refused"
	"$REPO/install.sh" --agent-dir "$A" --uninstall >/dev/null
	grep -q pi-auto-compact "$A/settings.json" && { echo "FAIL: pi-auto-compact still installed"; exit 1; }
	echo "  ok   uninstall removes it"
fi

echo "== uninstall"
"$REPO/install.sh" --agent-dir "$TMP/agent" --uninstall
grep -q small-agent "$TMP/agent/settings.json" && { echo "FAIL: extension still registered"; exit 1; }
[ -e "$TMP/agent/AGENTS.md" ] && { echo "FAIL: AGENTS.md link still there"; exit 1; }
echo "  ok"
echo "All tests passed."

#!/usr/bin/env bash
# Verify local recalld + socket-activated Ollama + Orca MCP setup.
# Usage:
#   ./scripts/verify-setup.sh           # Full check (wakes Ollama to verify embeddings)
#   ./scripts/verify-setup.sh --quick   # Non-waking check (tools, systemd, chezmoi, daemon RPC, Orca MCP)
set -euo pipefail

QUICK=0
EMBED_MODEL="${EMBED_MODEL:-embeddinggemma:300m}"
EMBED_DIMS="${EMBED_DIMS:-768}"
OLLAMA_URL="${OLLAMA_URL:-http://localhost:11434}"

usage() {
  cat <<'EOF'
Usage: verify-setup.sh [OPTIONS]

Verify local recalld + socket-activated Ollama setup.

Options:
  --quick, --no-wake  Skip checks that wake Ollama
  -h, --help          Show this help message

Environment overrides:
  EMBED_MODEL          Expected Ollama embedding model (default: embeddinggemma:300m)
  EMBED_DIMS           Expected embedding vector dimensions (default: 768)
  OLLAMA_URL           Ollama base URL (default: http://localhost:11434)
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --quick|--no-wake)
      QUICK=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf 'Unknown option: %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

# Ensure mise and its shims are visible when run from minimal shells.
for dir in "$HOME/.local/share/mise/shims" "$HOME/.local/bin"; do
  if [[ -d "$dir" && ":$PATH:" != *":$dir:"* ]]; then
    PATH="$dir:$PATH"
  fi
done
export PATH

passes=0
warns=0
fails=0

pass() { printf '  [PASS] %s\n' "$1"; passes=$((passes + 1)); }
warn() { printf '  [WARN] %s\n' "$1"; warns=$((warns + 1)); }
fail() { printf '  [FAIL] %s\n' "$1"; fails=$((fails + 1)); }

printf '1. Tool installations (mise)\n'
if command -v mise >/dev/null 2>&1; then
  for tool in ollama github:calebevans/recalld; do
    row="$(mise ls "$tool" --json 2>/dev/null | python3 -c '
import json, sys
data = json.load(sys.stdin)
items = data if isinstance(data, list) else next(iter(data.values()), [])
if not items:
    sys.exit(1)
item = items[0]
print(str(item.get("version", "?")) + "|" + str(item.get("requested_version", "?")) + "|" + str(item.get("installed", False)))
' 2>/dev/null || true)"
    if [[ -z "$row" ]]; then
      fail "$tool not found in mise"
    else
      IFS='|' read -r ver req installed <<<"$row"
      if [[ "$installed" != "True" && "$installed" != "true" ]]; then
        fail "$tool ($ver) is configured in mise but not installed"
      elif [[ "$req" == "latest" ]]; then
        warn "$tool $ver is installed via mise (requested version is unpinned: latest)"
      else
        pass "$tool $ver installed (pinned: $req)"
      fi
    fi
  done
else
  fail "mise not found on PATH"
fi

if command -v recalld >/dev/null 2>&1; then
  pass "recalld binary: $(recalld --version 2>&1 | head -n1)"
else
  fail "recalld binary not found on PATH"
fi

if command -v ollama >/dev/null 2>&1; then
  pass "ollama binary: $(ollama --version 2>&1 | head -n1)"
else
  fail "ollama binary not found on PATH"
fi

printf '\n2. Ollama systemd --user socket activation\n'
unit_dir="$HOME/.config/systemd/user"
units=(
  "$unit_dir/ollama-proxy.socket"
  "$unit_dir/ollama-proxy.service"
  "$unit_dir/ollama.service"
)
missing_units=0
for u in "${units[@]}"; do
  if [[ ! -f "$u" ]]; then
    fail "missing unit file: $u"
    missing_units=1
  fi
done
if [[ "$missing_units" -eq 0 ]]; then
  if systemd-analyze --user verify "${units[@]}" >/dev/null 2>&1; then
    pass "systemd-analyze --user verify passed"
  else
    fail "systemd-analyze --user verify reported errors"
  fi
fi

socket_enabled="$(systemctl --user is-enabled ollama-proxy.socket 2>/dev/null || true)"
socket_active="$(systemctl --user is-active ollama-proxy.socket 2>/dev/null || true)"
proxy_active="$(systemctl --user is-active ollama-proxy.service 2>/dev/null || true)"
ollama_active="$(systemctl --user is-active ollama.service 2>/dev/null || true)"

if [[ "$socket_enabled" == "enabled" && "$socket_active" == "active" ]]; then
  pass "ollama-proxy.socket is enabled and active (proxy=$proxy_active, ollama=$ollama_active)"
else
  fail "ollama-proxy.socket state is enabled=${socket_enabled:-unknown}, active=${socket_active:-unknown}"
fi

printf '\n3. Config files, lifecycle hooks & chezmoi sync\n'
recalld_cfg="$HOME/.recalld/config.toml"
if [[ -f "$recalld_cfg" ]]; then
  pass "$recalld_cfg exists"
else
  fail "missing $recalld_cfg"
fi

agy_hooks="$HOME/.gemini/config/hooks.json"
agy_hook_script="$HOME/.gemini/config/scripts/recalld_memory_hook.py"
if [[ -f "$agy_hooks" && -x "$agy_hook_script" ]] && python3 -c '
import json, pathlib, sys
data = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
sys.exit(0 if isinstance(data, dict) and "recalld-memory" in data else 1)
' "$agy_hooks" 2>/dev/null; then
  pass "Antigravity recalld-memory hook configured ($agy_hooks -> $agy_hook_script)"
else
  fail "Antigravity recalld-memory hook missing or invalid ($agy_hooks / $agy_hook_script)"
fi

pi_ext="$HOME/.pi/agent/extensions/recalld-memory.ts"
if [[ -f "$pi_ext" ]]; then
  pass "Pi recalld-memory extension present ($pi_ext)"
else
  fail "missing Pi recalld-memory extension: $pi_ext"
fi

curation_skill="$HOME/.agents/skills/memory-curation/SKILL.md"
if [[ -f "$curation_skill" ]]; then
  pass "memory-curation skill present ($curation_skill)"
else
  fail "missing memory-curation skill: $curation_skill"
fi

if command -v chezmoi >/dev/null 2>&1 && chezmoi source-path >/dev/null 2>&1; then
  managed_files=(
    "$HOME/.config/mise/config.toml"
    "$HOME/.recalld/config.toml"
    "$HOME/.config/systemd/user/ollama-proxy.socket"
    "$HOME/.config/systemd/user/ollama-proxy.service"
    "$HOME/.config/systemd/user/ollama.service"
    "$HOME/.pi/agent/AGENTS.md"
    "$HOME/.gemini/config/AGENTS.md"
    "$HOME/.gemini/config/hooks.json"
    "$HOME/.gemini/config/scripts/recalld_memory_hook.py"
    "$HOME/.pi/agent/extensions/recalld-memory.ts"
    "$HOME/.agents/skills/memory-curation/SKILL.md"
  )
  diff_out="$(chezmoi diff -- "${managed_files[@]}" 2>&1 || true)"
  if [[ -z "$diff_out" ]]; then
    pass "chezmoi matches host for mise, recalld, ollama systemd, agent AGENTS.md, lifecycle hooks, and memory-curation skill"
  else
    fail "chezmoi drift detected in managed recalld/ollama/mise/agent/hook/skill files (run: chezmoi diff)"
    printf '%s\n' "$diff_out" | sed 's/^/    /'
  fi
else
  warn "chezmoi not installed or not initialized; skipped drift check"
fi

printf '\n4. recalld daemon (non-intrusive Unix-socket check_health RPC)\n'
daemon_sock=""
if daemon_status="$(recalld daemon status 2>&1)"; then
  if printf '%s\n' "$daemon_status" | grep -q 'status: ok'; then
    pass "recalld daemon is running (status: ok)"
    daemon_sock="$(printf '%s\n' "$daemon_status" | awk '/^[[:space:]]*socket:/ {print $2; exit}')"
  else
    fail "recalld daemon status did not report ok: $daemon_status"
  fi
else
  fail "recalld daemon is not running (run: recalld daemon start)"
fi

if [[ -n "$daemon_sock" && -S "$daemon_sock" ]]; then
  rpc_check="$(SOCK_PATH="$daemon_sock" python3 -c '
import json, os, socket, struct, sys
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.settimeout(5)
s.connect(os.environ["SOCK_PATH"])
req = json.dumps({"jsonrpc": "2.0", "id": 1, "method": "check_health", "params": None}).encode()
s.sendall(struct.pack(">I", len(req)) + req)
hdr = b""
while len(hdr) < 4:
    chunk = s.recv(4 - len(hdr))
    if not chunk:
        sys.exit("truncated frame header")
    hdr += chunk
length = struct.unpack(">I", hdr)[0]
buf = b""
while len(buf) < length:
    chunk = s.recv(length - len(buf))
    if not chunk:
        sys.exit("truncated frame body")
    buf += chunk
resp = json.loads(buf)
if resp.get("error"):
    print("BAD|rpc error: " + str(resp["error"]))
    sys.exit(0)
res = resp.get("result") or {}
status = res.get("status")
subs = res.get("subsystems") or []
bad = [x.get("name", "?") + "=" + str(x.get("status")) for x in subs if x.get("status") != "ok"]
if status == "ok" and not bad:
    names = ", ".join(x.get("name", "?") for x in subs) or "none"
    print("OK|status=ok, uptime=" + str(res.get("uptimeSecs", "?")) + "s, subsystems=" + names)
else:
    print("BAD|status=" + str(status) + ", bad=" + str(bad))
' 2>&1 || true)"
  if [[ "$rpc_check" == OK\|* ]]; then
    pass "daemon check_health RPC ok (${rpc_check#OK|})"
  else
    fail "daemon check_health RPC failed (${rpc_check#BAD|})"
  fi
fi

printf '\n5. Orca MCP server registration\n'
orca_bin=""
if [[ -n "${ORCA_CLI_COMMAND:-}" && -x "${ORCA_CLI_COMMAND}" ]]; then
  orca_bin="${ORCA_CLI_COMMAND}"
elif command -v orca-ide >/dev/null 2>&1; then
  orca_bin="$(command -v orca-ide)"
fi

if [[ -z "$orca_bin" ]]; then
  warn "Orca CLI not found (set ORCA_CLI_COMMAND or install orca-ide); skipped MCP check"
else
  orca_mcp_json="$("$orca_bin" mcp list --json 2>/dev/null || true)"
  if [[ -z "$orca_mcp_json" ]]; then
    warn "Orca runtime unreachable via $orca_bin mcp list --json; skipped MCP check"
  else
    mcp_check="$(printf '%s' "$orca_mcp_json" | python3 -c '
import json, sys
try:
    data = json.load(sys.stdin)
except Exception as e:
    print(f"WARN|invalid JSON from orca mcp list: {e}")
    sys.exit(0)
if not data.get("ok"):
    print("WARN|orca mcp list returned ok=false")
    sys.exit(0)
servers = (data.get("result") or {}).get("servers") or []
rec = next((s for s in servers if s.get("name") == "recalld"), None)
if rec is None:
    print("FAIL|recalld not found in Orca MCP Settings")
    sys.exit(0)
transport = rec.get("transport", "?")
agents_off = rec.get("agentsOff") or []
enabled_new = bool(rec.get("enabledForNewWorkspaces"))
if not enabled_new or agents_off:
    print(f"WARN|recalld registered (transport={transport}, enabledForNewWorkspaces={enabled_new}, agentsOff={agents_off})")
else:
    print(f"OK|recalld registered (transport={transport}, enabledForNewWorkspaces=True, agentsOff=[])")
' 2>&1 || true)"
    case "$mcp_check" in
      OK\|*)   pass "${mcp_check#OK|}" ;;
      WARN\|*) warn "${mcp_check#WARN|}" ;;
      FAIL\|*) fail "${mcp_check#FAIL|}" ;;
      *)       warn "unexpected orca mcp check output: $mcp_check" ;;
    esac
  fi
fi

if [[ "$QUICK" -eq 1 ]]; then
  printf '\n6. Ollama embedding checks skipped (--quick)\n'
else
  printf '\n6. Ollama model & embedding check (wakes socket)\n'
  if command -v ollama >/dev/null 2>&1 && ollama list 2>/dev/null | awk 'NR>1 {print $1}' | grep -Fxq "$EMBED_MODEL"; then
    pass "ollama model present: $EMBED_MODEL"
  else
    fail "ollama model missing: $EMBED_MODEL (run: ollama pull $EMBED_MODEL)"
  fi

  embed_payload="$(EMBED_MODEL="$EMBED_MODEL" python3 -c 'import json,os; print(json.dumps({"model": os.environ["EMBED_MODEL"], "input": "hello recalld"}))')"
  embed_result="$(curl -fsS --max-time 60 "$OLLAMA_URL/api/embed" -H 'Content-Type: application/json' -d "$embed_payload" 2>/dev/null | python3 -c '
import json, sys
d = json.load(sys.stdin)
embs = d.get("embeddings") or []
print(d.get("model", ""), len(embs[0]) if embs else 0)
' 2>/dev/null || true)"
  if [[ -n "$embed_result" ]]; then
    read -r got_model got_dims <<<"$embed_result"
    if [[ "$got_dims" == "$EMBED_DIMS" ]]; then
      pass "embedding endpoint returned $got_dims dims (model: $got_model)"
    else
      fail "expected $EMBED_DIMS dims from $EMBED_MODEL, got: $embed_result"
    fi
  else
    fail "failed to query $OLLAMA_URL/api/embed"
  fi
fi

printf '\nSummary: %d passed, %d warnings, %d failed\n' "$passes" "$warns" "$fails"
if [[ "$fails" -gt 0 ]]; then
  exit 1
fi

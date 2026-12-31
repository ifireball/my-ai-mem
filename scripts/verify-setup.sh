#!/usr/bin/env bash
# Verify local recalld + socket-activated Ollama setup.
# Usage:
#   ./scripts/verify-setup.sh           # Full check (wakes Ollama + checks recalld /health)
#   ./scripts/verify-setup.sh --quick   # Non-waking check (tools, systemd, chezmoi, daemon)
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
  --quick, --no-wake  Skip checks that wake Ollama or temporarily restart recalld daemon
  -h, --help          Show this help message

Environment overrides:
  EMBED_MODEL          Expected Ollama embedding model (default: embeddinggemma:300m)
  EMBED_DIMS           Expected embedding vector dimensions (default: 768)
  OLLAMA_URL           Ollama base URL (default: http://localhost:11434)
  RECALLD_HEALTH_PORT  Loopback port for temporary recalld serve /health check (default: auto)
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

printf '\n3. Config files & chezmoi sync\n'
recalld_cfg="$HOME/.recalld/config.toml"
if [[ -f "$recalld_cfg" ]]; then
  pass "$recalld_cfg exists"
else
  fail "missing $recalld_cfg"
fi

if command -v chezmoi >/dev/null 2>&1 && chezmoi source-path >/dev/null 2>&1; then
  managed_files=(
    "$HOME/.config/mise/config.toml"
    "$HOME/.recalld/config.toml"
    "$HOME/.config/systemd/user/ollama-proxy.socket"
    "$HOME/.config/systemd/user/ollama-proxy.service"
    "$HOME/.config/systemd/user/ollama.service"
  )
  diff_out="$(chezmoi diff -- "${managed_files[@]}" 2>&1 || true)"
  if [[ -z "$diff_out" ]]; then
    pass "chezmoi matches host for mise, recalld, and ollama systemd files"
  else
    fail "chezmoi drift detected in managed recalld/ollama/mise files (run: chezmoi diff)"
    printf '%s\n' "$diff_out" | sed 's/^/    /'
  fi
else
  warn "chezmoi not installed or not initialized; skipped drift check"
fi

printf '\n4. recalld daemon\n'
daemon_was_running=0
if daemon_status="$(recalld daemon status 2>&1)"; then
  if printf '%s\n' "$daemon_status" | grep -q 'status: ok'; then
    daemon_was_running=1
    pass "recalld daemon is running (status: ok)"
  else
    fail "recalld daemon status did not report ok: $daemon_status"
  fi
else
  fail "recalld daemon is not running (run: recalld daemon start)"
fi

if [[ "$QUICK" -eq 1 ]]; then
  printf '\n5. Live checks skipped (--quick)\n'
else
  printf '\n5. Ollama model & embedding check (wakes socket)\n'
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

  printf '\n6. recalld HTTP /health check\n'
  health_port="${RECALLD_HEALTH_PORT:-}"
  if [[ -z "$health_port" ]]; then
    health_port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
  fi
  serve_pid=""
  serve_log="$(mktemp)"
  cleanup() {
    if [[ -n "$serve_pid" ]] && kill -0 "$serve_pid" 2>/dev/null; then
      kill "$serve_pid" 2>/dev/null || true
      wait "$serve_pid" 2>/dev/null || true
    fi
    rm -f "$serve_log"
    if [[ "$daemon_was_running" -eq 1 ]]; then
      recalld daemon start >/dev/null 2>&1 || true
    fi
  }
  trap cleanup EXIT

  if [[ "$daemon_was_running" -eq 1 ]]; then
    recalld daemon stop >/dev/null 2>&1
  fi

  recalld serve --bind "127.0.0.1:$health_port" >"$serve_log" 2>&1 &
  serve_pid=$!

  health_json=""
  for _ in $(seq 1 40); do
    if ! kill -0 "$serve_pid" 2>/dev/null; then
      break
    fi
    if health_json="$(curl -fsS --max-time 2 "http://127.0.0.1:$health_port/health" 2>/dev/null)"; then
      break
    fi
    sleep 0.25
  done

  if [[ -n "$health_json" ]]; then
    health_check="$(printf '%s' "$health_json" | python3 -c '
import json, sys
d = json.load(sys.stdin)
status = d.get("status")
subs = d.get("subsystems", {})
down = [k for k, v in subs.items() if v.get("status") != "up"]
if status == "healthy" and not down:
    print(f"OK|{len(subs)} subsystems up")
else:
    print(f"BAD|status={status}, down={down}")
')"
    if [[ "$health_check" == OK\|* ]]; then
      pass "recalld serve /health healthy (${health_check#OK|})"
    else
      fail "recalld serve /health unhealthy (${health_check#BAD|})"
    fi
  else
    fail "recalld serve /health did not respond on 127.0.0.1:$health_port"
    if [[ -s "$serve_log" ]]; then
      tail -n 10 "$serve_log" | sed 's/^/    /'
    fi
  fi

  # Stop temporary server and restore daemon right away so summary reflects live state.
  cleanup
  trap - EXIT
  if [[ "$daemon_was_running" -eq 1 ]]; then
    if recalld daemon status >/dev/null 2>&1; then
      pass "recalld daemon restored"
    else
      fail "failed to restore recalld daemon"
    fi
  fi
fi

printf '\nSummary: %d passed, %d warnings, %d failed\n' "$passes" "$warns" "$fails"
if [[ "$fails" -gt 0 ]]; then
  exit 1
fi

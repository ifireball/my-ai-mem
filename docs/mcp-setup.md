# `recalld` MCP Wiring & Tool Permissions (Orca)

This guide documents how `calebevans/recalld` (`v2.2.0`) is registered once in **Orca MCP Settings** so every Orca-launched agent (`pi`, `antigravity`, and any future agent CLI) shares the same local memory store without per-agent MCP config duplication.

## 1. Transport & Lifecycle Decision: Option A (`stdio`)

`recalld` `v2.2.0` supports both MCP over `stdio` (`recalld mcp`) and Streamable HTTP MCP (`recalld serve` on `POST`/`DELETE /mcp`). On a single workstation, **Option A (`stdio`)** is the primary transport:

| Aspect | Option A: `stdio` (`recalld mcp`) — **Active** | Option B: Streamable HTTP (`recalld serve` `/mcp`) |
|---|---|---|
| Storage concurrency | Shares the Unix-socket daemon (`$XDG_RUNTIME_DIR/recalld/recalld.sock`) across all MCP clients | Opens `~/.recalld/data` directly with an exclusive lock (`database is locked by another process`) |
| `recalld ui` compatibility | **Works concurrently** — `recalld ui` connects to the same Unix-socket daemon | **Blocked while serving** — `recalld serve` returns `404` on `/` and `/ui`, and `recalld ui` requires the Unix-socket daemon |
| Daemon lifecycle & RAM | `recalld mcp` auto-starts the Unix-socket daemon on demand (~30 MB RSS resident) | Requires extra `systemd-socket-proxyd` units (`127.0.0.1:7680` → `127.0.0.1:7681`) |
| Ollama idle RAM | 0 MB idle via `ollama-proxy.socket` (wakes on first embed) | 0 MB idle via `ollama-proxy.socket` (wakes on first embed) |

### Verified `--idle-timeout` behavior (`recalld` `v2.2.0`)

- `recalld mcp` does **not** accept an `--idle-timeout` flag (only `-c/--config`, `-d/--data-dir`, `-l/--log-level`).
- `recalld daemon start` accepts `--idle-timeout <minutes>` (or `RECALLD_DAEMON_IDLE_TIMEOUT`), **but** in `v2.2.0` (`src/main.rs`) both `auto_start_daemon` (`spawn_daemon`) and background `recalld daemon start` hardcode `--idle-timeout 0`. Only `recalld daemon start --foreground --idle-timeout <minutes>` applies an idle timeout.
- Because the resident Rust daemon uses ~30 MB RSS and keeps `recalld ui` immediately responsive while Ollama stays at 0 MB idle via `ollama-proxy.socket`, keeping the daemon resident under `recalld mcp` requires no extra `systemd` units for `recalld`.

---

## 2. Register `recalld` Once in Orca MCP Settings

Orca CLI (`v1.4.x`) exposes read-only `orca mcp list [--json]` and manages server definitions through the Orca UI (**Settings → MCP Servers**).

Add one MCP server entry in **Orca Settings → MCP Servers**:

| Field | Value |
|---|---|
| Name | `recalld` |
| Transport | `stdio` (`command`) |
| Command | `/home/<user>/.local/share/mise/shims/recalld` (expanded `~/.local/share/mise/shims/recalld`) |
| Arguments | `mcp` |
| Enabled for new workspaces | Enabled (`true`) |
| Agent exclusions | None (`agentsOff: []`) |

> **Tip:** Pointing directly at the `mise` shim (`~/.local/share/mise/shims/recalld`) guarantees Orca resolves the pinned `recalld` binary even in minimal non-login environments where interactive shell profiles are not sourced.

Verify registration from an Orca terminal (or with `orca-ide` outside an Orca terminal):

```bash
"${ORCA_CLI_COMMAND:-orca-ide}" mcp list --json
```

Expected entry in `result.servers`:

```json
{
  "name": "recalld",
  "transport": "command",
  "agentsOff": [],
  "enabledForNewWorkspaces": true,
  "enabledWorkspaceCount": 0,
  "disabledWorkspaceCount": 0,
  "pluginKey": null
}
```

---

## 3. How Orca Propagates MCP to Installed Agents

Orca MCP Settings is the **single source of truth** — do not duplicate `recalld` into `~/.pi/agent/mcp.json`, `~/.gemini/config/mcp_config.json`, or `chezmoi` unless you also run those CLIs standalone outside Orca.

- **Pi (`pi`):** Orca launches `pi --mode rpc` with its managed extension `~/.config/orca/orca-bot-tools.ts`, which reads the injected server map and calls `pi.registerMcpServer(name, config)`. All 14 `recalld` tools appear as `mcp__recalld__*` (callable directly or through `pi`'s `codemode`).
- **Antigravity (`antigravity` / `agy`):** Orca launches `agy acp` with direct MCP injection (`ORCA_ACP_DIRECT_MCP_AGENT=antigravity`), materializing the server's tool schemas under the session's `mcp/recalld_<hash>/` directory so all 14 tools are callable via `call_mcp_tool`.

### Optional: standalone CLI registration outside Orca

Only needed if you run an agent CLI directly in a plain shell outside Orca:

```bash
# Pi standalone (~/.pi/agent/mcp.json)
pi mcp add recalld -- ~/.local/share/mise/shims/recalld mcp

# Antigravity standalone
agy mcp add recalld ~/.local/share/mise/shims/recalld mcp

# Claude Code standalone
claude mcp add --scope user recalld -- ~/.local/share/mise/shims/recalld mcp
```

---

## 4. Tool Permissions & Safety Gating

### Single-namespace tool surface (`recalld` `v2.2.0`)

With `[namespaces] mode = "single"` in [`templates/recalld/config.toml`](../templates/recalld/config.toml) (see [docs/namespace-taxonomy.md](namespace-taxonomy.md)), `recalld mcp` exposes **14 tools** and hides/refuses `create_namespace`, `delete_namespace`, and `move_memories` at the server layer:

| Tool | `readOnlyHint` | `destructiveHint` | `idempotentHint` | Notes |
|---|:---:|:---:|:---:|---|
| `get_session` | `true` | `false` | `true` | Inspect resolved `default` namespace & backend context |
| `list_memories` | `true` | `false` | `true` | Chronological listing (max `limit: 200`) |
| `list_namespaces` | `true` | `false` | `true` | Lists `default` and its FSRS policy |
| `list_tags` | `true` | `false` | `true` | Returns `tags`, `entities`, `topics`, `emotions` buckets |
| `namespace_stats` | `true` | `false` | `true` | Counts (`memoryCount`, `tombstoneCount`), phases, policy |
| `recall_memories` | `false` | `false` | `false` | Hybrid search; pass `recordAccess: false` for read-only inspection |
| `get_memory` | `false` | `false` | `false` | Fetch by UUID; pass `recordAccess: false` for inspection |
| `find_similar_memories` | `false` | `false` | `false` | Advisory similarity lookup |
| `update_namespace_policy` | `false` | `false` | `true` | Live FSRS policy tuning for `default` |
| `store_memory` | `false` | `true` | `false` | Stores one memory (triggers Ollama embed) |
| `store_memories` | `false` | `true` | `false` | Batch store (up to 100 items) |
| `reinforce_memory` | `false` | `true` | `false` | Explicit FSRS reinforcement (`quality`: `1`–`4`, default `3`) |
| `forget_memory` | `false` | `true` | `true` | Soft-deletes one memory (**leaves a permanent tombstone**) |
| `forget_memories` | `false` | `true` | `true` | Batch soft-delete (**leaves permanent tombstones**) |

> **Note on `destructiveHint: true`:** In `recalld` `v2.2.0`, write/reinforce tools (`store_memory`, `store_memories`, `reinforce_memory`) advertise `destructiveHint: true` alongside `forget_memory` / `forget_memories`.

### Orca runtime permissions (no per-agent overrides required)

- **`delete_namespace` gating:** Already enforced server-side by `[namespaces] mode = "single"` — the tool is neither listed nor callable.
- **Pi (`pi`):** Executes registered MCP tools without per-call approval prompts under Orca.
- **Antigravity (`antigravity`):** Orca launches `agy acp` in auto-approved mode (`--dangerously-skip-permissions` alongside `AGENT_PERMISSION_PRESET_AUTO`), so all 14 single-namespace tools execute silently without prompts.

### If switching to `multi` mode or using prompting CLIs

If you later switch to `[namespaces] mode = "multi"` (which exposes `delete_namespace`) or run a standalone CLI that prompts on `destructiveHint: true`:

- **Standalone Claude Code (`~/.claude/settings.local.json`):** Allow the safe `mcp__recalld__*` tools explicitly and omit `mcp__recalld__delete_namespace` so namespace deletion always prompts.
- **Pi (`pi`):** Pass `--exclude-tools mcp__recalld__delete_namespace` if you want hard client-side exclusion in `multi` mode.

---

## 5. Verification & Cross-Agent Smoke Test

Run the repository verification script (checks `mise` pins, Ollama socket activation, `chezmoi` sync, `recalld` daemon `check_health` RPC, Orca MCP registration, and embeddings):

```bash
./scripts/verify-setup.sh --quick   # non-waking (skips Ollama embed check)
./scripts/verify-setup.sh           # full check (wakes Ollama via socket)
```

To verify end-to-end cross-agent behavior manually:

1. **Confirm idle Ollama socket (optional):**
   ```bash
   systemctl --user stop ollama-proxy.service
   systemctl --user is-active ollama-proxy.socket ollama-proxy.service ollama.service
   # Expected: active / inactive / inactive
   ```
2. **Store from Agent 1 (e.g. Antigravity in Orca):** Call `store_memory` without `namespace` using tags from [docs/namespace-taxonomy.md](namespace-taxonomy.md). Confirm `ollama-proxy.service` and `ollama.service` flip to `active` automatically on first embed.
   - *Hygiene tip:* Because `forget_memory` leaves permanent tombstones in `recalld` `v2.2.0` (`tombstoneCount` is only reclaimed by `delete_namespace`), smoke-test with a genuinely useful durable memory rather than a throwaway test record.
3. **Recall & reinforce from Agent 2 (e.g. Pi in Orca):** In a `pi` chat launched by Orca, verify all 14 `recalld` tools are visible, call `recall_memories` to retrieve the stored memory ID, and call `reinforce_memory` (`quality: 3`). Confirm zero approval prompts and increased `stability`.
4. **Verify `recalld ui` visualization:**
   ```bash
   recalld ui --no-open
   ```
   Open the printed loopback URL (`http://127.0.0.1:<port>/?t=<token>`), and confirm the sidebar reports `read-only · daemon connected` and `Memory map` displays the stored memory under `default`.

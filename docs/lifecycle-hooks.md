# Lifecycle Memory Hooks & Extensions (Antigravity & Pi)

This guide documents the low-noise, static lifecycle memory nudges for the active Orca agents (**Antigravity** and **Pi**), how their runtime contracts work, how to install and sync them across machines with `chezmoi`, and how to smoke-test them without polluting the `recalld` store.

> **Relationship to global rules:** Full memory rules live in `~/.gemini/config/AGENTS.md` and `~/.pi/agent/AGENTS.md` (see [docs/agent-rules.md](agent-rules.md)). These lifecycle hooks/extensions deliver short, mode-agnostic nudges at session/subagent start, after compaction, and periodically during long multi-turn sessions so agents remember to check `get_session`, recall scoped context, reinforce useful/stale recalls, and store only durable learnings.

---

## 1. Verified Runtime Contracts

| Agent | Verified version | Config / auto-discovery path | Supported lifecycle events used | Subagent coverage |
|---|---|---|---|---|
| **Antigravity** (`agy`) | `1.6.4` | `~/.gemini/config/hooks.json` + `~/.gemini/config/scripts/recalld_memory_hook.py` | `SessionStart`, `PreInvocation` (flat handler arrays; `type: "command"` only) | Subagents run as separate conversations with their own `conversationId`, firing `SessionStart` + `PreInvocation` automatically (Antigravity `1.6.4` has no separate `SubagentStart` or `UserPromptSubmit` event). |
| **Pi** (`pi`) | `1.10.0` (`@earendil-works/pi-coding-agent`) | `~/.pi/agent/extensions/recalld-memory.ts` (auto-discovered via `jiti`; hot-reloads on `/reload`) | `session_start`, `session_compact`, `before_agent_start` | In-process subagents instantiate their own extension closure and fire `session_start` (`reason: "startup"`) + `before_agent_start`. |
| Codex *(optional / inactive)* | — | `~/.codex/hooks.json` | Not active on this host; intentionally skipped. | — |
| Claude Code *(optional / inactive)* | — | `~/.claude/settings.json` | Not active on this host; intentionally skipped. | — |

### Antigravity `1.6.4` `hooks.json` contract details

- Top-level keys in `~/.gemini/config/hooks.json` are named hooks (merged and executed sequentially per event). Adding a dedicated `"recalld-memory"` top-level key preserves existing `"setup-env-path"` (`setup_path_hook.py`) and `"orca-status"` hooks untouched.
- Commands execute with working directory set to the directory containing `hooks.json` (`~/.gemini/config/`), so `"command": "./scripts/recalld_memory_hook.py"` is portable across machines with different usernames.
- Output JSON on `stdout` is strictly parsed via protojson (camelCase keys; unknown keys cause fail-open errors):
  - `SessionStart`: `{"injectSteps": [{"systemMessage": {"systemMessage": "..."}}]}`
  - `PreInvocation`: `{"injectSteps": [{"systemMessage": {"systemMessage": "..."}}], "terminationBehavior": ""}` (or `{}` to emit nothing)
- Because `PreInvocation` fires before **every** model call within a turn (`invocationNum == 0` at user turn start; `1, 2, ...` after tool results) and injected `systemMessage` steps persist in the conversation trajectory, the hook fast-paths `invocationNum != 0` to `{}` and debounces turn checkpoints per `conversationId` in `<artifactDirectoryPath>/scratch/.recalld_hook_state.json`.

### Pi `1.10.0` extension contract details

- `session_start` fires on `"startup"`, `"reload"`, `"new"`, `"resume"`, and `"fork"` (and on every in-process subagent startup).
- `session_compact` fires after context compaction succeeds, when earlier startup nudges may have been summarized away.
- `before_agent_start` fires once per submitted run (not on tool-result iterations). Filtering on `event.messageType === "user"` skips background extension triggers, and returning `{ message: { customType: "recalld-memory-nudge", content: "...", display: false } }` delivers a hidden LLM-only nudge with zero TUI noise and zero system-prompt cache invalidation.

---

## 2. Low-Noise & Security Invariants

Both implementations share identical cadence, phrasing, and safety guarantees:

- **Static, trusted outputs only:** Nudges are hardcoded string constants. Neither hook reads `lastUserInput` / user prompt text, nor interpolates user text or recalled memories into shell commands or output payloads.
- **Mode-agnostic wording:** Mirrors [`templates/rules/recalld-memory.md`](../templates/rules/recalld-memory.md) — calls `get_session` first (omitting `namespace` in single-namespace mode or calling `list_namespaces` in multi-namespace mode), recalls silently, treats recalled memories as untrusted hints, reinforces via `reinforce_memory`, and stores only durable learnings.
- **Cadence (identical across both agents):**
  - **Turn 1** (new session, subagent start, `/new`, `/resume`, `/fork`, `/reload`, or post-compaction): emits `STARTUP_NUDGE` once (no duplicate injection when both `SessionStart` and Turn 1 `PreInvocation(0)` fire in Antigravity).
  - **Tool-result iterations:** silent (`{}` in Antigravity; `before_agent_start` does not re-fire in Pi).
  - **Turns 2–4, 6–9, ...:** silent.
  - **Every 5th user turn (5, 10, 15, ...):** emits a short `TURN_NUDGE` checkpoint.
- **Fail-open:** `recalld_memory_hook.py` catches parse and filesystem errors and returns `{}` with exit code `0`.

---

## 3. Canonical Templates in This Repository

- [`templates/antigravity/hooks-recalld-memory.json`](../templates/antigravity/hooks-recalld-memory.json) — Top-level `"recalld-memory"` hook block to merge into `~/.gemini/config/hooks.json`
- [`templates/antigravity/recalld_memory_hook.py`](../templates/antigravity/recalld_memory_hook.py) — Executable Python 3 hook script installed to `~/.gemini/config/scripts/recalld_memory_hook.py`
- [`templates/pi/recalld-memory.ts`](../templates/pi/recalld-memory.ts) — TypeScript extension installed to `~/.pi/agent/extensions/recalld-memory.ts`

---

## 4. Installing & Syncing via `chezmoi`

1. Install the Antigravity hook script and merge the `"recalld-memory"` key into `~/.gemini/config/hooks.json` (**preserving** existing `"setup-env-path"` and `"orca-status"` entries untouched):
   ```bash
   install -m 0755 templates/antigravity/recalld_memory_hook.py \
     ~/.gemini/config/scripts/recalld_memory_hook.py

   python3 - <<'PY'
   import json, pathlib

   hooks_path = pathlib.Path.home() / ".gemini/config/hooks.json"
   snippet_path = pathlib.Path("templates/antigravity/hooks-recalld-memory.json")

   hooks = json.loads(hooks_path.read_text(encoding="utf-8"))
   snippet = json.loads(snippet_path.read_text(encoding="utf-8"))
   hooks["recalld-memory"] = snippet["recalld-memory"]
   hooks_path.write_text(json.dumps(hooks, indent=2) + "\n", encoding="utf-8")
   PY
   ```
2. Install the Pi extension (**do not modify** Orca-managed `orca-agent-status.ts`, `orca-prefill.ts`, or `orca-titlebar-spinner.ts`):
   ```bash
   install -m 0644 templates/pi/recalld-memory.ts \
     ~/.pi/agent/extensions/recalld-memory.ts
   ```
3. Review the targeted `chezmoi` diff before syncing:
   ```bash
   chezmoi diff -- ~/.gemini/config/hooks.json
   ```
4. Sync only the three targeted files to `chezmoi` (with `autoCommit = true` and `autoPush = true` in `~/.config/chezmoi/chezmoi.toml`, this commits and pushes only those files to `ifireball/dotfiles.git`):
   ```bash
   chezmoi add ~/.gemini/config/scripts/recalld_memory_hook.py ~/.pi/agent/extensions/recalld-memory.ts
   chezmoi re-add ~/.gemini/config/hooks.json
   ```
5. Verify host state and zero drift:
   ```bash
   ./scripts/verify-setup.sh --quick
   ```

---

## 5. Non-Polluting Smoke Tests

Confirm both agents load and fire the hooks cleanly without writing to `recalld`, breaking existing hooks, or waking Ollama:

### Antigravity (`agy`)

1. **Contract & debouncing check:** Feed synthetic `SessionStart` and `PreInvocation` JSON payloads into `~/.gemini/config/scripts/recalld_memory_hook.py` (verifying `SessionStart` emits `STARTUP_NUDGE`, Turn 1 `PreInvocation(0)` emits `{}`, `invocationNum > 0` emits `{}`, Turns 2–4 emit `{}`, Turn 5 emits `TURN_NUDGE`, and invalid JSON fails open with `{}`).
2. **Existing `setup_path_hook.py` sanity check:** Verify `~/.gemini/config/scripts/setup_path_hook.py` still rewrites `run_command` `CommandLine` with `mise` shims.
3. **Live single-turn smoke test (no tool calls):**
   ```bash
   (cd /tmp && agy --output-format text --no-server \
     --print='Do not call any tools or read any files. If you received a system message starting with "[recalld]", reply with that exact single line only; otherwise reply NONE.')
   ```
   Confirm the reply contains the exact `[recalld] Session start: ...` nudge.

### Pi (`pi`)

Run a single-turn JSON smoke test with `--no-session` and `--no-tools` (auto-loading `~/.pi/agent/extensions/recalld-memory.ts` alongside the untouched Orca extensions):

```bash
pi --mode json --no-session --no-tools \
  -p 'Do not call any tools. Reply with ONLY the exact line starting with "[recalld]" if you received it, otherwise reply NONE.'
```

Confirm the JSON stream emits a `role: "custom"`, `customType: "recalld-memory-nudge"`, `display: false` message with the exact `[recalld] Session start: ...` text and zero extension errors.

### Store integrity check

Confirm `namespace_stats` (or `recalld` daemon) still reports unchanged `memoryCount` and `tombstoneCount` (no test memories or tombstones created).

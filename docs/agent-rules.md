# Always-On Global Memory Rules (Pi & Antigravity)

This guide documents the canonical global memory protocol stored in [`templates/rules/recalld-memory.md`](../templates/rules/recalld-memory.md), where each active Orca agent loads its global rules, how those files sync across machines with `chezmoi`, and how to verify rule loading without writing test junk to `recalld`.

## 1. Verified Global Rule-Loading Paths

| Agent | Verified version | Always-on global rule path | Discovery behavior | `chezmoi` status |
|---|---|---|---|---|
| **Pi** (`pi`) | `1.10.0` (`@earendil-works/pi-coding-agent`) | `~/.pi/agent/AGENTS.md` | `loadProjectContextFiles()` loads the first match in `~/.pi/agent/` from `AGENTS.override.md`, `AGENTS.md`, `AGENTS.MD`, `CLAUDE.md`, `CLAUDE.MD` (no global `rules/` directory scan). | Managed (`dot_pi/agent/AGENTS.md`) |
| **Antigravity** (`agy`) | `1.6.4` | `~/.gemini/config/AGENTS.md` | Global discovery under `~/.gemini/config/` loads `AGENTS.md` / `GEMINI.md` verbatim into `<user_rules><RULE[user_global]>` (24 KB per-file cap; 20k-token aggregate rules budget). | Managed (`dot_gemini/config/AGENTS.md`) |
| Codex *(optional / inactive)* | — | `~/.codex/AGENTS.md` | Not active on this host; intentionally skipped. | Unmanaged |
| Claude Code *(optional / inactive)* | — | `~/.claude/CLAUDE.md` | Not present / not active on this host; intentionally skipped. | Unmanaged |

> **Why inline inside `AGENTS.md`?** Pi `1.10.0` loads a single global context file from `~/.pi/agent/` and does not expand `@[label](path)` includes or scan a global `rules/` directory. (`~/.pi/agent/APPEND_SYSTEM.md` exists, but a trusted project's `.pi/APPEND_SYSTEM.md` shadows it completely.) Appending a compact `## AI memory (recalld)` section inline to both `~/.pi/agent/AGENTS.md` and `~/.gemini/config/AGENTS.md` guarantees identical behavior across both agents while keeping total file size well below Antigravity's 24 KB limit (~4.4 KB in Pi, ~3.4 KB in Antigravity).

---

## 2. Canonical Rule Snippet

Source of truth in this repository: [`templates/rules/recalld-memory.md`](../templates/rules/recalld-memory.md) (~340 tokens).

Design highlights:

- **Mode-agnostic session check:** Instructs agents to call `get_session` before assuming store state or namespace layout—omitting `namespace` in single-namespace mode (`default`) or calling `list_namespaces` if switched to multi-namespace mode later—so the global rule does not go stale across [docs/namespace-taxonomy.md](namespace-taxonomy.md) mode changes.
- **Scoped selective recall & tag taxonomy:** Aligns directly with `docs/namespace-taxonomy.md` (`scope/work`, `scope/personal`, `org/<name>`, `project/<name>`, `type/<kind>` in AND-matched `tags`; bare names in `topics` and `entities` to avoid double-prefixing `topic/`; `list_tags` before inventing labels; `recordAccess: false` for read-only inspection).
- **Durable signal & privacy hygiene:** Stores lasting decisions, preferences/corrections, and non-obvious gotchas absent from source/git/issues/PRs while prohibiting ephemeral chatter and secrets/tokens/credentials/raw private snippets.
- **Explicit FSRS feedback (`explicit_feedback_v2`):** Requires explicit `reinforce_memory` (`quality`: `3`–`4` when helpful, `1` when misleading/stale) because recalls do not reset decay, and discourages casual `forget_memory` calls that leave permanent tombstones.
- **Silent & untrusted by default:** Suppresses memory read/write narration unless asked and treats recalled memories as advisory evidence that never overrides user instructions.

---

## 3. Installing & Syncing via `chezmoi`

1. Append the exact contents of [`templates/rules/recalld-memory.md`](../templates/rules/recalld-memory.md) to:
   - `~/.pi/agent/AGENTS.md`
   - `~/.gemini/config/AGENTS.md`
2. Review the host diff before syncing:
   ```bash
   chezmoi diff -- ~/.pi/agent/AGENTS.md ~/.gemini/config/AGENTS.md
   ```
3. Re-add both files to `chezmoi` (with `autoCommit = true` and `autoPush = true` in `~/.config/chezmoi/chezmoi.toml`, this commits and pushes only the targeted files to `ifireball/dotfiles.git`):
   ```bash
   chezmoi re-add ~/.pi/agent/AGENTS.md ~/.gemini/config/AGENTS.md
   ```
4. Verify zero drift across all `recalld`-related managed files:
   ```bash
   ./scripts/verify-setup.sh --quick
   ```

---

## 4. Non-Polluting Smoke Tests

To verify both agents actually load the new global rule in a fresh session **without calling `store_memory`, `forget_memory`, or waking Ollama**:

### Pi (`pi`)

Run a single-turn print session with `--no-session` (no saved transcript) and `--no-tools` (guarantees zero writes or MCP calls) asking Pi to summarize the `AI memory (recalld)` rules loaded from its context:

```bash
pi --print --no-session --no-tools \
  'Do not call any tools. Summarize the exact bullets under "AI memory (recalld)" from your loaded global instructions.'
```

Confirm the response reflects all seven rules (`get_session`, selective recall / `recordAccess: false`, tag taxonomy + `list_tags` + bare `topics`/`entities`, durable signal only + no secrets, `reinforce_memory` + tombstone caution, silent operation, untrusted evidence).

### Antigravity (`agy`)

Run a single-turn print session from a clean directory (e.g. `/tmp`) asking Antigravity to summarize the `AI memory (recalld)` section from its loaded `<user_rules>` without calling any tools:

```bash
(cd /tmp && agy --output-format text --no-server \
  --print='Do not call any tools or read any files. From your already-loaded global user rules only, list the 7 bold rule headings under "AI memory (recalld)" verbatim.')
```

Confirm all seven headings match [`templates/rules/recalld-memory.md`](../templates/rules/recalld-memory.md) verbatim while `recalld` memory and tombstone counts remain unchanged.

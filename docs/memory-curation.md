# Memory Curation Skill (`memory-curation`)

This guide documents the mode-agnostic [`memory-curation`](../templates/skills/memory-curation/SKILL.md) skill for explicit maintenance of the local `recalld` store—auditing/pruning stale or low-value memories, consolidating duplicates, re-filing across tags or namespaces, and tuning FSRS decay policies—along with its verified host discovery path, `chezmoi` sync, and non-polluting smoke tests.

---

## 1. Verified Skill Discovery Paths (Antigravity & Pi)

Empirically verified on this host against both active Orca agents:

| Agent | Verified version | Discovered user skill paths | Notes |
|---|---|---|---|
| **Antigravity** (`agy`) | `1.6.4` | `~/.agents/skills/<name>/SKILL.md` **and** `~/.gemini/config/skills/<name>/SKILL.md` | Natively discovers `~/.agents/skills/` both inside Orca and standalone (`--no-server`); ignores `~/.pi/agent/skills/`. |
| **Pi** (`pi`) | `1.10.0` (`@earendil-works/pi-coding-agent`) | `~/.agents/skills/<name>/SKILL.md` **and** `~/.pi/agent/skills/<name>/SKILL.md` | Loads `~/.agents/skills/` as trusted user resources (`package-manager.js` / `trust-manager.js`) whenever a file-reading tool (e.g. `read`) is enabled; ignores `~/.gemini/config/skills/`. |
| Codex / Claude Code *(optional / inactive)* | — | `~/.agents/skills/<name>/SKILL.md` (Agent Skills standard) | Automatically covered by the shared `~/.agents/skills/` install without extra copies. |

**Single shared install path:** `~/.agents/skills/memory-curation/SKILL.md`

Installing once under `~/.agents/skills/` serves both Antigravity and Pi with zero file duplication, zero symlinks, and a single `chezmoi`-managed target (`dot_agents/skills/memory-curation/SKILL.md`).

---

## 2. Skill Design Highlights

Source of truth in this repository: [`templates/skills/memory-curation/SKILL.md`](../templates/skills/memory-curation/SKILL.md).

- **Mode-agnostic:** Always calls `get_session` first and detects whether `move_memories` / `create_namespace` / `delete_namespace` are present. In single-namespace mode (`[namespaces] mode = "single"`), omits `namespace` and re-files via structured tags + `supersedes`; in multi-namespace mode, calls `list_namespaces` and allows `move_memories` across namespaces.
- **Read-only by default:** Passes `recordAccess: false` to `recall_memories`, `get_memory`, and `find_similar_memories` during audits, and requires **explicit user confirmation** before any mutation (`forget_memory`, `forget_memories`, `move_memories`, `update_namespace_policy`, `store_memory`, or `reinforce_memory`).
- **Tombstone hygiene (`recalld` v2.2.0):** Warns that `forget_memory` / `forget_memories` leave permanent tombstones that decay sweeps never reclaim (only `delete_namespace` reclaims them, unavailable in single-namespace mode). Prefers `supersedes` for corrections/re-tagging and `reinforce_memory(quality: 1)` to accelerate decay of stale entries without tombstoning.
- **Duplicate consolidation awareness:** Accounts for `find_similar_memories(mode: "scan")` sampling limits (up to 200 records / 11 neighbors per source) and single-UUID `supersedes` semantics.

---

## 3. Installing & Syncing via `chezmoi`

1. Install the template into the shared skills directory:
   ```bash
   install -d -m 0755 ~/.agents/skills/memory-curation
   install -m 0644 templates/skills/memory-curation/SKILL.md \
     ~/.agents/skills/memory-curation/SKILL.md
   ```
2. Add the file to `chezmoi` (with `autoCommit = true` and `autoPush = true` in `~/.config/chezmoi/chezmoi.toml`, this commits and pushes to `ifireball/dotfiles.git`):
   ```bash
   chezmoi add ~/.agents/skills/memory-curation/SKILL.md
   ```
3. Verify host state and zero drift:
   ```bash
   ./scripts/verify-setup.sh --quick
   ```

---

## 4. Non-Polluting Smoke Tests

Confirm both agents discover `memory-curation` at `~/.agents/skills/memory-curation/SKILL.md` without calling `recalld` or waking Ollama:

### Antigravity (`agy`)

```bash
(cd /tmp && agy --output-format text --no-server \
  --print='Do not call any tools or read any files. From your Available skills list only, say YES or NO for memory-curation and print its exact path and description if present.')
```

### Pi (`pi`)

Enable `--tools read` (required for Pi to inject `<available_skills>`), while instructing the model not to call tools:

```bash
(cd /tmp && pi --print --no-session --tools read \
  'Do not call any tools or read any files. From your <available_skills> list only, say YES or NO for memory-curation and print its exact <location> path if present.')
```

### Store integrity check

Confirm `namespace_stats` still reports unchanged `memoryCount` and `tombstoneCount` (no test writes or tombstones created).

# Namespace Strategy, Tag Taxonomy & FSRS Decay Policy

This document defines the memory organization and FSRS decay configuration for local `calebevans/recalld` (`v2.2.0`).

## 1. Architecture Decision: Single-Namespace Mode

We run `recalld` in **single-namespace mode** (`[namespaces] mode = "single"` in [`templates/recalld/config.toml`](../templates/recalld/config.toml) / `~/.recalld/config.toml`) and organize memories using a **structured tag taxonomy** rather than splitting memories across `project-*` / `topic-*` namespaces and per-directory `.recalld.toml` files.

### Why single-namespace + tags first

- **One recall call finds everything relevant:** Agents do not have to guess which project or topic namespaces to query, nor issue separate `recall_memories` calls for `default` plus each project.
- **Cross-project graph auto-linking:** `recalld` auto-links similar memories within a namespace. Keeping everything in `default` lets related tooling, workflow, and architecture facts link across projects naturally.
- **Zero `.recalld.toml` drift across checkouts and Orca worktrees:** Repositories live under both `~/src/<host>/<org>/<repo>` (`ghq` layout) and `~/orca/workspaces/<repo>/<worktree>`. Single-namespace mode avoids maintaining per-directory config files across both trees.
- **Namespaces are not access controls:** As `recalld` itself reports (`namespacesAreAccessControls: false`), namespaces only partition storage and decay policies. Tagging with `scope/work` and `scope/personal` keeps provenance explicit and supports auditing or migrating to isolated namespaces/stores later if needed.

### Verified `recalld` v2.2.0 single-namespace behavior

Verified against `calebevans/recalld` `v2.2.0` (`src/mcp/single_namespace.rs`):

- `create_namespace`, `delete_namespace`, and `move_memories` are **hidden** from MCP `tools/list` (14 tools exposed instead of 17) and **refused** if called.
- Passing any `namespace` other than `"default"`, `allNamespaces: true` (on `list_tags`), or `sameNamespace: false` (on `find_similar_memories`) is **rejected** with an error.
- Any ancestor `.recalld.toml` specifying a namespace other than `default` is **ignored with a `WARN` log**, and `get_session` always resolves `default`.
- The HTTP API and `recalld-cli` are unaffected by `[namespaces] mode = "single"`. Any pre-existing non-`default` namespaces remain untouched on disk (and trigger a startup warning if they hold live memories).

---

## 2. Structured Tag Taxonomy

Because every MCP memory lives in `default`, consistent tags and structured labels carry the organizational hierarchy.

### Canonical plain `tags` namespaces

| Prefix | Purpose | Examples |
|---|---|---|
| `scope/` | Work vs. personal provenance (for filtering and future leakage audits) | `scope/work`, `scope/personal` |
| `org/` | Organization, GitHub/GitLab owner, or team boundary | `org/ifireball`, `org/fullsend-ai`, `org/konflux-ci` |
| `project/` | Repository or project-specific decisions, architecture, and gotchas | `project/my-ai-mem`, `project/fullsend`, `project/handbook` |
| `type/` | Kind of memory being stored | `type/user-profile`, `type/preference`, `type/decision`, `type/gotcha`, `type/project`, `type/feedback`, `type/people`, `type/reference`, `type/achievement` |
| `topic/` | Cross-cutting tools, technologies, hobbies, or non-project research (see auto-derived label note below) | `topic/mise`, `topic/git`, `topic/rust`, `topic/ai-memory`, `topic/ebiten` |

### Auto-derived tags (`entities`, `topics`, `emotions`)

In `recalld` `v2.2.0` (`src/model/constants.rs`, `src/model/validation.rs`), structured metadata fields on `store_memory` / `store_memories` are automatically lowercased and merged into the tag index with fixed prefixes:

| `store_memory` field | Derived tag prefix | Purpose |
|---|---|---|
| `entities: [...]` | `entity/<lowercased>` | Named people, tools, services, products, repos (used for search boost and entity graph links) |
| `topics: [...]` | `topic/<lowercased>` | Subject/domain keywords and non-project research areas |
| `emotions: [...]` | `emotion/<lowercased>` | Optional emotional tone (rarely needed for engineering notes) |

**Important `topic/` convention (avoid double-prefixing):**

- On **`store_memory`**, pass bare topic names in `topics: ["mise", "git"]` rather than `topics: ["topic/mise"]` (which would become `topic/topic/mise`). Passing `topics: ["mise"]` both populates the structured `topics` field (returned even in compact recall!) **and** indexes `topic/mise` in the tag index.
- On **`list_tags`**, `recalld` returns four separate buckets: `tags`, `entities`, `topics`, and `emotions`. Plain tags with slashes like `scope/work`, `org/ifireball`, `project/my-ai-mem`, and `type/decision` stay in `tags`. Derived buckets strip their `entity/`, `topic/`, and `emotion/` prefixes so the returned names can be passed straight back to `store_memory` or `recall_memories`.
- On **`recall_memories`**, pass bare names to `entities`, `topics`, and `emotions` (e.g. `topics: ["mise"]`), and full slash-tags to `tags` (e.g. `tags: ["project/my-ai-mem", "type/decision"]`).
- On **`list_memories`**, only `tags` and `entities` filters exist (no `topics` parameter), so filter by topic there using `tags: ["topic/<name>"]`.

### Example `store_memory` payloads

**Shared tooling preference (cross-project):**

```json
{
  "summary": "Manage local CLI tools via mise first; every git commit requires DCO Signed-off-by before agent attribution trailers",
  "tags": ["scope/work", "scope/personal", "type/preference"],
  "entities": ["mise", "git"],
  "topics": ["tooling", "dco"]
}
```

**Project-specific architectural decision:**

```json
{
  "summary": "my-ai-mem uses recalld single-namespace mode with structured tags and default decayRateMultiplier=2.0",
  "tags": ["scope/personal", "org/ifireball", "project/my-ai-mem", "type/decision"],
  "entities": ["recalld", "my-ai-mem"],
  "topics": ["ai-memory", "fsrs"]
}
```

**Personal interest / non-project research:**

```json
{
  "summary": "Notes on Ebiten fixed-timestep game loop tuning on Wayland",
  "tags": ["scope/personal", "type/reference"],
  "entities": ["Ebiten", "Wayland"],
  "topics": ["gamedev", "go"]
}
```

---

## 3. Filtering Semantics & Hard Limits

### Filtering behavior

- **`list_tags` first:** Before inventing a new `project/*`, `org/*`, `type/*`, or `topic/*` label, call `list_tags` to reuse existing names and prevent vocabulary drift.
- **`recall_memories`:**
  - `tags` is **AND-matched** (a memory must carry *all* specified tags).
  - `entities`, `topics`, and `emotions` filter by derived labels (pass unprefixed names).
  - `timeRangeStart` / `timeRangeEnd` apply a **soft relevance boost**, not a hard filter.
  - `compact: true` (default) returns `id`, `summary`, `fullText`, `entities`, and `topics`; pass `compact: false` to inspect `tags`, `score`, `phase`, `strength`, timestamps, and graph neighbors (`depth: 1..3`).
  - Do not pass `namespace` in single-namespace mode.
- **`list_memories`:**
  - Returns newest-first memories without semantic search.
  - `tags` and `entities` are AND-matched; `timeRangeStart` / `timeRangeEnd` are **hard filters**.
  - `limit` defaults to `50`, max `200` (larger values are rejected, not clamped).

### Verified `recalld` v2.2.0 limits (`src/model/constants.rs`)

All length limits are measured in **UTF-8 bytes**, not characters:

| Field | Max items | Max size per item | Notes |
|---|---:|---:|---|
| `summary` | 1 | 2,000 bytes | Required, non-empty |
| `fullText` | 1 | 1,048,576 bytes (1 MiB) | Measured on raw text before JSON escaping |
| `tags` | 64 | 128 bytes | Allowed alphabet: `[a-z0-9/_.:-]` |
| `entities` | 32 | 121 bytes | Reserves 7 bytes for `entity/` prefix |
| `topics` | 32 | 122 bytes | Reserves 6 bytes for `topic/` prefix |
| `emotions` | 32 | 120 bytes | Reserves 8 bytes for `emotion/` prefix |
| `store_memories` batch | 100 | — | Memories per batch call |
| `list_memories.limit` | 200 | — | Default `50`; >200 rejected |
| `list_tags.limit` | 500 | — | Per bucket; default `50` |

---

## 4. FSRS Decay Settings & Explicit-Feedback Lifecycle

### How decay works in `recalld` v2.2.0

Each memory starts with stability `S = initialStability` (in days) and decays along the FSRS v4.5 power-law curve (`src/decay/fsrs.rs`):

$$R(t, S) = \left(1 + \frac{19}{81} \cdot \frac{t / M}{S}\right)^{-0.5}$$

where `t` is elapsed days since last reinforcement (or creation) and `M` is `effectiveDecayRateMultiplier` (`0.0` disables decay). Phase transitions happen at:

| Phase | Retrievability `R` | What is retained |
|---|---|---|
| **Full** | `R > 0.70` | `summary`, `fullText`, embeddings, graph edges |
| **Summary** | `0.30 < R <= 0.70` | `summary` kept; `fullText` dropped |
| **Ghost** | `0.05 < R <= 0.30` | Only metadata and graph edges remain; `summary` dropped |
| **Deleted** | `R <= 0.05` | Eligible for deletion on sweep |
| **Permastore** | `S > 1500` days | Permanently exempt from decay sweeps |

All namespaces created on `recalld` `v2.2.0` use the **`explicit_feedback_v2`** lifecycle: simply returning a memory from `recall_memories` does **not** reset its decay clock. Only explicit `reinforce_memory` calls (rating `1`–`4`, default `3` = Good) grow stability and extend lifetime.

### Active `default` namespace policy

Per-namespace policies live persistently inside `~/.recalld/data` (`meta.db`), **not** in TOML config files. Our `default` namespace policy is configured as:

| Parameter | Value | Rationale |
|---|---|---|
| `initialStability` | `3.7145` days | Keeps FSRS v4.5 `w2` ("Good") baseline unchanged |
| `decayRateMultiplier` | `2.0` | 2× slower decay — matches upstream guidance for durable reference/preference stores |
| `defaultDifficulty` | `5.0` | Built-in FSRS midpoint |
| `desiredRetention` | `0.9` | Built-in target retention |
| `phaseThresholds` | `0.70 / 0.30 / 0.05` | Built-in Full / Summary / Ghost boundaries |
| `permastoreThreshold` | `1500.0` days | Built-in (~4.1 years stability) |

**Unreinforced lifetime comparison (`initialStability = 3.7145`, default phase thresholds):**

| `decayRateMultiplier` | Full → Summary (`R = 0.70`) | Summary → Ghost (`R = 0.30`) | Ghost → Delete (`R = 0.05`) | Use case |
|---:|---:|---:|---:|---|
| `0.5` | ~8.2 days | ~80.1 days | ~8.6 years | Ephemeral / scratch notes |
| `1.0` (built-in) | ~16.5 days | ~160.1 days | ~17.3 years | High-churn defaults |
| **`2.0` (active `default`)** | **~33.0 days** | **~320.2 days** | **~34.6 years** | **Durable shared + project knowledge** |
| `0.0` | Never | Never | Never | Decay disabled |

Because `decayRateMultiplier = 2.0` gives an unreinforced memory ~1 month with full text and ~10.5 months as a summary, useful facts survive gaps between project visits without accumulating stale noise forever — and any memory reinforced once via `reinforce_memory` lasts substantially longer.

### Inspecting or tuning the live policy

Inspect current policy and derived `daysUntilSummary` / `daysUntilGhost` via MCP `list_namespaces` or `namespace_stats`. Update live via MCP `update_namespace_policy`:

```json
{
  "initialStability": 3.7145,
  "decayRateMultiplier": 2.0
}
```

> **Note (`recalld` v2.2.0):** `update_namespace_policy` works in single-namespace mode (targeting `default` with `namespace` omitted) and applies immediately without restarting the daemon. Setting `decayRateMultiplier` to `null` reverts a namespace to inherit `[decay].decay_rate_multiplier` from `~/.recalld/config.toml`.

---

## 5. Global Gitignore & `chezmoi` Sync

Even though single-namespace mode does not place `.recalld.toml` files on the host, `.recalld.toml` is ignored globally so any future or temporary per-directory config never shows up as untracked in Git:

- `~/.gitconfig`:
  ```ini
  [core]
  	excludesfile = ~/.config/git/ignore
  ```
- `~/.config/git/ignore`:
  ```gitignore
  .recalld.toml
  ```
- Synced to `chezmoi` (`ifireball/dotfiles.git`):
  - `~/.config/git/ignore`
  - `~/.gitconfig`
  - `~/.recalld/config.toml`

Verify global ignore resolution with:

```bash
git check-ignore -v .recalld.toml
```

---

## 6. Switching Back to Multi-Namespace Mode (Optional Future Path)

If you later want separate FSRS decay rates per project/topic or hard namespace partitioning:

1. **Enable multi mode** in `~/.recalld/config.toml` (and sync via `chezmoi`):
   ```toml
   [namespaces]
   mode = "multi"
   ```
   New `recalld mcp` sessions immediately expose `create_namespace`, `delete_namespace`, and `move_memories`.

2. **Create namespaces explicitly in `~/.recalld/data`:**
   - Recommended naming convention: `default`, `project-<name>`, `topic-<name>`.
   - Valid name rule (`src/model/validation.rs`): **1–64 ASCII bytes** matching `^[a-zA-Z0-9_-]{1,64}$` (no `/`, `.`, or spaces, because names map to directory names on disk).
   - Call MCP `create_namespace` before storing — `.recalld.toml` sets the session default (`get_session`) but **does not auto-create** missing namespaces (`store_memory` returns `NamespaceNameNotFound`).

3. **Migrate existing memories by tag:**
   - Query candidate IDs with `list_memories(tags: ["project/<name>"])` (or `["scope/work"]`, `["topic/<name>"]`) and move them with `move_memories`.

4. **Place `.recalld.toml` files (optional session defaults):**
   - Verified discovery rules (`src/config/loader.rs`, `src/main.rs`):
     - `recalld` canonicalizes `cwd` and walks up parent-by-parent to the **nearest `.recalld.toml`**.
     - **Closest file wins completely** (no merging across multiple ancestor `.recalld.toml` files).
     - `namespace` is required; invalid files log a `WARN` and fall back to `"default"`.
     - Optional TOML sections replace the corresponding global section wholesale, **and** when `recalld mcp` connects to an already-running daemon (`try_daemon_connection`), only `default_namespace` and `timezone` are passed to `McpBridge`. Keep `.recalld.toml` to `namespace = "..."` only (see [`templates/recalld/project.recalld.toml`](../templates/recalld/project.recalld.toml)).
   - Recommended host placement pattern if using multi mode:
     - **Orca worktrees:** place one file at `~/orca/workspaces/<repo>/.recalld.toml` so every current and future worktree of `<repo>` inherits the namespace without adding files inside Git working trees.
     - **`ghq` clones (`~/src`):** place org-level defaults at `~/src/<host>/<org>/.recalld.toml`, overriding individual repos at `~/src/<host>/<org>/<repo>/.recalld.toml` (already ignored via `~/.config/git/ignore`).

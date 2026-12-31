# my-ai-mem

Cross-agent, cross-machine local-first AI memory setup and tooling.

## Contents

- [docs/setup-recalld-ollama.md](docs/setup-recalld-ollama.md) — Local `recalld` + socket-activated Ollama (`embeddinggemma:300m`) setup and verification guide
- [docs/namespace-taxonomy.md](docs/namespace-taxonomy.md) — Single-namespace mode (`[namespaces] mode = "single"`), structured tag taxonomy, FSRS decay policy, global gitignore, and multi-mode migration guide
- [docs/mcp-setup.md](docs/mcp-setup.md) — Orca MCP registration (`stdio` via `mise` shim), cross-agent propagation (`pi` and `antigravity`), tool permissions, and verification workflow
- [docs/agent-rules.md](docs/agent-rules.md) — Always-on global memory protocol for Pi (`~/.pi/agent/AGENTS.md`) and Antigravity (`~/.gemini/config/AGENTS.md`), `chezmoi` sync, and non-polluting smoke tests
- [docs/lifecycle-hooks.md](docs/lifecycle-hooks.md) — Low-noise static lifecycle memory nudges for Antigravity (`~/.gemini/config/hooks.json`) and Pi (`~/.pi/agent/extensions/recalld-memory.ts`), `chezmoi` sync, and smoke tests
- [docs/memory-curation.md](docs/memory-curation.md) — Mode-agnostic `memory-curation` maintenance skill (`~/.agents/skills/memory-curation/SKILL.md`), verified Antigravity & Pi discovery paths, `chezmoi` sync, and smoke tests
- [docs/session-end-extractor-eval.md](docs/session-end-extractor-eval.md) — Evaluation of optional session-end memory extraction (lifecycle hooks vs. scheduled Orca automation vs. Phase 3 pipeline; deferred to `#20`)
- [scripts/verify-setup.sh](scripts/verify-setup.sh) — Non-intrusive verification script for `mise` pins, Ollama socket activation, `chezmoi` drift, `recalld` daemon `check_health` RPC, Orca MCP registration, and embeddings (`--quick` skips waking Ollama)
- `templates/antigravity/hooks-recalld-memory.json` — Portable `"recalld-memory"` top-level hook entry for `~/.gemini/config/hooks.json`
- `templates/antigravity/recalld_memory_hook.py` — Static, debounced `SessionStart` / `PreInvocation` hook script for Antigravity
- `templates/mise/tools.toml` — Global `mise` tool entries for `recalld` and `ollama`
- `templates/pi/recalld-memory.ts` — Lightweight Pi extension injecting hidden (`display: false`) startup, subagent, compaction, and periodic turn nudges
- `templates/recalld/config.toml` — Sanitized `~/.recalld/config.toml` template (configured with `[namespaces] mode = "single"`)
- `templates/recalld/project.recalld.toml` — Optional per-directory `.recalld.toml` reference template for multi-namespace mode
- `templates/rules/recalld-memory.md` — Canonical concise `## AI memory (recalld)` global rule snippet for agent `AGENTS.md` files
- `templates/skills/memory-curation/SKILL.md` — Mode-agnostic `memory-curation` skill for explicit auditing, pruning, deduplication, re-filing, and FSRS decay tuning
- `templates/systemd/user/` — `systemd --user` socket-activation units for idle-shutdown Ollama (`ollama-proxy.socket`, `ollama-proxy.service`, `ollama.service`)

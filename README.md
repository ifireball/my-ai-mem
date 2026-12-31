# my-ai-mem

Cross-agent, cross-machine local-first AI memory setup and tooling.

## Contents

- [docs/setup-recalld-ollama.md](docs/setup-recalld-ollama.md) — Local `recalld` + socket-activated Ollama (`embeddinggemma:300m`) setup and verification guide
- [docs/namespace-taxonomy.md](docs/namespace-taxonomy.md) — Single-namespace mode (`[namespaces] mode = "single"`), structured tag taxonomy, FSRS decay policy, global gitignore, and multi-mode migration guide
- [scripts/verify-setup.sh](scripts/verify-setup.sh) — Non-intrusive verification script for `mise` pins, Ollama socket activation, `chezmoi` drift, `recalld` daemon `check_health` RPC, and embeddings (`--quick` skips waking Ollama)
- `templates/mise/tools.toml` — Global `mise` tool entries for `recalld` and `ollama`
- `templates/recalld/config.toml` — Sanitized `~/.recalld/config.toml` template (configured with `[namespaces] mode = "single"`)
- `templates/recalld/project.recalld.toml` — Optional per-directory `.recalld.toml` reference template for multi-namespace mode
- `templates/systemd/user/` — `systemd --user` socket-activation units for idle-shutdown Ollama (`ollama-proxy.socket`, `ollama-proxy.service`, `ollama.service`)

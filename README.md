# my-ai-mem

Cross-agent, cross-machine local-first AI memory setup and tooling.

## Contents

- [docs/setup-recalld-ollama.md](docs/setup-recalld-ollama.md) — Local `recalld` + socket-activated Ollama (`embeddinggemma:300m`) setup and verification guide
- `templates/mise/tools.toml` — Global `mise` tool entries for `recalld` and `ollama`
- `templates/recalld/config.toml` — Sanitized `~/.recalld/config.toml` template
- `templates/systemd/user/` — `systemd --user` socket-activation units for idle-shutdown Ollama (`ollama-proxy.socket`, `ollama-proxy.service`, `ollama.service`)

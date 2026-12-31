# Local `recalld` + Ollama Embedding Setup

This guide documents the local Fedora GNOME setup for `calebevans/recalld` backed by a socket-activated local Ollama embedding model (`embeddinggemma:300m`, 768 dimensions).

## 1. Install Binaries via `mise`

Install native `recalld` (which bundles both `recalld` with the embedded `recalld ui` web dashboard and `recalld-cli`) and `ollama` globally via `mise`:

```bash
mise use -g github:calebevans/recalld@2.2.0
mise use -g ollama@0.40.26
```

See [templates/mise/tools.toml](../templates/mise/tools.toml) for the corresponding `[tools]` entries.

## 2. Ollama `systemd --user` Socket Activation (0 MB Idle RAM)

Instead of running Ollama continuously at login, a `systemd --user` socket listens on `127.0.0.1:11434` and wakes Ollama on demand via `/usr/lib/systemd/systemd-socket-proxyd`:

- [`templates/systemd/user/ollama-proxy.socket`](../templates/systemd/user/ollama-proxy.socket) — listens on `127.0.0.1:11434` (the only unit enabled at login, via `WantedBy=sockets.target`).
- [`templates/systemd/user/ollama.service`](../templates/systemd/user/ollama.service) — runs `%h/.local/share/mise/shims/ollama serve` on internal `OLLAMA_HOST=127.0.0.1:11435` with `OLLAMA_KEEP_ALIVE=5m` and `StopWhenUnneeded=yes`.
- [`templates/systemd/user/ollama-proxy.service`](../templates/systemd/user/ollama-proxy.service) — `Requires=ollama.service` / `After=ollama.service`, polls `http://127.0.0.1:11435/api/version` in `ExecStartPre` until ready, then forwards connections with `--exit-idle-time=15m`.

Install and enable only the socket unit:

```bash
mkdir -p ~/.config/systemd/user
cp templates/systemd/user/ollama-proxy.socket \
   templates/systemd/user/ollama-proxy.service \
   templates/systemd/user/ollama.service \
   ~/.config/systemd/user/

systemctl --user daemon-reload
systemd-analyze --user verify \
  ~/.config/systemd/user/ollama-proxy.socket \
  ~/.config/systemd/user/ollama-proxy.service \
  ~/.config/systemd/user/ollama.service
systemctl --user enable --now ollama-proxy.socket
```

When idle for 15 minutes, `ollama-proxy.service` exits cleanly and `StopWhenUnneeded=yes` immediately stops `ollama.service`, returning RAM usage to 0 MB while `ollama-proxy.socket` continues listening on `127.0.0.1:11434`.

## 3. Pull `embeddinggemma:300m`

```bash
ollama pull embeddinggemma:300m
ollama list
```

> **Note (Ollama v0.40.x dual-stack IPv6 quirk):** On networks with a global IPv6 address where IPv6 traffic to Cloudflare R2 is unreachable, Ollama v0.40.17–v0.40.26 may fail during blob download with `connect: network is unreachable` due to upstream issue [ollama/ollama#19841](https://github.com/ollama/ollama/issues/19841) (`checkedDialer` only dials `ips[0]` without falling back to IPv4). Pulling once via an IPv4-only `HTTPS_PROXY` (or updating once PR `#19846` ships) resolves the pull; runtime embeddings are strictly local over `127.0.0.1:11434`.

Verify 768-dimensional embeddings over the socket-activated listener:

```bash
curl -fsS http://localhost:11434/api/embed \
  -d '{"model":"embeddinggemma:300m","input":"hello recalld"}' \
  | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d.get("model"), len(d["embeddings"][0]))'
```

## 4. Configure `recalld`

Copy the sanitized configuration template to `~/.recalld/config.toml`:

```bash
mkdir -p ~/.recalld
cp templates/recalld/config.toml ~/.recalld/config.toml
```

See [templates/recalld/config.toml](../templates/recalld/config.toml). For single-namespace mode (`[namespaces] mode = "single"`), the structured tag taxonomy, and FSRS decay policy tuning, see [docs/namespace-taxonomy.md](namespace-taxonomy.md).

## 5. Run & Verify `recalld`

Run the bundled verification script at any time:

```bash
./scripts/verify-setup.sh          # full check (wakes Ollama to verify embeddings; never restarts recalld)
./scripts/verify-setup.sh --quick  # non-waking check (tools, systemd, chezmoi, daemon check_health RPC)
```

Or run the checks manually:

- **Unix-socket daemon** (used by `recalld mcp` and `recalld ui`; see [docs/mcp-setup.md](mcp-setup.md) for Orca MCP wiring):
  ```bash
  recalld daemon start
  recalld daemon status
  ```
- **Embedded local web UI** (Memory Map, Decay scrubber, Explore, Timeline, Health, Search):
  ```bash
  recalld ui            # opens browser on a free loopback port
  recalld ui --no-open  # prints tokenized loopback URL
  ```
- **HTTP server** (exclusive lock on `~/.recalld/data`, so stop the daemon first if running standalone HTTP):
  ```bash
  recalld daemon stop && recalld serve
  curl -fsS http://127.0.0.1:7680/health
  ```
  > **Note (`recalld` v2.2.0):** `recalld-cli` talks to the HTTP server (not the Unix-socket daemon), and in `v2.2.0` `recalld-cli` requests `/v1/*` paths while `recalld serve` mounts routes at the root (`/health`, `/namespaces`, `/memories`). Use `recalld daemon status` for the daemon, `recalld ui` for interactive inspection, or `curl http://127.0.0.1:7680/health` for HTTP health checks.

## 6. Desktop Monitoring & Dotfiles Sync

- **SysD Manager** Flatpak (`io.github.plrigaux.sysd-manager`) provides a GUI to inspect and toggle user systemd units (`ollama-proxy.socket`, `ollama-proxy.service`, `ollama.service`) and view journal logs:
  ```bash
  flatpak install flathub io.github.plrigaux.sysd-manager
  ```
- **Sync with `chezmoi`**:
  ```bash
  chezmoi re-add ~/.config/mise/config.toml
  chezmoi add \
    ~/.recalld/config.toml \
    ~/.config/systemd/user/ollama-proxy.socket \
    ~/.config/systemd/user/ollama-proxy.service \
    ~/.config/systemd/user/ollama.service
  ```

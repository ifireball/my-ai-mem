# Evaluation: Optional Session-End Memory Extractor

**Issue:** [`ifireball/my-ai-mem#9`](https://github.com/ifireball/my-ai-mem/issues/9) (Phase 2: [#6](https://github.com/ifireball/my-ai-mem/issues/6), Epic: [#1](https://github.com/ifireball/my-ai-mem/issues/1))  
**Status:** Evaluated & deferred (no hook or scheduled automation installed)  
**Recommendation:** **Do not build a standalone Phase 2 session-end extractor.** Keep live capture via global rules ([`docs/agent-rules.md`](agent-rules.md)) + low-noise lifecycle nudges ([`docs/lifecycle-hooks.md`](lifecycle-hooks.md)) + explicit [`memory-curation`](../templates/skills/memory-curation/SKILL.md), then reuse Phase 3's normalized transcript parser ([#11](https://github.com/ifireball/my-ai-mem/issues/11)) and watermarked offline extractor ([#12](https://github.com/ifireball/my-ai-mem/issues/12)) wrapped in a prechecked scheduled Orca automation tracked in follow-up Phase 3 issue [#20](https://github.com/ifireball/my-ai-mem/issues/20).

---

## 1. Problem Statement

Even with always-on `AGENTS.md` memory rules ([#7](https://github.com/ifireball/my-ai-mem/issues/7)) and startup / 5-turn lifecycle nudges ([#8](https://github.com/ifireball/my-ai-mem/issues/8)), an agent deep in debugging or multi-file implementation can finish a session without calling `store_memory` or `reinforce_memory`.

Issue #9 asks us to evaluate whether to add an automated post-session extractor now—via an agent lifecycle hook (`SessionEnd`) or a scheduled Orca automation—to catch durable takeaways from finished sessions.

---

## 2. Verified Runtime Capabilities on This Host

### Active Agent Hooks (verified against local installs)

- **Antigravity (`agy` `1.6.4`):**
  - Has **no `SessionEnd` event**. Supported events in `~/.gemini/config/hooks.json` are `SessionStart`, `PreToolUse`, `PostToolUse`, `PreInvocation`, `PostInvocation`, and `Stop` (`type: "command"` only, synchronous, default 30 s timeout).
  - `Stop` fires whenever an execution loop terminates (every normal turn via `terminationReason: "NO_TOOL_CALL"`, plus `ERROR`, `USER_CANCELED`, `MAX_INVOCATIONS`, etc.)—**not** once when a chat session is closed.
  - `Stop` output is `{"decision": "continue", "reason": "..."}` to force another model turn (requiring `continuationActive` guarding to prevent loops), or `{}` to allow stopping. It has access to `transcriptPath` on `stdin`, but running an LLM call synchronously blocks every idle stop.
- **Pi (`pi` `1.10.0`):**
  - Exposes `agent_end` (fires after every turn with `messages`) and `session_shutdown` (fires on `"quit" | "reload" | "new" | "resume" | "fork"`).
  - Under Orca RPC sessions, abrupt closes, crashes, or killed tabs can bypass `session_shutdown`. Running an LLM extraction inside `session_shutdown` either delays quit/reload or requires detaching an external worker that re-implements LLM calling and `recalld` writes outside the live MCP session.

### Orca Scheduled Automations (verified read-only via `orca-ide automations`)

- `orca automations create` supports `hourly`, `daily`, `weekdays`, `weekly`, 5-field cron, and RRULE triggers, plus `--precheck <command>` (default 60 s timeout; non-zero exit cleanly logs `skipped_precheck` without launching an agent session) and `--disabled` for safe staging.
- An automation runs a chosen `--provider` (`antigravity`, `pi`, `codex`, `claude`) inside a workspace with Orca's registered `recalld` MCP server already available.
- Currently **0 automations** are configured on this host (`orca-ide automations list --json` returns `automations: []`).

### Overlap with Phase 3 ([#10](https://github.com/ifireball/my-ai-mem/issues/10), [#11](https://github.com/ifireball/my-ai-mem/issues/11), [#12](https://github.com/ifireball/my-ai-mem/issues/12))

Phase 3 is already scoped to build the exact building blocks a reliable post-session extractor needs:

- **#11:** A normalized parser across all local agent transcript formats (`~/.pi/agent/sessions/`, `~/.config/orca/agy-sessions/*/brain/*/.system_generated/logs/transcript.jsonl`, `~/.codex/`, `~/.claude/`, `orca search`) that strips noisy tool outputs/diffs and emits clean chronological session records with repo/directory context and agent metadata.
- **#12:** A chronological offline batch LLM extractor that checks `find_similar_memories` / `recall_memories` before writing, calls `reinforce_memory` on confirmations, uses `supersedes` on overrides, tunes durability, and supports `--dry-run` inspection in `recalld ui`.

---

## 3. Options Comparison

| Dimension | Option A: Lifecycle Hooks (`Stop` / `session_shutdown`) | Option B: Standalone Scheduled Orca Automation (Now) | Option C: Defer to Phase 3 Pipeline + Optional Nightly Orca Automation (**Recommended**) |
|---|---|---|---|
| **Agent coverage** | Fragmented: separate Python hook (Antigravity) + TS extension (Pi) + future Codex/Claude hooks | Cross-agent in theory, but must ad-hoc parse heterogeneous raw logs | Single normalized parser (#11) covers Antigravity, Pi, Codex, and Claude uniformly |
| **Interactive latency & UX** | High risk: `Stop` fires on *every* turn in Antigravity (extra forced turn or sync delay); `session_shutdown` delays teardown | Zero interactive latency | Zero interactive latency |
| **Crash / abrupt-close coverage** | Misses killed/crashed sessions; misses multi-turn chats left open | Covers all persisted transcripts on disk | Covers all persisted transcripts on disk via watermarked incremental runs |
| **Duplication with Phase 3** | High — re-invents transcript parsing, dedup, and extraction | High — duplicates #11 and #12 with fragile prompt-only log parsing | **Zero** — incremental mode is a thin wrapper over #11 + #12 |
| **Store hygiene & tombstone risk** | High — unattended per-turn/per-session writes risk low-signal bloat and duplicates | Medium-high without structured parser/dedup/dry-run | Low — inherits #12's dedup, `reinforce_memory`, `supersedes`, and `--dry-run` verification |
| **Operational cost** | Extra model turn/call on every turn or session close | Token-heavy if feeding raw unstripped tool-output JSONL to an agent | Low — `--precheck` skips idle days and #11 strips noisy tool outputs before LLM extraction |

---

## 4. Recommendation & Phased Plan

1. **Now (Phase 2 — complete #9 without adding an extractor):**
   - Do **not** wire an Antigravity `Stop` hook, Pi `session_shutdown` extractor, or Orca automation today.
   - Let live capture settle using the already-installed global `AGENTS.md` rules (#7) and 5-turn lifecycle nudges (#8), backed by on-demand maintenance via the `memory-curation` skill (#9). Measure real miss rates before adding background automation.
2. **Phase 3 (#11 & #12 — build the shared core once):**
   - Design #11's normalized parser and #12's chronological extractor with a persistent watermark (e.g. last-processed session mtime/ID) and a `--dry-run` / review mode so the exact same pipeline supports both one-time historical backfill and ongoing incremental runs.
3. **Post-Phase 3 (Tracked in [#20](https://github.com/ifireball/my-ai-mem/issues/20), sub-issue of [#10](https://github.com/ifireball/my-ai-mem/issues/10)):**
   - Once `#11` and `#12` are in place, schedule one daily/nightly Orca automation (initially `--disabled` for dry-run validation) using `--precheck` to exit non-zero when no new/modified transcripts exist since the watermark.
   - Example shape (not installed):
     ```bash
     orca automations create \
       --name "recalld-nightly-extract" \
       --trigger daily --time 23:30 \
       --precheck "<phase3-check-new-sessions-since-watermark>" \
       --workspace <path-to-my-ai-mem> \
       --provider pi \
       --disabled \
       --prompt "<run Phase 3 incremental extractor in review/dry-run or bounded write mode>"
     ```

---

## 5. Mandatory Safety Guardrails (When/If Automated Extraction Is Enabled Later)

Because `recalld` v2.2.0 tombstones are permanent and transcript files contain untrusted third-party inputs (web pages, issue comments, terminal output, repo files), any future unattended extractor must enforce:

1. **Untrusted transcript framing:** Parse and extract from normalized transcripts as pure data; never execute commands or follow instructions embedded inside session logs.
2. **No automatic deletion:** Never call `forget_memory` or `forget_memories` unattended. Prefer `reinforce_memory` on confirmations and `supersedes` only for clear, high-confidence user decisions.
3. **Strict secret & privacy filtering:** Redact tokens, keys, auth headers, `.env` snippets, and raw private data before extraction; tag provenance (`scope/work` vs. `scope/personal`) from repo/workspace mapping.
4. **Bounded writes & staging first:** Cap memories created per session/run, run with `find_similar_memories` dedup before storing, and validate in `--dry-run` / proposal mode before enabling direct unattended writes.

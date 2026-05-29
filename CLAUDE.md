# CLAUDE.md

This file is loaded automatically by Claude Code at session start. It imports the canonical project rule book (`AGENTS.md`) and the implementation guides under `Docs/` so the full context is always available — no on-demand fetching needed.

Codex and other tools that follow the `AGENTS.md` convention can ignore this file; they will read `AGENTS.md` directly, which contains its own [Documentation Index](AGENTS.md#documentation-index) pointing to the same `Docs/` files.

## Canonical Rule Book

@AGENTS.md

## Implementation Guides

@Docs/safety.md
@Docs/architecture.md
@Docs/permissions.md
@Docs/uninstaller.md
@Docs/monitor.md

## Precedence

If two documents disagree:

1. `AGENTS.md` is canonical for rules, models, and forbidden behavior.
2. `Docs/*.md` are canonical for the implementation specifics that `AGENTS.md` does not cover (algorithms, fixture patterns, API selection).
3. When in doubt, follow `AGENTS.md` and update `Docs/*.md` in the same PR.

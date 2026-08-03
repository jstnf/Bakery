# Bakery

Simulator-farm tooling for agent-driven iOS/iPadOS validation.

- `bin/farm` — admin CLI (dedicated CoreSimulator device set; headless boots via baguette).
- `skills/simulator-farm/` — the skill agents load to drive and validate on the farm.

## Usage

1. `bin/farm up` — creates/boots the three headless devices (idempotent);
   `bin/farm status --json` for UDIDs.
2. Build once for the simulator, then `bin/farm install <path/to/.app>` and
   `bin/farm launch <bundle-id>` (all roles, or name roles to narrow).
3. Dispatch one agent per device, building each prompt from
   `skills/simulator-farm/references/agent-contract.md` — fill every
   placeholder, trim nothing.

Watch it live: `bin/farm serve` → http://localhost:8421/farm.

The skill is globally invocable via `~/.claude/skills/simulator-farm`
(symlink to `skills/simulator-farm/`).

Findings that govern the skill's claims (rotation, recording, parallel drive):
`docs/findings/2026-08-02-headless-smoke.md`.

Design: `docs/superpowers/specs/2026-08-02-simulator-farm-design.md`.

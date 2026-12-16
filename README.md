# Bakery

Simulator-farm tooling for agent-driven iOS/iPadOS validation.

- `bin/farm` — admin CLI (dedicated CoreSimulator device set; headless boots via baguette).
- `skills/simulator-farm/` — the skill agents load to drive and validate on the farm.

## Usage

1. `bin/farm up` — creates/boots the three headless devices (idempotent);
   `bin/farm status --json` for UDIDs. `bin/farm up duo` also creates an
   iPhone Duo (iOS 27.2) driven with `bin/farm fold duo closed|open|tall`;
   it needs baguette >= 0.6.
2. Build once for the simulator, then `bin/farm install <path/to/.app>` and
   `bin/farm launch <bundle-id>` (all roles, or name roles to narrow).
3. Authenticated state is copied, never re-created: `bin/farm clone <role>`
   duplicates a device with its keychain (`--to <farm>` crosses farms), and
   `bin/farm tag <target> authed=<service>` records what it holds so agents
   can read it out of `bin/farm status --json`.
4. Dispatch one agent per device, building each prompt from
   `skills/simulator-farm/references/agent-contract.md` — fill every
   placeholder, trim nothing.

Watch it live: `bin/farm serve` → http://localhost:8421/farm.

The skill is globally invocable via `~/.claude/skills/simulator-farm`
(symlink to `skills/simulator-farm/`).

Findings that govern the skill's claims (rotation, recording, parallel drive):
`docs/findings/2026-08-02-headless-smoke.md`. Measured latency, `simctl
clone` behavior, and two corrections to earlier field reports:
`docs/findings/2026-08-24-farm-latency-and-clone.md`.

The iPhone Duo role, baguette 0.6.0's foldable support, and the upgrade from
0.1.85: `docs/findings/2026-12-16-baguette-060-and-duo.md`.

Design: `docs/superpowers/specs/2026-08-02-simulator-farm-design.md`.

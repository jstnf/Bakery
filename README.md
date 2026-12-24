# Bakery

Simulator-farm tooling for agent-driven iOS/iPadOS validation.

- `bin/farm` — admin CLI (dedicated CoreSimulator device set; headless boots via baguette).
- `bin/farm-slim` — switches a simulator's unneeded background services off, by
  UDID, in a farm or out of one. Its list, `bin/farm-slim-labels.tsv`, is the
  default profile of [simslim](https://github.com/MobAI-App/simslim) (MIT);
  simslim itself is not used.
- `skills/simulator-farm/` — the skill agents load to drive and validate on the farm.

## Usage

1. `bin/farm up` — creates/boots the three headless devices (idempotent);
   `bin/farm status --json` for UDIDs. `bin/farm boot <target…>` boots only
   the named ones. `bin/farm up duo` also creates an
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

Devices are slim by default: about a third of a stock simulator's processes and
memory. `FARM_STOCK=1` on the command that creates or clones one makes it
stock, `bin/farm slim on|off <target>` changes one from its next boot, and
`bin/farm slim status` reads a booted one back.

One boot, shutdown, create or clone runs at a time on the whole Mac, whatever
the farm, with a gap after each boot and shutdown (`lib/turn.sh`). A tool that
boots simulators of its own joins the same queue:

```bash
bin/farm-slim on <udid>          # before every boot
bin/farm locked boot -- baguette boot --udid <udid>
```

Not `simctl boot`: Xcode 27's Device Hub can take the input of a simulator it
starts, which then ignores baguette's touches and key presses. `baguette boot`
takes the input back; `baguette heal --udid <udid>` does it on one already
booted, and restarts its home screen.

Tests: `tests/slim-smoke.sh`, `tests/turn-smoke.sh`, `tests/lib-smoke.sh` and
`tests/farm-args-smoke.sh` create no simulators; most of the others do.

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

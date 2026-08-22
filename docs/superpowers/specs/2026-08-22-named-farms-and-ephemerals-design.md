# Named Farms & Ephemeral Devices — Design

**Date:** 2026-08-22
**Status:** Approved (brainstorm complete)

## Problem

The farm is a single hardcoded 3-role matrix (`iphone`/`ipad`/`small`) in one
device set (`~/Library/Developer/BaguetteFarm`). Three needs have outgrown it:

1. **Burst capacity** — agents want to spin up extra devices (more of the same
   role for parallel throughput, or new device types for coverage) during a
   validation pass.
2. **Farm naming** — multiple farms must be able to coexist and be
   distinguishable everywhere (simctl output, serve web view, logs). Today
   device names (`farm-iphone`) collide across sets by design, forcing the
   serve pre-flight's UDID dance.
3. **Storage** — the set is already at 12 GB; adding devices without a
   cleanup story fills the disk.

## Decisions (from brainstorm)

- Extra devices serve **both throughput and coverage**.
- Topology is **standing core + ephemeral burst**: the trio is always ready;
  agents add ephemerals for a pass and they are deleted afterward.
- Farms are **named, multiple coexisting** (a farm per project/session).
- Cleanup **deletes ephemerals only**. Standing devices are never deleted or
  erased by any automatic path; only explicit `reset` touches them.

## Design

### Farm identity

- A farm is a name. `FARM=<name>` (env var, default `bakery`) selects it.
- Device set path is always derived: `~/Library/Developer/Farms/<name>`.
  `FARM_DEVICE_SET` is retired as a user-facing knob.
- Farm names validate against `^[a-z0-9][a-z0-9-]*$` (they compose into
  device names). Invalid names are refused before any simctl call.
- Device names carry the farm prefix: `<farm>-<role>` for standing,
  `<farm>-<role>-<n>` for ephemerals (`bakery-iphone`, `scratch-iphone-2`).
  Cross-farm name collisions are eliminated at the source; the serve
  pre-flight keeps its UDID comparison as a second line of defense.
- `farm farms` lists existing farms (scan `~/Library/Developer/Farms/*`)
  with device counts and states.

### Migration

`simctl` cannot rename devices, so the old set is not preserved: a one-time
step deletes `~/Library/Developer/BaguetteFarm` (reclaims ~12 GB) and
`farm up` builds `Farms/bakery` fresh with prefixed names. Cost: one cold
boot and loss of accumulated on-device state (test detritus). All
`BaguetteFarm` references in the skill, agent contract, and auto-memory are
updated in the same change.

### Role catalog

One data table in the script replaces the `devicetype_for` /
`reference_points_for` case statements:

| role   | device type                     | reference points (portrait) |
|--------|---------------------------------|------------------------------|
| iphone | iPhone-17-Pro                   | 402x874                      |
| ipad   | iPad-Pro-13-inch-M5-12GB        | 1032x1376                    |
| small  | iPhone-16e                      | 390x844                      |

Coverage grows by adding rows. A row REQUIRES measured reference points (the
tap geometry gate keys on them); the measurement procedure is documented next
to the table: boot one device of the type, read the `describe-ui` root frame
in portrait, record `WxH`.

The **standing matrix** is the trio (`iphone`, `ipad`, `small`), identical
for every farm. Per-farm matrices are out of scope (YAGNI; revisit only if a
non-trio farm becomes real).

### Ephemerals

- Definition is structural, not tracked state: an ephemeral is **any device
  in the set whose name is not a standing-matrix name**. No manifest.
- `farm add <role> [N]` (N default 1) creates and boots N ephemerals of any
  catalog role. Instance numbers start at 2 and take the lowest free integer
  (first burst iPhone is `bakery-iphone-2`; a non-standing coverage role also
  starts at 2: `bakery-promax-2`).
- `add` prints `{name, role, udid, state}` per device; `--json` for agents.

### Command surface

```
up                              create/boot standing matrix (idempotent, unchanged semantics)
down [--clean]                  shutdown all; --clean sweeps ephemerals first
reset                           delete everything in the set, recreate standing (nuclear clean)
status [--json]                 adds tier column (standing/ephemeral); JSON adds farm, tier
farms                           list farms under ~/Library/Developer/Farms
add <role> [N] [--json]         create + boot ephemerals
rm <instance…>                  shutdown + delete named ephemerals; REFUSES standing devices
clean                           delete all ephemerals in the farm; loud about what it deleted; exit 0 when none
udid <target>                   target = role | instance | full name | (unchanged output)
tap <target> <x> <y> […]        target = role | instance | full name | raw UDID;
                                role parsed from the name so instances inherit the geometry gate
install/launch/terminate […]    no explicit targets now means EVERY device in the farm
                                (standing + ephemeral)
serve [--detach|--stop]         unchanged; messages name the farm
```

### Cleanup contract

- **Agents that `add` must `rm` what they added** — success or failure. The
  agent contract gains this obligation: record created instance names, `rm`
  them at pass end. Agents use targeted `rm`, never `clean`, because two
  agents may burst concurrently in the same farm.
- **`farm clean` is the session-end sweep** run by the orchestrator once no
  agent is mid-pass; it catches ephemerals leaked by crashed/interrupted
  agents.
- **`farm down --clean`** is the natural end-of-session call.
- Steady-state disk = standing trio per farm. More farms cost more, but only
  via deliberate `farm up`, never drift.

### Serve / ports

Default port 8421 for every farm; `FARM_PORT` for a second concurrent server.
No port registry or hashing — coexisting farms are not automatically
concurrently *served* farms, and the existing UDID pre-flight already
adjudicates contested ports. Its messages gain the farm name
(`port 8421 is serving farm 'scratch', not 'bakery'`).

### Error handling

- Unknown role → error lists the catalog.
- `rm` of a standing device or unknown instance → refuse with reason.
- Invalid farm name → refuse before any simctl call.
- `add` on a farm with no standing devices works (creates the set) but warns
  that `farm up` hasn't run — makes a typo'd `FARM=bakeryy` visible instead
  of silently building a parallel farm.
- `clean`/`rm` shutdown-before-delete and tolerate already-shutdown devices.

### Scale honesty (skill text)

The verified parallel-safety claim is three devices at tap-scale workloads.
Burst farms of 6–8 devices are outside verified territory: expected to work
by the same mechanism (distinct UDIDs, per-device commands) but unverified.
First anomaly → re-run the device solo before reporting, same as today.

## Documentation updates

- simulator-farm skill: new set path, prefixed names, `add`/`rm`/`clean`/
  `farms`, agent cleanup obligation, scale-honesty note.
- Agent contract: device-set placeholder, cleanup obligation.
- Auto-memory pointer (`simulator-farm.md`) after implementation.

## Testing

- `tests/farm-lifecycle-smoke.sh` against a throwaway farm (`FARM=smoketest`):
  `up` → `add iphone 2` → status shows tiers → `rm` one → `clean` sweeps the
  other → `farms` lists it → delete the smoketest set. Creates real
  simulators, so manual/opt-in like the existing concurrency smokes.
- Fast no-simulator checks of pure logic: name→role parsing and farm-name
  validation via `udid`/`tap` argument paths on a nonexistent farm, asserting
  error text.

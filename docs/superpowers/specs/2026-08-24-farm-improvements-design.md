# Farm improvements — state durability, UI control, timed capture

Design date: 2026-08-24.

Source: two session handoff documents, both written by sessions that drove
named farms for multiple days —
`2026-08-24-simulator-farm-feedback.md` (an app's header redesign
session, `FARM=work`, ~15 subagents) and
`2026-08-24-simulator-farm-feedback-handoff.md` (the same app's page redesign
branch, on a second farm, Tasks 8–20). Twenty raw items dedupe into the four themes below.

Every mechanism this spec relies on was probed on a throwaway device set before
being specced. The load-bearing results are restated inline below; §9 lands
them permanently in `docs/findings/2026-08-24-farm-latency-and-clone.md`, which
does not exist yet.

## Problem

The farm can create and drive devices, but it cannot **preserve or move device
state**, and it cannot **observe anything faster than a round trip**. Both
sessions paid heavily for those two gaps:

- A sign-out regression test signed the standing `work-iphone` out of the app's service.
  Re-auth is a Cloudflare-gated web form, so no agent could restore it; the
  device stayed auth-dead for the rest of the session.
- On the page redesign branch, no farm device was ever signed in. Ten of thirty
  final-matrix rows shipped PENDING-SIGNIN and every task from 8 onward
  deferred its signed-in checks, for the whole branch.
- A ~300 ms popover morph could not be captured: a tap and a screenshot are
  separate processes, and the transition is over before the second one
  connects. One agent burned a pass producing inconclusive frames.

Everything else in the two documents is smaller, and much of it is
documentation rather than code.

## Spike results that constrain this design

1. **`simctl clone` does what we need.** ~3 s for a ~950 MB device (APFS
   copy-on-write). Keychain database byte-identical across source, same-set
   clone, and cross-set clone (`md5` equality verified). App containers,
   preferences, device type, and runtime all preserved. It accepts a
   destination device set, so farm-to-farm cloning works. It refuses a booted
   source: `code=405, Unable to clone device in current state: Booted`.

2. **`baguette stream` is broken at 0.1.85.** It emits the
   `multipart/x-mixed-replace` header and then zero frames, at 30 and 20 fps
   and multiple scales, including with a control line its parser accepts
   (`{"command":...}`; malformed lines are rejected loudly, so the protocol
   shape was right). Timed capture must ride on `simctl io recordVideo`.
   Filed as `docs/upstream/07-stream-emits-no-frames.md`.

3. **Measured per-call latency.** Process start ~45 ms · `screenshot` ~300 ms ·
   `tap` ~340 ms · `describe-ui` ~1.8 s. A verified `farm tap` therefore spends
   ~3.6 s in `describe-ui` alone, and a tap-then-screenshot round trip cannot
   sample a 300 ms transition. The capture gap is structural, not a technique
   problem.

4. **Reduce Motion has a working host-side backdoor.**
   `defaults write com.apple.Accessibility ReduceMotionEnabled -bool <v>`
   followed by `notifyutil -p com.apple.Accessibility.ReduceMotionEnabledChanged`
   drove the Settings toggle to `value=1`, then back to `value=0` **live in the
   foregrounded app, with no relaunch**.

5. **The handoff's `content_size` diagnosis is wrong.** `simctl ui content_size`
   changed a Settings row from 28 pt to 96 pt with no relaunch — it propagates
   live. The reported symptom ("two `farm launch` calls showed unscaled
   screenshots") is explained by `simctl launch` being a **no-op on an
   already-running app**: a stale screen, not a caching problem. This spec
   fixes the real cause (§5) and retracts the false rule (§9).

6. **exit 148 does not survive contact.** `baguette launch` does not exist at
   0.1.85, and `baguette install` takes a *positional* path, not `--path`. Both
   reported invocations were malformed. Separately, `farm install` and
   `farm launch` are already `simctl` wrappers, so the skill's "no raw simctl"
   rule never forbade them — the agent's hesitation was caused by our wording.

Note for §8: `farm` is **not** on `PATH`. The handoff documents' `FARM=work
farm up` is shorthand for the absolute path `/Users/justin/dev/ios/Bakery/bin/farm`.

## Non-goals

- **An app-specific auth probe.** "Signed in" is app knowledge the farm cannot
  have. §3 records the fact instead of inferring it.
- **`farm seed --from-container`.** `farm clone` subsumes it.
- **Anything built on `baguette stream`.** Broken upstream; filed, not designed
  around. If it is fixed, `farm record` (§6) gains a cheaper backend behind an
  unchanged interface.
- **Reviving rotation.** Unchanged and still COULD-NOT-TEST territory.

---

## §1 · Structure

`bin/farm` is 530 lines of bash and this work adds roughly 300 more. Before any
new command lands, split it:

- `bin/farm` — argument parsing, dispatch, usage (~180 lines)
- `lib/common.sh` — farm name resolution, naming helpers, `udid_for` /
  `state_for` / `all_devices_tsv`, the `simctl` wrapper, `targets_from_args`,
  `resolve_or_die`, the role catalog and its reference tables
- `lib/lifecycle.sh` — `up` `down` `reset` `add` `rm` `clean` `farms` `status`
- `lib/app.sh` — `install` `launch` `terminate`
- `lib/state.sh` — `clone` `tag`
- `lib/ui.sh` — `ui` `reset-ui`
- `lib/capture.sh` — `record`
- `lib/tap.sh` — `tap`

`bin/farm` is invoked by absolute path by the skill and as
`$(dirname $0)/../bin/farm` by `tests/*.sh`, and `~/.claude/skills/simulator-farm`
is a symlink into this repo. Sourcing must therefore resolve `${BASH_SOURCE[0]}`
through symlinks before deriving `lib/`, not assume `$PWD` or a literal path.

This split is a **separate mechanical commit** with all existing smoke tests
green before any behavior change. It is not speculative refactoring: the file
grows by 60% in this work.

## §2 · `farm clone`

```
farm clone <source> [--as <instance>] [--to <farm>] [--no-boot]
```

`<source>` is a role, instance, or full device name in the current farm.

**Default target.** The next free ephemeral slot of the source's role
(`iphone` → `iphone-2`, `iphone-3`, …), matching `farm add`'s numbering. A
clone is therefore an **ephemeral by default** and inherits the existing
cleanup contract: whoever clones must `farm rm` exactly that instance.

**`--to <farm>`** clones into another farm's device set (validated farm name;
creates the set directory if absent; warns if that farm has no standing matrix,
matching `farm add`'s existing warning).

**`--as <instance>`** names the target explicitly, and may name a standing
role. **If the target slot is occupied, the command refuses — always.** There
is no override flag. `farm clone` never deletes a device.

**Restoring an auth-dead standing device is therefore a deliberate two-step:**
free the slot, then clone into it.

```
FARM=work farm rm --standing iphone        # destroys work-iphone
FARM=bakery farm clone iphone --as iphone --to work
```

`farm rm` refuses standing devices today, and `farm reset` — the only current
alternative — empties the whole set. So the delete side needs an escape hatch,
and `--standing` is it: it requires an explicit instance name, never fires from
a bare `farm rm`, and refuses if the named instance is not in fact standing.
The flag names the protection being overridden rather than reading as "push
past whatever error appeared", so it cannot be typed reflexively.

Splitting it this way keeps the destructive act in its own command with its own
name on the transcript, instead of hiding behind a flag on a command whose job
is to copy.

**Boot-state handling.** `simctl` refuses to clone a booted device, so the
command:

1. resolves the source UDID and records its current state;
2. if booted, prints what it is about to do, then shuts the source down;
3. runs `simctl --set <src-set> clone <udid> <new-name> [<dst-set>]`;
4. copies the source's tag file to the clone's UDID (§3);
5. restores the source to its recorded state — re-booting via
   `baguette boot` if it was booted before;
6. boots the clone unless `--no-boot` (default boots, matching `farm add`).

Step 2 is briefly destructive to a device a human may be watching in
`farm serve`, so it announces itself rather than doing it silently. Steps 5 and
6 run even if step 3 fails, so a failed clone never leaves the source down.

The command takes the existing `$FARM_SET/.add.lock` for the slot-scan and
create sequence, so a concurrent `farm add` and `farm clone` cannot land on the
same slot.

## §3 · `farm tag`

```
farm tag <target>                 # list this device's tags
farm tag <target> k=v [k=v…]      # set
farm tag <target> --rm <key>      # unset
```

Tags are free-form key/value strings stored per-UDID at
`$FARM_SET/.tags/<udid>.json`. Keys match `^[a-z][a-z0-9_-]*$`; values are
arbitrary strings, written and read through `jq` so they are JSON-encoded
rather than shell-interpolated. Keying on UDID rather than name means a clone
copies state explicitly (§2 step 4) rather than inheriting a name's history.

`farm status --json` gains `.devices[].tags` (an object, `{}` when unset); the
human-readable table gains a trailing tags column. `farm rm`, `farm clean`, and
`farm reset` delete the tag files of the devices they delete.

The farm assigns no meaning to any key. Conventions are documented in the skill:

- `authed=<service>` — this device has a live signed-in session for `<service>`
- `dead=<reason>` — this device's state is broken and should not be trusted
- `owner=<agent>` — an agent has claimed this device for a pass

This is what replaces the "launch the app and navigate to Profile just to learn
we are blocked" round trip. The orchestrator that provisioned the device
records the fact once; every agent reads it out of the JSON it already parses
for UDIDs.

## §4 · `farm ui` and `farm reset-ui`

```
farm ui <target> [--appearance light|dark] [--content-size <size>]
                 [--reduce-motion on|off] [--increase-contrast on|off]
farm reset-ui <target> [--terminate <bundle-id>]
```

With no flags, `farm ui` prints all four settings as JSON. Appearance,
content-size, and increase-contrast go through `simctl ui`. Reduce-motion uses
the verified pair:

```
simctl spawn <udid> defaults write com.apple.Accessibility ReduceMotionEnabled -bool <v>
simctl spawn <udid> notifyutil -p com.apple.Accessibility.ReduceMotionEnabledChanged
```

and reads back through `defaults read`. `simctl ui` on Xcode 26.5 exposes only
`appearance`, `content_size`, and `increase_contrast` — there is no Reduce
Motion option, which is why this one needs the backdoor.

`farm reset-ui` restores light appearance, `large` content size, contrast off,
and Reduce Motion off; with `--terminate <bundle-id>` it also terminates the
app. This makes the clean-handoff contract mechanical instead of trust-based —
every agent on the page redesign branch had to remember all four by hand and assert
them in prose.

All four settings propagate to a running app without a relaunch (verified for
Reduce Motion and content size). The skill says so, and retracts the
terminate+relaunch claim (§9).

## §5 · Launch determinism

`farm install` reads `CFBundleIdentifier` from the installed bundle
(`plutil -extract CFBundleIdentifier raw <app>/Info.plist`) and **terminates
that bundle on each target after installing**. `install` → `launch` becomes
deterministic, and the defensive re-launch line disappears from every agent
prompt.

`farm launch` gains `--fresh`, which terminates before launching. Its
documentation states plainly that a plain `launch` against an already-running
app is a **no-op that does not restart it** — the actual cause of spike
finding 5, and of the "install auto-relaunches on some devices and not others"
note in the feedback document.

If `CFBundleIdentifier` cannot be read, `farm install` warns and installs
without terminating rather than failing — installing is the job.

## §6 · `farm record`

```
farm record <target> -o <dir> [--for <seconds>] [--tap <x,y>] [--frames <ms,ms,…>]
```

Wraps `xcrun simctl --set <set> io <udid> recordVideo --force --codec h264`,
finalized with `kill -INT` as the skill already documents.

`--for` defaults to 3 seconds. There is no frame-rate flag: `simctl io
recordVideo` does not take one, and `--frames` names the exact offsets it wants.

**Timed capture.** With `--tap x,y` the command starts the recorder, waits out
its ~1 s spin-up, taps, waits `--for` seconds, then stops. `--frames` then
extracts frames at the given millisecond offsets **relative to the tap** into
`<dir>/f<ms>.jpg` via `ffmpeg`, recording the tap's offset within the movie so
those numbers mean what they say. One call answers the popover-morph question
that cost a pass. Without `--tap`, it is a plain scoped recorder and `--frames`
offsets are relative to the recording start.

`ffmpeg` is present on this machine; if it is missing, the movie is still
produced and `--frames` reports clearly that extraction was skipped.

**Lock discipline.** `simctl io recordVideo` takes a host-level lock that is
not farm-scoped — the page redesign branch hit "Host recording already in progress"
with no discoverable orphan, and the agent correctly refused to force-clear a
lock that might have belonged to another session. The wrapper makes that
judgment mechanical:

- it writes `$FARM_SET/.record.<udid>.pid` while recording;
- on startup, a pidfile whose process is gone is **its own stale lock** and is
  reaped;
- a pidfile whose process is alive means this farm is already recording that
  device: refuse;
- if `simctl` reports the host lock held and we have **no** pidfile of our own,
  the lock belongs to someone else: report it and stop. Never force-clear.

## §7 · `farm tap --verify`

```
farm tap <target> <x> <y> [--verify a11y|screenshot|none] [--retries N] [--duration s]
```

- **`a11y`** (default) — today's behavior, unchanged: snapshot the tree, tap,
  re-snapshot, diff, retry silent drops.
- **`screenshot`** — capture pre/post at `--scale 4` and compare. This is for
  controls absent from the accessibility tree (the page redesign branch's floating
  search FAB and a detail page's back/search overlay were both invisible to
  the a11y diff, so a landed tap reported as unconfirmed). It is also ~6×
  faster: two 300 ms screenshots against two 1.8 s `describe-ui` calls.
- **`none`** — tap and ack only. For callers doing their own verification.

**Screenshot comparison must mask the status bar.** The a11y mode already
excludes clock-pattern labels from its diff because the status-bar clock ticks
once a minute and registers as a spurious change; a pixel comparison has
exactly the same problem and no label to filter on. Screenshot mode therefore
crops the status-bar band out of both frames before comparing — the band height
is a per-role measured value, recorded in the same catalog table as the
reference pixels below. Comparison is then byte equality on the cropped JPEGs:
identical framebuffers encode identically, so any difference is a real one.

Exit codes keep their meanings across modes: 0 change · 1 no observable
effect · 2 geometry-refused · 3 tool failure. Not every mode can produce every
code — `none` performs no gate and no comparison, so it yields only 0 or 3.

**The geometry gate survives in screenshot mode** by gating on *pixel*
dimensions rather than points, which keeps it at 300 ms instead of 1.8 s. That
requires a measured reference-pixels column beside the existing
`reference_points_for` table, under the same discipline the current comment
demands: boot one device of the type, capture at a known `--scale`, record the
value, keep the catalog and the case tables in sync. `--verify none` performs
no gate and says so in its usage line.

## §8 · Sticky farm selection

`FARM` resolves in this order:

1. the `FARM` environment variable;
2. the nearest `.farmrc` found walking up from the current directory;
3. `bakery`.

`.farmrc` holds the farm name on a single line; blank lines and `#` comments
are ignored, and the resolved name is validated against the same
`^[a-z0-9][a-z0-9-]*$` rule as `$FARM`, failing loudly on a malformed file
rather than falling through to `bakery`. `farm use <name>` writes it in the
current directory. Because the
environment variable still wins, **every existing `FARM=<name> farm …`
invocation keeps working unchanged**, including every line of the current agent
contract. The orchestrator writes `.farmrc` once at worktree setup and roughly
thirty environment prefixes per session go away, along with the silent
wrong-farm footgun they exist to prevent.

Every mutating command echoes the resolved farm name on stderr, so acting on
the wrong farm is visible rather than silent.

## §9 · Documentation

**`SKILL.md`** gains a first-screen hard-rules block, because agents kept
rediscovering rules that were present but buried:

- Do not rotate. (Existing rule, promoted.)
- `xcodebuild` cannot target farm-set devices — they never appear in
  `-showdestinations`. Unit tests run on a default-set simulator; farm devices
  install and launch prebuilt products only. (Stated today, still tried
  repeatedly.)
- Any check that destroys app auth or state runs on a **clone or an ephemeral**,
  never on a standing role. (New — the single most expensive incident in either
  document, and the burst mechanism to prevent it already existed with nothing
  steering anyone toward it.)
- `farm install` / `farm launch` **are** sanctioned `simctl` wrappers. The "no
  raw simctl" rule is about device lifecycle — `create`, `delete`, `erase`,
  `shutdown` — not app installation.

New driving rules:

- There is no `timeout(1)` binary on macOS. Bound every farm and `xcodebuild`
  call with the harness's own per-call tool timeout, and write reports
  progressively so a stall leaves diagnosable evidence. (One implementer stalled
  600 s and was killed with zero output.)
- A "Busy / failed preflight checks" launch failure gets one plain retry before
  diagnosis.
- A plain `farm launch` against a running app does not restart it. Use
  `--fresh` when you need a clean process.

Corrections: the `content_size` terminate+relaunch claim is retracted (spike 5);
`baguette` has no `launch` subcommand and `baguette install` takes a positional
path (spike 6).

**`references/recipes.md`** gains:

- Typing into a system `.searchable` bar: tap the collapsed field, wait for the
  keyboard, then `baguette type --text "…"`. This **deletes** the
  per-character `baguette input` workaround — `type` and `paste` exist at
  0.1.85 and the session that rediscovered this per-character had no reason to.
- Cloning an authed device for a destructive pass (§2), and tagging it (§3).
- Toggling Reduce Motion (§4), with the honest note that static screenshots
  under-prove motion claims — pair it with `farm record` (§6) or the
  `inspecting-ios-simulator-animations` skill.
- Choosing verification fixtures **by property at run time** ("a currently
  active item", "a long-titled finished item") rather than by hardcoded ID.
  Three fixture IDs drifted inside 48 hours of a plan being written, each
  costing an agent a discovery loop. Briefs should encode the property.
- Environmental limits, stated as limits rather than bugs: WKWebView media
  playback does not complete headlessly, so playback claims need a physical
  device and the farm can only verify wiring and fallback UI; and the share
  targets actually present on the farm image (no Notes app — "share to Notes"
  degrades to the Print previewer, PNG only, URL payload unverifiable).

**`references/agent-contract.md`** gains lines for tags, `--verify` modes,
`--fresh`, and `farm record`, and the destructive-state rule. It also gains an
explicit prohibition: **`farm rm --standing` is orchestrator-only.** The
contract already limits agents to `farm add` / `farm rm` for their own
ephemerals; the new flag can destroy a standing device another agent is driving,
so it belongs to whoever owns the farm, not to a dispatched agent.

**New files:** `docs/upstream/07-stream-emits-no-frames.md` (spike 2) and
`docs/findings/2026-08-24-farm-latency-and-clone.md` (spikes 1 and 3, with the
measured numbers).

## §10 · Testing

New opt-in smoke scripts in the style of `tests/farm-lifecycle-smoke.sh` —
same `check`/`teardown` shape, same throwaway-set discipline, never touching a
real farm:

- `tests/clone-smoke.sh` — clone within a set and across sets; assert keychain
  `md5` equality against the source, tag propagation, refusal on an occupied
  target (with no flag able to override it), and that a booted source is
  **restored to booted** afterward (including when the clone itself fails).
- `tests/rm-standing-smoke.sh` — `farm rm --standing <instance>` deletes a
  standing device; a bare `farm rm` on the same instance still refuses;
  `--standing` with no instance refuses; `--standing` naming an ephemeral
  refuses; the full free-then-clone two-step restores a standing slot from a
  template in another farm.
- `tests/tag-smoke.sh` — set, list, unset; `status --json` surfacing; tag files
  deleted by `rm` and `clean`.
- `tests/ui-smoke.sh` — all four knobs set and read back, including Reduce
  Motion through the notify path.
- `tests/tap-verify-smoke.sh` — `screenshot` mode detects a real change and
  reports 1 on a genuine no-op; `none` always exits 0; the pixel geometry gate
  fires on a mismatch.
- `tests/record-smoke.sh` — lock acquired, a second recorder on the same device
  refused, an own stale pidfile reaped, a foreign host lock reported and not
  cleared.

The existing suites must stay green across the §1 split before any new command
lands.

## Sequencing

1. §1 structure split (mechanical; existing tests green).
2. §2 `clone` + §3 `tag` — the top cost in both documents.
3. §9's **code-independent** half — the hard-rules block, the new driving
   rules, the two corrections, the `baguette type` recipe, fixtures-by-property,
   the environmental limits, and the two new `docs/` files. None of it waits on
   a command.
4. §5 launch determinism, §4 `ui`/`reset-ui`.
5. §7 `--verify` modes, §6 `record`.
6. §8 sticky farm selection.

§9's remaining half — the reference and contract lines that describe `clone`,
`tag`, `ui`, `record`, and `--verify` — lands with each command rather than
ahead of it, so the skill never documents a flag that does not exist yet.

Steps 2 and 3 are independently shippable and together address the majority of
the friction in both handoffs.

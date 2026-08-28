# Farm latency floor and `simctl clone` behavior

Probed 2026-08-24 on a throwaway device set. iPhone 16e / iOS 26.5,
Xcode 26.5, baguette 0.1.85, Apple silicon.

## Per-call latency

Wall clock per invocation, measured over repeated calls on one booted device
with SpringBoard idle:

| Call | Median | Notes |
|---|---|---|
| `baguette --version` | ~45 ms | Process startup floor. |
| `baguette screenshot --scale 2` | ~300 ms | 284–314 ms over 5 calls. |
| `baguette tap` | ~340 ms | 331–361 ms over 3 calls. |
| `baguette describe-ui` | ~1.8 s | 1737–1989 ms over 3 calls. |

Consequences:

- A verified `farm tap` (pre-snapshot + post-snapshot) spends **~3.6 s in
  `describe-ui` alone**, before any retry. Two screenshots cost ~600 ms for the
  same structural guarantee wherever pixels can answer the question — a 6x
  saving, on top of being the only option for controls the a11y tree cannot
  see.
- Startup is only ~45 ms of a screenshot's ~300 ms, so **pre-warming processes
  would not help**: the cost is attach-and-capture, not `exec`.
- **A tap followed by a screenshot cannot sample a transition under ~600 ms.**
  This is why mid-transition evidence needs a recording, not a hopeful
  screenshot.

## `simctl clone`

```
xcrun simctl clone <device> <new name> [<destination device set>]
```

- **~3 s for a ~950 MB device.** That is APFS copy-on-write, not a byte copy.
- **The keychain database is preserved byte-identically.**
  `data/Library/Keychains/keychain-2-debug.db` had the same md5 on the source,
  a same-set clone, and a cross-set clone. This is what makes an authed device
  duplicable.
- **App containers and preferences survive.** A `defaults write` marker planted
  before the clone read back correctly on the booted clone.
- **Device type and runtime are preserved** in the destination set.
- **The destination set argument works**, so farm-to-farm cloning is real.
- **The source must be Shutdown.** Cloning a booted device fails with
  `domain=com.apple.CoreSimulator.SimError, code=405: Unable to clone device in
  current state: Booted`. The shutdown also flushes the keychain WAL, which is
  what makes the copy consistent rather than merely fast.

## Reduce Motion

`simctl ui` on Xcode 26.5 offers only `appearance`, `content_size`, and
`increase_contrast` — there is no Reduce Motion option. This pair works:

```bash
xcrun simctl --set "$SET" spawn "$U" defaults write com.apple.Accessibility ReduceMotionEnabled -bool true
xcrun simctl --set "$SET" spawn "$U" notifyutil -p com.apple.Accessibility.ReduceMotionEnabledChanged
```

Verified by reading the Settings app's own toggle through `describe-ui`:
`AXCheckBox | Reduce Motion | value=1`, then `value=0` after flipping it back
**with Settings still foregrounded and never relaunched**. So it propagates
live.

## Correction: `content_size` does NOT require a relaunch

A field report claimed `simctl ui <udid> content_size` does not reach a
foregrounded app and that only `terminate` + `launch` applied it. Not
reproducible: setting `content_size accessibility-extra-large` with Settings
foregrounded took a row from **28 pt to 96 pt with no relaunch**.

The reported symptom is better explained by `simctl launch` being a **no-op
against an already-running app** — it does not restart the process, so a
"relaunch" that changed nothing left the previous screen up and the setting
looked unapplied. Terminate before launching whenever you need the app to
actually restart.

## Correction: the `exit 148` report from `baguette install`/`launch`

Not reproducible, and the reported invocations could not have worked:
`baguette launch` **does not exist** at 0.1.85, and `baguette install` takes a
**positional** path, not `--path`. Separately, `farm install` and `farm launch`
have always been `simctl` wrappers, so the skill's "no raw simctl" rule never
forbade them — the agent's hesitation was caused by our own wording, now fixed
in SKILL.md's hard-rules block.

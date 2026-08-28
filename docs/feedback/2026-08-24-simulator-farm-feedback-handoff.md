# Simulator-farm / Bakery feedback — media-page redesign branch

Handoff from the media-page redesign session (2026-08-22 → 2026-08-24, FARM=media,
worktree `.claude/worktrees/media-page`). Every item below was hit while driving
the named farm through Tasks 8–20 of the plan plus the follow-up fix waves.
Sources: the SDD ledger (`.superpowers/sdd/2026-08-22-media-page-redesign/progress.md`)
and the per-task reports beside it.

## Biggest cost: auth is a session-long wall

1. **No AniList session on a fresh farm blocked ~a third of all visual
   verification.** Ten of thirty final-matrix rows landed PENDING-SIGNIN, and
   every task from 8 onward deferred its signed-in checks (TrackBar entry
   states, dock, status menu, quick score, sheet Add/Remove/undo, My Lists
   reflection, share-card entry caption). The human sign-in request via
   `farm serve` was outstanding for the whole branch.
   - Suggestion: make sign-in a first-class farm affordance — `farm status`
     should report per-device app-session state (even heuristically, e.g. via a
     keychain probe or a launch-and-describe-ui check), and `farm serve` could
     surface a persistent "these farms are waiting on sign-in" nudge so the
     request doesn't silently go stale for days.
   - Suggestion: document a supported way to clone an authed session between
     farms (bakery-iphone reportedly had one) — copying the keychain/container
     from an authed device would unblock whole matrices without a human.

2. **Checking "are we signed in?" itself costs a full app-drive.** Agents had
   to launch the app and navigate to the Profile tab just to learn they were
   blocked. A cheap probe would save that round-trip every task.

## Tooling gaps found while driving

3. **`farm tap`'s a11y-diff gate can't see some SwiftUI controls.** The
   floating search FAB and the media page's back/search overlay are absent
   from the accessibility tree, so the a11y-diff heuristic reports the tap as
   unconfirmed even when it landed. Workaround used: plain coordinate
   `baguette tap` + screenshot round-trip. Suggestion: let `farm tap` take a
   `--no-verify` (or screenshot-diff fallback) mode so agents don't rediscover
   this per session; the skill should name the symptom explicitly.

4. **`simctl ui <udid> content_size` does not propagate to a foregrounded
   app.** Two `farm launch` calls showed unscaled screenshots; only a full
   `simctl terminate` + `launch` applied AX5. The skill's recipes mention
   cfprefsd caching generally, but this exact terminate+relaunch requirement
   for Dynamic Type should be a named recipe (it was independently
   rediscovered in Task 8 and Task 20).

5. **Reduce Motion can only be toggled through the Settings app via baguette,
   and static screenshots can't prove "no spring overshoot".** The RM matrix
   row shipped as "qualitative, best-effort". Suggestions: (a) a
   `farm ui reduce-motion on|off` helper if any supported backdoor exists;
   (b) fold the `inspecting-ios-simulator-animations` frame-capture technique
   into the farm skill for motion assertions, since screenshots under-prove
   them.

6. **Host-level `simctl io recordVideo` lock.** Task 12 hit "Host recording
   already in progress" with no orphan process discoverable; the agent
   rightly refused to force-clear a lock that might belong to another
   session's farm. Suggestion: `farm record` wrapper that scopes/labels
   recordings per farm and knows how to identify (and safely reap) its own
   stale locks.

7. **Transient "Busy / failed preflight checks" on launch.** Seen once
   (Task 13); a plain retry succeeded. Worth one line in the skill so agents
   retry once before diagnosing.

8. **State hygiene is manual and trust-based.** Every agent had to remember to
   restore appearance/content-size/RM/app-foreground and assert it in its
   report. A `farm reset-ui <role>` (light, medium type, RM off, terminate
   app) would make the clean-handoff contract mechanical.

## Environmental limits worth documenting (not bugs)

9. **WKWebView media playback doesn't complete headlessly.** YouTube embeds
   never reach playback on the farm even after the app-side origin fix (and
   host network was confirmed reachable). The skill should state: video
   playback claims need a physical device; the farm can only verify wiring
   and fallback UI.

10. **Share-sheet consumers are missing.** No Notes app on the sim image, so
    "share to Notes and confirm PNG + URL land" degraded to the Print
    previewer (PNG only; URL payload unverifiable). Suggestion: document
    which share targets exist on the farm images, or add a tiny share-sink
    test app to the farm bundle so payloads can be asserted.

11. **xcodebuild cannot target farm-set devices** (already in project memory,
    re-confirmed): they never appear in `-showdestinations`, so unit tests
    must run on a default-set simulator while farm devices only install/launch
    prebuilt products. The skill states this, but agents still tried it —
    consider moving it into the skill's first-screen "hard rules".

## Verification-fixture drift

12. **Live AniList data drifted inside 48 hours of the plan being written.**
    Chainsaw Man went FINISHED (215+ → 232 chapters), Frieren finished airing,
    Cowboy Bebop's display title shortened below the 3-line test threshold —
    three fixture IDs, three drifts, each costing an agent a discovery loop
    before substituting a live fixture. Suggestion: the farm skill (or a
    companion note) should recommend choosing fixtures at run time by
    property ("a currently-airing title", "a long-titled finished title" via
    Discover/Search) rather than by hardcoded ID, and say explicitly that
    briefs should encode the property, not the ID.

## What worked well (keep)

- Named farms + explicit UDIDs everywhere: zero cross-session simulator
  contamination all branch, despite three other named farms existing.
- `describe-ui` for state claims vs screenshots for pixel claims split cleanly
  and kept evidence cheap.
- Headless install/launch/tap loop was stable across ~10 farm sessions; the
  only launch flake was the one preflight retry above.
- Onboarding seeding via `defaults write` before first launch worked every
  time it was done in the documented order.

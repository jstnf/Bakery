# Feature request: `serve` should support running detached from its launching shell

**Against:** baguette 0.1.85 (brew), macOS 26.5.2, Xcode 26.5 / iOS 26.5 runtime

## Summary

`baguette serve` runs in the foreground only. When launched from a
shell that is itself invoked by another tool (as happens routinely in
agent-driven workflows, where each command may run in its own managed
shell/job), `serve` exits as soon as that shell's job ends — even though
nothing explicitly stopped it — silently taking its web view and MJPEG
streams down with it.

## Observed

`baguette serve` was launched from a tool-invoked shell. It started
correctly (HTTP 200 on its root, three live MJPEG streams up), then
exited as soon as that invoking shell's job completed, with no explicit
stop command ever issued. Relaunching the same command under `nohup … &
disown` kept it alive after the parent shell exited, which we confirmed
by polling the served endpoint after the parent shell was gone. That
confirms the behavior is specifically about `serve`'s process lifetime
being tied to its invoking shell, not a crash or resource issue.

## Repro steps

1. From a shell that is itself a child job of another process (e.g. a
   command run via a tool/automation layer rather than an interactive
   terminal), run `baguette serve --device-set <set> --port <port>`.
2. Confirm it's up (HTTP request to its root, or to one of its device
   streams).
3. Let the invoking shell's job end (return from the tool call that
   started it), without sending any stop/kill to `serve` itself.
4. Observe that `serve` has also exited, and its web view is no longer
   reachable.

## Suggested direction

A `--daemon`/`--detach` flag, or having `serve` background itself by
default and print its PID, so the expected lifetime for an agent-facing
long-running server is "outlives the command that started it" rather
than "tied to whatever shell happened to launch it."

As prior art: we built exactly this as a wrapper in our own tooling
around `serve` — a `--detach` mode that runs `baguette serve` under
`nohup … & disown`, captures the resulting PID into a pidfile alongside
the device set, and polls the served endpoint for readiness before
returning; a matching `--stop` mode reads the pidfile and kills the
process. It works, but it's exactly the kind of process-lifecycle
plumbing that's easy to get subtly wrong (stale pidfiles, races between
"started" and "actually serving") and would be better owned upstream
where the server's own lifetime is known authoritatively.

## Impact

Low severity (there's a working shell-level workaround) but a real
ergonomics cost for any agent-driven or automation-driven use of
`serve`: without knowing to detach it explicitly, the very first attempt
at "start the live view, then keep doing other things" fails silently —
the server appears to start successfully and then just isn't there
anymore, with no error at the point of failure.

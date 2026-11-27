# Run the Aberrant gate

From the repository root, run:

```sh
bun aberrant/scripts/gate.ts
```

The gate runs strict SwiftLint, the fork surface and chrome rule checks,
AberrantKit tests, and `dev.ts build` and `dev.ts smoke`. Run it in a logged-in
macOS desktop session so the smoke check can find and capture the app window.
The gate stops at the first failure and prints the step name after the tool's
output.

## Run a scenario

Name a scenario file `p<phase>-<name>.ts`. Use lowercase letters, digits, and
hyphens in the name. End the name with `-ui` for any class U scenario. The
examples below show the commands to use once those scenario files exist:

```sh
bun aberrant/scripts/gate.ts --scenario p1-workspace
bun aberrant/scripts/gate.ts --phase p1
```

A selector runs the base checks first, then the selected files in filename
order. A selector with no matches fails. With no selector, the gate runs only
the base checks.

## Share the desktop

Start each scenario with a `// ui:` line that says how it uses the desktop:

- `// ui: background` drives only its own app instance, through the control
  socket or debug actions. It sends no keyboard, mouse or accessibility input
  and asserts nothing that needs the app active or a window key. Up to four
  background runs share the desktop at once, across worktrees, and their apps
  launch without activating. Set `ABERRANT_UI_SLOTS` to change the count.
- `// ui: focus` needs the key window or synthetic input, or shares state
  outside its instance, such as a fixed socket path or AppKit saved state. It
  holds the one exclusive UI lock. It can run while background runs do.

A scenario without the line runs as `focus`. `withInstance` in
`harness.ts` takes the lock and holds it until the process exits. A scenario
that spawns the app another way calls `holdUiLock()` from
`aberrant/scripts/ui-lock.ts` first. A background scenario that spawns the
app itself inherits `GHOSTTY_MAC_LAUNCH_SOURCE=background` from that call, so
the app does not activate.

A scenario builds the app's environment with `appEnv(home, ...)` from `scripts/app-env.ts` and never sets
`XDG_DATA_HOME`: an agent started in a tab installs itself under it and re-points the user's `~/.local/bin`
shims. `holdUiLock()` records those shims and fails the run if one changed; `app-env.test.ts` enforces both rules.

A scenario that must run against the Release app puts the line `// gate: release` in
its source. The gate then also runs `dev.ts build --release`, which builds the
ReleaseFast Zig core from HEAD once per Zig input tree, caches it, and builds
`macos/build/Release/Ghostty.app`. Every other scenario uses the Debug app.

Each scenario owns its fixture, assertions, and cleanup. Use `run.ts` to start
an isolated app instance, assert on the state returned through its socket, and
save captures under `.tmp/verify/<task-id>/`. Stop the instance in `finally`.
For desktop input, target only the fixture window the scenario opened. For PR
scenarios, use the GitHub fixture and fail if the app contacts a GitHub host.
Launch real agents only in the prototype and integration tasks for P2, P4,
and P6.

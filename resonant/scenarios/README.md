# Run the Resonant gate

From the repository root, run:

```sh
bun resonant/scripts/gate.ts
```

The gate runs strict SwiftLint, the fork surface and chrome rule checks,
ResonantKit tests, and `dev.ts build` and `dev.ts smoke`. Run it in a logged-in
macOS desktop session so the smoke check can find and capture the app window.
The gate stops at the first failure and prints the step name after the tool's
output.

## Run a scenario

Name a scenario file `p<phase>-<name>.ts`. Use lowercase letters, digits, and
hyphens in the name. End the name with `-ui` for any class U scenario. The
examples below show the commands to use once those scenario files exist:

```sh
bun resonant/scripts/gate.ts --scenario p1-workspace
bun resonant/scripts/gate.ts --phase p1
```

A selector runs the base checks first, then the selected files in filename
order. A selector with no matches fails. With no selector, the gate runs only
the base checks. The gate uses a per-user macOS file lock shared by worktrees
to run one `-ui.ts` scenario at a time.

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

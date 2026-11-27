# Working on the Aberrant fork

## Set up a clone

Keep `origin` pointed at `akparhi/resonant` and `upstream` at `ghostty-org/ghostty`. From the repository root, run:

```sh
gh repo set-default akparhi/resonant
git remote set-url --push upstream no_push
git fetch upstream main
```

Use `gh repo set-default --view` and `git remote get-url --push upstream` to verify the settings. Work from `dev` and send issues and pull requests to the fork only when asked.

## Check fork changes

```sh
bun aberrant/scripts/check-fork-surface.ts
bun aberrant/scripts/check-chrome-rules.ts
```

`check-fork-surface.ts` compares the working tree with the merge base of `HEAD` and the fetched `upstream/main`. Put new code in fork-owned paths. `SEAMS.json` lists the upstream files Aberrant may patch and their line budgets. Each added or removed line counts toward the budget. Do not rename or delete upstream files.

The allowlist starts with S1, S2, S4, S5, and S6. Do not add S3, S7, a terminal controller hook, or the Xcode workspace's tracked `Package.resolved` until the coordinator has evidence that the change needs that path. If a future sync conflicts on an allowlisted `Package.resolved`, regenerate it.

`check-chrome-rules.ts` flags shortcut glyphs in Swift string literals under the Aberrant view roots. Use menu items and tooltips rather than drawing shortcut hints in the chrome. The script recognizes SwiftUI tooltip and menu contexts and skips `AberrantMenu.swift` and `ShortcutTooltip.swift`. It does not resolve values assembled at runtime. The command palette can show shortcuts from the command catalog.

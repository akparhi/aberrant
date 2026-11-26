import { resolve } from "node:path";
import { $ } from "bun";
import seams from "../SEAMS.json";

const root = resolve(import.meta.dir, "../..");
const upstream = "refs/remotes/upstream/main";
const forkDirectories = [
  "resonant/",
  "macos/ResonantKit/",
  "macos/Sources/Features/Resonant/",
  "macos/Tests/Resonant/",
  "macos/GhosttyUITests/Resonant/",
];
const forkFiles = new Set([".github/workflows/resonant.yml", "mise.toml"]);
const budgets = new Map(Object.entries(seams));

function forkOwned(path: string): boolean {
  return forkFiles.has(path) || forkDirectories.some((directory) => path.startsWith(directory));
}

async function git(...args: string[]): Promise<string> {
  const result = await $`git -C ${root} ${args}`.quiet().nothrow();
  if (result.exitCode !== 0) throw new Error(`git ${args.join(" ")}: ${result.stderr.toString().trim()}`);
  return result.text();
}

try {
  await git("rev-parse", "--verify", upstream).catch(() => {
    throw new Error("Missing upstream/main. Run git fetch upstream main before checking the fork.");
  });
  for (const [path, budget] of budgets) {
    if (!Number.isSafeInteger(budget) || budget < 0) throw new Error(`Invalid line budget: ${path}`);
  }

  const base = (await git("merge-base", "HEAD", upstream)).trim();
  const [changes, deletions, untracked] = await Promise.all([
    git("diff", "--numstat", "-z", "--no-renames", "--no-ext-diff", "--no-textconv", base, "--"),
    git("diff", "--name-only", "-z", "--no-renames", "--diff-filter=D", base, "--"),
    git("ls-files", "--others", "--exclude-standard", "-z"),
  ]);
  const deleted = new Set(deletions.split("\0"));
  const violations: string[] = [];
  for (const change of changes.split("\0").filter(Boolean)) {
    const firstTab = change.indexOf("\t");
    const secondTab = change.indexOf("\t", firstTab + 1);
    const path = change.slice(secondTab + 1);
    if (forkOwned(path)) continue;
    const budget = budgets.get(path);
    const lines = Number(change.slice(0, firstTab)) + Number(change.slice(firstTab + 1, secondTab));
    if (budget === undefined) violations.push(`${path}: not listed in resonant/SEAMS.json`);
    else if (deleted.has(path)) violations.push(`${path}: upstream files may not be deleted or renamed`);
    else if (!Number.isFinite(lines)) violations.push(`${path}: binary changes cannot be checked against a line budget`);
    else if (lines > budget) violations.push(`${path}: ${lines} changed lines exceed the budget of ${budget}`);
  }
  for (const path of untracked.split("\0").filter(Boolean)) {
    if (!forkOwned(path)) violations.push(`${path}: new file outside fork-owned paths`);
  }
  if (violations.length > 0) {
    throw new Error(`Fork surface violations against ${base}:\n${violations.join("\n")}`);
  }
  process.stdout.write(`Fork surface check passed (merge base ${base}).\n`);
} catch (error) {
  process.stderr.write(`${error instanceof Error ? error.message : error}\n`);
  process.exitCode = 1;
}

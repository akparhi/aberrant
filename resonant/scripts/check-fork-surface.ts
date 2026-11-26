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
  const snapshots = [
    { name: "HEAD", args: [base, "HEAD"] },
    { name: "index", args: ["--cached", base] },
    { name: "working tree", args: [base] },
  ];
  const [diffs, untracked] = await Promise.all([
    Promise.all(snapshots.map(async ({ name, args }) => ({
      name,
      diff: await git("diff", "--raw", "--numstat", "-z", "--no-renames", "--no-ext-diff", "--no-textconv",
        "--ignore-submodules=none", "--ita-invisible-in-index", ...args, "--"),
    }))),
    git("ls-files", "--others", "--exclude-standard", "-z"),
  ]);
  const violations: string[] = [];
  for (const { name, diff } of diffs) {
    const lineBudgets = new Map<string, number>();
    const records = diff.split("\0").values();
    for (const record of records) {
      if (!record) continue;
      if (record.startsWith(":")) {
        const [oldMode, newMode, , , status] = record.slice(1).split(" ");
        const path = records.next().value;
        if (!path) throw new Error(`Missing path in Git diff for ${name}`);
        if (forkOwned(path)) continue;
        const budget = budgets.get(path);
        const context = `${path}: [${name}]`;
        if (budget === undefined) violations.push(`${context} not listed in resonant/SEAMS.json`);
        else if (status === "D") violations.push(`${context} upstream files may not be deleted or renamed`);
        else if (oldMode !== newMode) violations.push(`${context} line-budget seam does not permit mode changes (${oldMode} -> ${newMode})`);
        else lineBudgets.set(path, budget);
      } else {
        const firstTab = record.indexOf("\t");
        const secondTab = record.indexOf("\t", firstTab + 1);
        const path = record.slice(secondTab + 1);
        const budget = lineBudgets.get(path);
        if (budget === undefined) continue;
        const lines = Number(record.slice(0, firstTab)) + Number(record.slice(firstTab + 1, secondTab));
        if (!Number.isFinite(lines)) violations.push(`${path}: [${name}] binary changes cannot be checked against a line budget`);
        else if (lines > budget) violations.push(`${path}: [${name}] ${lines} changed lines exceed the budget of ${budget}`);
      }
    }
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

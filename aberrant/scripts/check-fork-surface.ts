import { resolve } from "node:path";
import { $ } from "bun";
import seams from "../SEAMS.json";

const root = resolve(import.meta.dir, "../..");
const upstream = "refs/remotes/upstream/main";
const forkDirectories = [
  "aberrant/",
  "macos/AberrantKit/",
  "macos/Sources/Features/Aberrant/",
  "macos/Tests/Aberrant/",
  "macos/GhosttyUITests/Aberrant/",
];
const forkFiles = new Set([".github/workflows/aberrant.yml", "mise.toml"]);

function forkOwned(path: string): boolean {
  return forkFiles.has(path) || forkDirectories.some((directory) => path.startsWith(directory));
}

async function git(...args: string[]): Promise<string> {
  const result = await $`git -C ${root} ${args}`.quiet().nothrow();
  if (result.exitCode !== 0) throw new Error(`git ${args.join(" ")}: ${result.stderr.toString().trim()}`);
  return result.text();
}

try {
  const args = Bun.argv.slice(2);
  const list = args.length === 1 && args[0] === "--list";
  if (args.length && !list) throw new Error("Usage: bun aberrant/scripts/check-fork-surface.ts [--list]");

  const budgets = new Map<string, number | "generated">();
  for (const [path, seam] of Object.entries(seams)) {
    const budget = typeof seam === "object" ? seam?.budget : seam;
    if (budget !== "generated" && (typeof budget !== "number" || !Number.isSafeInteger(budget) || budget < 0)) {
      throw new Error(`Invalid line budget: ${path}`);
    }
    budgets.set(path, budget);
  }
  await git("rev-parse", "--verify", upstream).catch(() => {
    throw new Error("Missing upstream/main. Run git fetch upstream main before checking the fork.");
  });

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
  const inventory: string[] = [];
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
        if (budget === undefined) violations.push(`${context} not listed in aberrant/SEAMS.json`);
        else if (status === "D") violations.push(`${context} upstream files may not be deleted or renamed`);
        else if (oldMode !== newMode) violations.push(`${context} upstream files may not change mode (${oldMode} -> ${newMode})`);
        else if (budget !== "generated") lineBudgets.set(path, budget);
      } else {
        const firstTab = record.indexOf("\t");
        const secondTab = record.indexOf("\t", firstTab + 1);
        const path = record.slice(secondTab + 1);
        const lines = Number(record.slice(0, firstTab)) + Number(record.slice(firstTab + 1, secondTab));
        if (list && name === "working tree" && !forkOwned(path)) {
          inventory.push(`${Number.isFinite(lines) ? lines : "binary"}\t${path}`);
        }
        const budget = lineBudgets.get(path);
        if (budget === undefined) continue;
        if (!Number.isFinite(lines)) violations.push(`${path}: [${name}] binary changes cannot be checked against a line budget`);
        else if (lines > budget) violations.push(`${path}: [${name}] ${lines} changed lines exceed the budget of ${budget}`);
      }
    }
  }
  for (const path of untracked.split("\0").filter(Boolean)) {
    if (!forkOwned(path)) violations.push(`${path}: new file outside fork-owned paths`);
  }
  if (inventory.length > 0) process.stdout.write(`${inventory.join("\n")}\n`);
  if (violations.length > 0) {
    throw new Error(`Fork surface violations against ${base}:\n${violations.join("\n")}`);
  }
  if (!list) process.stdout.write(`Fork surface check passed (merge base ${base}).\n`);
} catch (error) {
  process.stderr.write(`${error instanceof Error ? error.message : error}\n`);
  process.exitCode = 1;
}

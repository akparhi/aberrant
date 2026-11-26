import { resolve } from "node:path";
import { $ } from "bun";
import seams from "../SEAMS.json";

const root = resolve(import.meta.dir, "../..");
const upstreamRef = "refs/remotes/upstream/main";

async function git(args: string[], acceptedExitCodes = [0]): Promise<string> {
  const result = await $`git -C ${root} ${args}`.quiet().nothrow();
  if (!acceptedExitCodes.includes(result.exitCode)) {
    throw new Error(`git ${args.join(" ")}: ${result.stderr.toString().trim()}`);
  }
  return result.text();
}

try {
  if (Bun.argv.slice(2).join(" ") !== "--dry-run") {
    throw new Error("Usage: bun resonant/scripts/sync-upstream.ts --dry-run");
  }
  const upstream = (await git(["rev-parse", "--verify", upstreamRef]).catch(() => {
    throw new Error("Missing upstream/main. Run git fetch upstream main before previewing a sync.");
  })).trim();
  const head = (await git(["rev-parse", "HEAD"])).trim();
  const [base, incoming, preview] = await Promise.all([
    git(["merge-base", head, upstream]),
    git(["rev-list", "--count", `${head}..${upstream}`]),
    git(["merge-tree", "--write-tree", "--name-only", "--no-messages", "-z", head, upstream], [0, 1]),
  ]);
  const conflicts = preview.split("\0").slice(1).filter(Boolean);
  const seamConflicts = conflicts.filter((path) => Object.hasOwn(seams, path));
  const otherConflicts = conflicts.filter((path) => !Object.hasOwn(seams, path));
  process.stdout.write(`Merge base: ${base.trim()}\nIncoming commits: ${incoming.trim()}\n`);
  process.stdout.write(`Seam conflicts: ${seamConflicts.join(", ") || "none"}\n`);
  if (otherConflicts.length) process.stdout.write(`Other conflicts: ${otherConflicts.join(", ")}\n`);
} catch (error) {
  process.stderr.write(`${error instanceof Error ? error.message : error}\n`);
  process.exitCode = 1;
}

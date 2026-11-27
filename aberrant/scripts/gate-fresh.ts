import { mkdtempSync, realpathSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { repoRoot, toolEnv } from "./env";

// Clones a local ref into a temp dir and runs `gate.ts --kit` there with no warm cache. SwiftPM's
// package cache lives inside the clone, and the module cache and GhosttyKit are not in a fresh clone.
const usage = "Usage: bun aberrant/scripts/gate-fresh.ts [--ref REF]";
const args = Bun.argv.slice(2);
if (args.length !== 0 && !(args.length === 2 && args[0] === "--ref" && args[1])) {
  process.stderr.write(`${usage}\n`);
  process.exit(2);
}
const ref = args[1] ?? "dev";

const parent = mkdtempSync(join(realpathSync(tmpdir()), "aberrant-fresh-"));
const clone = join(parent, "clone");
const cleanup = () => rmSync(parent, { recursive: true, force: true });
for (const signal of ["SIGINT", "SIGTERM", "SIGHUP"] as const) {
  process.on(signal, () => {
    cleanup();
    process.exit(130);
  });
}

async function run(name: string, command: string[], cwd: string) {
  process.stdout.write(`==> ${name}\n`);
  const child = Bun.spawn(command, { cwd, env: toolEnv, stdout: "inherit", stderr: "inherit" });
  const code = await child.exited;
  if (code !== 0) throw new Error(`${name} failed (exit ${code})`);
}

try {
  const started = performance.now();
  const common = Bun.spawnSync(["git", "rev-parse", "--path-format=absolute", "--git-common-dir"], { cwd: repoRoot });
  if (!common.success) throw new Error(common.stderr.toString().trim());
  await run("Clone", ["git", "clone", "--quiet", "--no-hardlinks", "--branch", ref, common.stdout.toString().trim(), clone], parent);

  const upstream = "refs/remotes/upstream/main";
  await run("Copy upstream ref", ["git", "fetch", "--quiet", common.stdout.toString().trim(), `${upstream}:${upstream}`], clone);

  const kit = ["--package-path", "macos/AberrantKit", "--scratch-path", join(clone, "macos/build/AberrantKit")];
  await run("Resolve packages", ["/usr/bin/swift", "package", "resolve", ...kit, "--cache-path", join(parent, "swiftpm-cache")], clone);
  await run("Gate", [process.execPath, "aberrant/scripts/gate.ts", "--kit"], clone);
  process.stdout.write(`Fresh gate passed in ${((performance.now() - started) / 1000).toFixed(0)} s (clean build, ${ref}).\n`);
} catch (error) {
  process.stderr.write(`${error instanceof Error ? error.message : error}\n`);
  process.exitCode = 1;
} finally {
  cleanup();
  process.stdout.write(`Deleted ${parent}\n`);
}

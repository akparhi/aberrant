import { createHash } from "node:crypto";
import { existsSync, lstatSync, readlinkSync, realpathSync } from "node:fs";
import { mkdir, mkdtemp, rename, rm, symlink, unlink } from "node:fs/promises";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { repoRoot, toolEnv, zigCommand } from "./env";

const cacheRoot = join(homedir(), "Library/Caches/aberrant");
const zigCacheRoot = join(cacheRoot, "zig-native-v2");
const legacyZigCacheRoot = join(cacheRoot, "zig-native-v1");
const artifacts = [
  { local: "macos/GhosttyKit.xcframework", cached: "GhosttyKit.xcframework" },
  { local: "zig-out/share", cached: "share" },
];
const zigInputs = ["build.zig", "build.zig.zon", "mise.toml", "src", "pkg", "include", "po", "vendor"];
const usage = "Usage: bun aberrant/scripts/worktree.ts new <id> [--base dev]";

function output(command: string[], cwd: string) {
  const result = Bun.spawnSync(command, { cwd, env: toolEnv });
  if (!result.success) throw new Error(result.stderr.toString().trim() || `${command[0]} failed`);
  return result.stdout.toString().trim();
}

async function run(command: string[], cwd: string) {
  const child = Bun.spawn(command, { cwd, env: toolEnv, stdout: "inherit", stderr: "inherit" });
  if (await child.exited !== 0) throw new Error(`${command[0]} failed`);
}

type CachePin = { revision: string; key: string };
type Optimize = "Debug" | "ReleaseFast";
const optimizeArgs = (optimize: Optimize) => optimize === "ReleaseFast" ? ["-Doptimize=ReleaseFast"] : [];
const cacheEntry = ({ key }: CachePin, optimize: Optimize) => join(zigCacheRoot, optimize === "ReleaseFast" ? `${key}-release` : key);

function cacheKey(root: string, revision: string) {
  const tree = output(["git", "ls-tree", revision, "--", ...zigInputs], root);
  const xcode = output(["/usr/bin/xcodebuild", "-version"], root);
  return createHash("sha256").update(JSON.stringify([process.arch, xcode, tree])).digest("hex");
}

function cleanRevision(root: string) {
  if (output(["git", "status", "--porcelain", "--untracked-files=all", "--ignore-submodules=none"], root)) return;
  return output(["git", "rev-parse", "--verify", "HEAD"], root);
}

function buildGhosttyKit(root: string, optimize: Optimize = "Debug") {
  return run(zigCommand(root, "build", "-Demit-macos-app=false", "-Dxcframework-target=native", ...optimizeArgs(optimize)), root);
}

async function populateCache(root: string, pin: CachePin, optimize: Optimize) {
  const { revision } = pin;
  const cache = cacheEntry(pin, optimize);
  if (existsSync(cache)) return;
  process.stdout.write(`GhosttyKit cache miss: ${cache}\n`);
  const staging = await mkdtemp(`${cache}.`);
  const checkout = join(staging, "source");
  const entry = join(staging, "entry");
  try {
    await run(["git", "-c", "core.hooksPath=/dev/null", "worktree", "add", "--detach", checkout, revision], root);
    try {
      await buildGhosttyKit(checkout, optimize);
      await mkdir(entry);
      for (const { local, cached } of artifacts) {
        await run(["/usr/bin/ditto", join(checkout, local), join(entry, cached)], checkout);
      }
    } finally {
      await run(["git", "worktree", "remove", "--force", checkout], root);
    }
    await rename(entry, cache);
  } finally {
    await rm(staging, { recursive: true, force: true });
  }
}

async function ensureCache(root: string, pin: CachePin, optimize: Optimize) {
  const cache = cacheEntry(pin, optimize);
  if (existsSync(cache)) {
    process.stdout.write(`GhosttyKit cache hit (skipping Zig): ${cache}\n`);
  } else {
    await mkdir(zigCacheRoot, { recursive: true });
    await run(["/usr/bin/lockf", "-k", `${cache}.lock`, process.execPath, import.meta.path, "--populate",
      root, pin.revision, pin.key, optimize], root);
  }
  return cache;
}

async function linkArtifacts(root: string, pin: CachePin) {
  const { revision } = pin;
  const cache = await ensureCache(root, pin, "Debug");
  if (cleanRevision(root) !== revision) return false;
  for (const { local, cached } of artifacts) {
    const destination = join(root, local);
    await mkdir(dirname(destination), { recursive: true });
    await symlink(join(cache, cached), destination);
  }
  return true;
}

export async function prepareWorktreeBuild(root: string) {
  const framework = join(root, "macos/GhosttyKit.xcframework");
  if (!lstatSync(framework, { throwIfNoEntry: false })?.isSymbolicLink()) return;
  const cache = dirname(readlinkSync(framework));
  if (dirname(cache) !== zigCacheRoot && dirname(cache) !== legacyZigCacheRoot) return;

  const revision = cleanRevision(root);
  const pin = revision ? { revision, key: cacheKey(root, revision) } : undefined;
  if (pin && cache === join(zigCacheRoot, pin.key) && existsSync(cache)) {
    process.stdout.write(`GhosttyKit cache hit (skipping Zig): ${cache}\n`);
    return;
  }

  for (const { local } of [...artifacts].reverse()) {
    const destination = join(root, local);
    if (lstatSync(destination, { throwIfNoEntry: false })?.isSymbolicLink()) await unlink(destination);
  }
  if (pin) await linkArtifacts(root, pin);
}

/**
 * The ReleaseFast GhosttyKit.xcframework for HEAD, built once per Zig input tree in a detached checkout and cached.
 * Zig writes the framework into the source tree, so building it in place would replace the Debug one.
 */
export async function releaseGhosttyKit(root: string) {
  if (output(["git", "status", "--porcelain", "--untracked-files=all", "--", ...zigInputs], root)) {
    throw new Error("Commit the Zig changes first: the Release GhosttyKit is built from HEAD.");
  }
  const revision = output(["git", "rev-parse", "--verify", "HEAD"], root);
  return join(await ensureCache(root, { revision, key: cacheKey(root, revision) }, "ReleaseFast"), "GhosttyKit.xcframework");
}

export async function sharedXcodeArgs() {
  const modules = join(cacheRoot, "xcode/ModuleCache.noindex");
  const packages = join(cacheRoot, "swiftpm");
  await mkdir(modules, { recursive: true });
  await mkdir(packages, { recursive: true });
  return ["-packageCachePath", packages, `CLANG_MODULE_CACHE_PATH=${modules}`];
}

async function main() {
  const [command, id, flag, base, ...rest] = Bun.argv.slice(2);
  if (command === "--populate") {
    const [, root, revision, key, optimize, ...extra] = Bun.argv.slice(2);
    if (!root || !revision || !/^(?:[a-f0-9]{40}|[a-f0-9]{64})$/.test(revision) || !key || extra.length ||
        key !== cacheKey(root, revision) || (optimize !== "Debug" && optimize !== "ReleaseFast")) {
      throw new Error("Invalid GhosttyKit cache pin");
    }
    await populateCache(root, { revision, key }, optimize);
    return;
  }
  if (command !== "new" || !id || !/^[a-zA-Z0-9_-]+$/.test(id) || rest.length ||
      (flag !== undefined && (flag !== "--base" || !base))) throw new Error(usage);

  const commonDir = output(["git", "rev-parse", "--path-format=absolute", "--git-common-dir"], repoRoot);
  const parent = join(dirname(dirname(realpathSync(commonDir))), "aberrant-wt");
  const root = join(parent, id);
  const revision = output(["git", "rev-parse", "--verify", "--end-of-options", `${base ?? "dev"}^{commit}`], repoRoot);
  await mkdir(parent, { recursive: true });
  await run(["git", "worktree", "add", "-b", `task/${id}`, root, revision], repoRoot);
  if (cleanRevision(root) !== revision || !await linkArtifacts(root, { revision, key: cacheKey(root, revision) })) {
    await buildGhosttyKit(root);
  }
  process.stdout.write(`${root}\n`);
}

if (import.meta.main) {
  try {
    await main();
  } catch (error) {
    console.error(error instanceof Error ? error.message : error);
    process.exitCode = 1;
  }
}

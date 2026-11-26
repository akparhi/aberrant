import { createHash } from "node:crypto";
import { existsSync, lstatSync, readlinkSync, realpathSync } from "node:fs";
import { mkdir, mkdtemp, rename, rm, symlink, unlink } from "node:fs/promises";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { repoRoot, toolEnv, zigCommand } from "./env";

const cacheRoot = join(homedir(), "Library/Caches/resonant");
const artifacts = [
  { local: "macos/GhosttyKit.xcframework", cached: "GhosttyKit.xcframework" },
  { local: "zig-out/share", cached: "share" },
];
const zigInputs = ["build.zig", "build.zig.zon", "mise.toml", "src", "pkg", "include", "po", "vendor"];
const usage = "Usage: bun resonant/scripts/worktree.ts new <id> [--base dev]";

function output(command: string[], cwd: string) {
  const result = Bun.spawnSync(command, { cwd, env: toolEnv });
  if (!result.success) throw new Error(result.stderr.toString().trim() || `${command[0]} failed`);
  return result.stdout.toString().trim();
}

async function run(command: string[], cwd: string) {
  const child = Bun.spawn(command, { cwd, env: toolEnv, stdout: "inherit", stderr: "inherit" });
  if (await child.exited !== 0) throw new Error(`${command[0]} failed`);
}

function zigTree(root: string) {
  return output(["git", "ls-tree", "HEAD", "--", ...zigInputs], root);
}

function zigCache(root: string) {
  const xcode = output(["/usr/bin/xcodebuild", "-version"], root);
  const key = createHash("sha256").update(JSON.stringify([process.arch, xcode, zigTree(root)])).digest("hex");
  return join(cacheRoot, "zig-native-v1", key);
}

async function populateCache(root: string, cache: string) {
  if (existsSync(cache)) return;
  process.stdout.write(`GhosttyKit cache miss: ${cache}\n`);
  await run(zigCommand(root, "build", "-Demit-macos-app=false", "-Dxcframework-target=native"), root);
  const staging = await mkdtemp(`${cache}.`);
  try {
    for (const { local, cached } of artifacts) {
      await run(["/usr/bin/ditto", join(root, local), join(staging, cached)], root);
    }
    await rename(staging, cache);
  } finally {
    await rm(staging, { recursive: true, force: true });
  }
  for (const { local } of artifacts) await rm(join(root, local), { recursive: true });
}

async function linkArtifacts(root: string, cache: string) {
  if (existsSync(cache)) {
    process.stdout.write(`GhosttyKit cache hit (skipping Zig): ${cache}\n`);
  } else {
    await mkdir(dirname(cache), { recursive: true });
    await run(["/usr/bin/lockf", "-k", `${cache}.lock`, process.execPath, import.meta.path, "--populate", root], root);
  }
  for (const { local, cached } of artifacts) {
    const destination = join(root, local);
    await mkdir(dirname(destination), { recursive: true });
    await symlink(join(cache, cached), destination);
  }
}

export async function prepareWorktreeBuild(root: string) {
  const framework = join(root, "macos/GhosttyKit.xcframework");
  if (!lstatSync(framework, { throwIfNoEntry: false })?.isSymbolicLink()) return;
  const target = readlinkSync(framework);
  if (dirname(dirname(target)) !== join(cacheRoot, "zig-native-v1")) return;

  const dirty = output(["git", "status", "--porcelain", "--untracked-files=all", "--", ...zigInputs], root);
  const cache = dirty ? undefined : zigCache(root);
  if (cache === dirname(target)) {
    process.stdout.write(`GhosttyKit cache hit (skipping Zig): ${cache}\n`);
    return;
  }

  for (const { local } of [...artifacts].reverse()) await unlink(join(root, local));
  if (cache) await linkArtifacts(root, cache);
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
  if (command === "--populate" && id && !flag) {
    await populateCache(id, zigCache(id));
    return;
  }
  if (command !== "new" || !id || !/^[a-zA-Z0-9_-]+$/.test(id) || rest.length ||
      (flag !== undefined && (flag !== "--base" || !base))) throw new Error(usage);

  const commonDir = output(["git", "rev-parse", "--path-format=absolute", "--git-common-dir"], repoRoot);
  const parent = join(dirname(dirname(realpathSync(commonDir))), "resonant-wt");
  const root = join(parent, id);
  const revision = output(["git", "rev-parse", "--verify", "--end-of-options", `${base ?? "dev"}^{commit}`], repoRoot);
  await mkdir(parent, { recursive: true });
  await run(["git", "worktree", "add", "-b", `task/${id}`, root, revision], repoRoot);
  await linkArtifacts(root, zigCache(root));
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

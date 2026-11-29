import { existsSync, mkdirSync, mkdtempSync, renameSync, rmSync } from "node:fs";
import { join, resolve } from "node:path";
import { parseArgs } from "node:util";
import { repoRoot } from "./env";
import { builtApp } from "./launch";
import { usageStrings } from "./usage-strings";

const appName = "Aberrant";
const cuaAppName = "Aberrant Computer Use";
const usage = "Usage: bun aberrant/scripts/install.ts [--dest <dir, default /Applications>] [--configuration Debug|Release] [--source <built app>] [--cua <built helper app>]";

function run(command: string[]) {
  const result = Bun.spawnSync(command, { stdout: "pipe", stderr: "pipe" });
  if (!result.success) throw new Error(`${command.join(" ")} failed (${result.exitCode}): ${result.stderr.toString().trim()}`);
  return result.stdout.toString().trim();
}

function buildCua() {
  const result = Bun.spawnSync([process.execPath, join(import.meta.dir, "build-cua.ts")], { stdout: "pipe", stderr: "inherit" });
  if (!result.success) throw new Error(`build-cua.ts failed (${result.exitCode})`);
  return result.stdout.toString().trim();
}

/** Replaces `target` with `staged` unless the two are byte-identical, so a repeat install touches nothing. */
function swapIfChanged(staged: string, target: string) {
  if (existsSync(target) && Bun.spawnSync(["/usr/bin/diff", "-rq", staged, target]).success) return;
  rmSync(target, { recursive: true, force: true });
  renameSync(staged, target);
}

function install() {
  if (process.platform !== "darwin") throw new Error("Install runs only on macOS");
  const { values } = parseArgs({ options: {
    dest: { type: "string", default: "/Applications" },
    configuration: { type: "string", default: "Release" },
    source: { type: "string" },
    cua: { type: "string" },
  }, allowPositionals: false });
  const { configuration } = values;
  if (configuration !== "Debug" && configuration !== "Release") throw new Error(usage);
  const source = resolve(values.source ?? builtApp(repoRoot, configuration));
  const dest = resolve(values.dest);
  const sourcePlist = join(source, "Contents/Info.plist");
  if (!existsSync(sourcePlist)) throw new Error(`Build the app first. Missing ${sourcePlist}`);

  const cuaSource = resolve(values.cua ?? buildCua());
  if (!existsSync(join(cuaSource, "Contents/Info.plist"))) throw new Error(`Missing computer-use helper at ${cuaSource}`);

  mkdirSync(dest, { recursive: true });
  const target = join(dest, `${appName}.app`);
  // Stage beside the target so the swap is one rename and a failed copy or signature leaves the old app alone.
  const staging = mkdtempSync(join(dest, `.${appName}-install-`));
  try {
    const staged = join(staging, `${appName}.app`);
    run(["/usr/bin/ditto", source, staged]);
    const plist = join(staged, "Contents/Info.plist");
    for (const key of ["CFBundleName", "CFBundleDisplayName"]) {
      run(["/usr/bin/plutil", "-replace", key, "-string", appName, plist]);
    }
    const info: unknown = JSON.parse(run(["/usr/bin/plutil", "-convert", "json", "-o", "-", plist]));
    if (typeof info !== "object" || info === null || Array.isArray(info)) throw new Error(`${plist} is not a dictionary`);
    for (const [key, text] of Object.entries(usageStrings(info))) {
      run(["/usr/bin/plutil", "-replace", key, "-string", text, plist]);
    }
    run(["/usr/bin/xattr", "-cr", staged]);
    // yagni: ad hoc signature, so TCC grants reset per build. A stable identity would keep them (PLAN open question 3).
    run(["/usr/bin/codesign", "--force", "--deep", "--sign", "-", "--preserve-metadata=entitlements", staged]);
    run(["/usr/bin/codesign", "--verify", "--deep", "--strict", staged]);
    swapIfChanged(staged, target);

    // The helper is already signed with its own identity; copy it beside the host so its TCC grants survive host rebuilds (D19).
    const stagedCua = join(staging, `${cuaAppName}.app`);
    run(["/usr/bin/ditto", cuaSource, stagedCua]);
    run(["/usr/bin/codesign", "--verify", "--strict", stagedCua]);
    swapIfChanged(stagedCua, join(dest, `${cuaAppName}.app`));
  } finally {
    rmSync(staging, { recursive: true, force: true });
  }
  process.stdout.write(`${target}\n${join(dest, `${cuaAppName}.app`)}\n`);
}

try {
  install();
} catch (error) {
  console.error(error instanceof Error ? error.message : "Install failed");
  process.exitCode = 1;
}

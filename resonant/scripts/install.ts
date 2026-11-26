import { existsSync, mkdirSync, mkdtempSync, renameSync, rmSync } from "node:fs";
import { join, resolve } from "node:path";
import { parseArgs } from "node:util";
import { repoRoot } from "./env";
import { builtApp } from "./launch";

const appName = "Resonant";
const usage = "Usage: bun resonant/scripts/install.ts [--dest <dir, default /Applications>] [--configuration Debug|Release] [--source <built app>]";

function run(command: string[]) {
  const result = Bun.spawnSync(command, { stdout: "pipe", stderr: "pipe" });
  if (!result.success) throw new Error(`${command.join(" ")} failed (${result.exitCode}): ${result.stderr.toString().trim()}`);
  return result.stdout.toString().trim();
}

function install() {
  if (process.platform !== "darwin") throw new Error("Install runs only on macOS");
  const { values } = parseArgs({ options: {
    dest: { type: "string", default: "/Applications" },
    configuration: { type: "string", default: "Release" },
    source: { type: "string" },
  }, allowPositionals: false });
  const { configuration } = values;
  if (configuration !== "Debug" && configuration !== "Release") throw new Error(usage);
  const source = resolve(values.source ?? builtApp(repoRoot, configuration));
  const dest = resolve(values.dest);
  const sourcePlist = join(source, "Contents/Info.plist");
  if (!existsSync(sourcePlist)) throw new Error(`Build the app first. Missing ${sourcePlist}`);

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
    run(["/usr/bin/xattr", "-cr", staged]);
    // yagni: ad hoc signature, so TCC grants reset per build. A stable identity would keep them (PLAN open question 3).
    run(["/usr/bin/codesign", "--force", "--deep", "--sign", "-", "--preserve-metadata=entitlements", staged]);
    run(["/usr/bin/codesign", "--verify", "--deep", "--strict", staged]);
    rmSync(target, { recursive: true, force: true });
    renameSync(staged, target);
  } finally {
    rmSync(staging, { recursive: true, force: true });
  }
  process.stdout.write(`${target}\n`);
}

try {
  install();
} catch (error) {
  console.error(error instanceof Error ? error.message : "Install failed");
  process.exitCode = 1;
}

import { existsSync, readFileSync } from "node:fs";
import { copyFile, mkdir, mkdtemp, rename, rm, writeFile } from "node:fs/promises";
import { homedir } from "node:os";
import { join, resolve } from "node:path";
import { toolEnv } from "./env";

const appName = "Aberrant Computer Use";
const bundleId = "dev.aberrant.app.cua";
const executable = "cua-driver";
const themeTool = "cua-cursor-theme";
const themeFile = "aberrant.cua-theme";
const iconName = "AberrantComputerUse";
const iconSource = join(import.meta.dir, "../cua/icon", `${iconName}.icon`);
const repository = "https://github.com/trycua/cua.git";
const usage = "Usage: bun aberrant/scripts/build-cua.ts [--source <upstream checkout>]";

function run(command: string[], cwd?: string) {
  const result = Bun.spawnSync(command, { cwd, env: toolEnv, stdout: "pipe", stderr: "inherit" });
  if (!result.success) throw new Error(`${command.join(" ")} failed (${result.exitCode})`);
  return result.stdout.toString().trim();
}

/** The cache key follows the icon too, so a changed icon rebuilds the helper. */
function iconDigest() {
  const hasher = new Bun.CryptoHasher("sha256");
  for (const file of ["icon.json", `Assets/${iconName}.png`]) hasher.update(readFileSync(join(iconSource, file)));
  return hasher.digest("hex").slice(0, 12);
}

function pinnedCommit(pin: unknown) {
  if (typeof pin !== "object" || pin === null || !("repository" in pin) || pin.repository !== repository ||
      !("commit" in pin) || typeof pin.commit !== "string" || !/^[0-9a-f]{40}$/.test(pin.commit)) {
    throw new Error(`pin.json must name ${repository} and a full commit SHA`);
  }
  return pin.commit;
}

function requireRevision(checkout: string, commit: string) {
  const head = run(["git", "rev-parse", "--verify", "HEAD"], checkout);
  if (head !== commit) throw new Error(`CUA checkout at ${head}; expected ${commit}`);
}

async function build() {
  const args = Bun.argv.slice(2);
  if (args.length && (args.length !== 2 || args[0] !== "--source" || !args[1])) throw new Error(usage);
  if (process.platform !== "darwin") throw new Error("The CUA helper builds only on macOS");
  const arch = run(["/usr/bin/uname", "-m"]);
  if (arch !== "arm64" && arch !== "x86_64") throw new Error(`Unsupported macOS architecture: ${arch}`);
  const target = arch === "arm64" ? "aarch64-apple-darwin" : "x86_64-apple-darwin";
  const commit = pinnedCommit(await Bun.file(join(import.meta.dir, "../cua/pin.json")).json());
  const source = args[1] ? resolve(args[1]) : undefined;
  if (source) requireRevision(source, commit);

  const cacheRoot = join(homedir(), "Library/Caches/aberrant/cua");
  const key = `v3-${commit}-${target}-${iconDigest()}`;
  const entry = join(cacheRoot, key);
  const bundle = join(entry, `${appName}.app`);
  if (existsSync(bundle)) {
    run(["/usr/bin/codesign", "--verify", "--strict", bundle]);
    process.stderr.write(`CUA cache hit: ${entry}\n`);
    return bundle;
  }

  process.stderr.write(`CUA cache miss: ${entry}\n`);
  await mkdir(cacheRoot, { recursive: true });
  const staging = await mkdtemp(join(cacheRoot, ".build-"));
  try {
    const checkout = join(staging, "source");
    await mkdir(checkout);
    run(["git", "init", "--quiet"], checkout);
    run(["git", "fetch", "--quiet", "--depth=1", source ?? repository, commit], checkout);
    run(["git", "-c", "core.hooksPath=/dev/null", "checkout", "--quiet", "--detach", "FETCH_HEAD"], checkout);
    requireRevision(checkout, commit);

    const workspace = join(checkout, "libs/cua-driver/rust");
    const artifacts = join(staging, "target");
    run(["cargo", "build", "--locked", "--release", "--target", target, "--target-dir", artifacts,
      "--package", executable, "--bin", executable,
      "--package", "cursor-theme-cli", "--bin", themeTool], workspace);

    const stagedEntry = join(staging, "entry");
    const stagedBundle = join(stagedEntry, `${appName}.app`);
    const contents = join(stagedBundle, "Contents");
    await mkdir(join(contents, "MacOS"), { recursive: true });
    await mkdir(join(contents, "Resources"));
    await copyFile(join(artifacts, target, "release", executable), join(contents, "MacOS", executable));
    await copyFile(join(artifacts, target, "release", themeTool), join(contents, "MacOS", themeTool));
    const themeSource = join(staging, "aberrant.lottie");
    run([process.execPath, join(import.meta.dir, "../cua/cursor-theme/build-theme.ts"), "--output", themeSource]);
    run([join(contents, "MacOS", themeTool), "build", themeSource, "--output", join(contents, "Resources", themeFile)]);
    await copyFile(join(checkout, "LICENSE.md"), join(contents, "Resources", "LICENSE.txt"));
    run(["/usr/bin/xcrun", "actool", iconSource, "--compile", join(contents, "Resources"), "--app-icon", iconName,
      "--platform", "macosx", "--minimum-deployment-target", "13.0",
      "--output-partial-info-plist", join(staging, "icon-partial.plist")]);
    await writeFile(join(contents, "Info.plist"), `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>${bundleId}</string>
  <key>CFBundleName</key><string>${appName}</string>
  <key>CFBundleDisplayName</key><string>${appName}</string>
  <key>CFBundleExecutable</key><string>${executable}</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleIconFile</key><string>${iconName}</string>
  <key>CFBundleIconName</key><string>${iconName}</string>
  <key>LSUIElement</key><true/>
  <key>NSScreenCaptureUsageDescription</key>
  <string>Aberrant Computer Use captures the screen when you ask an agent to interact with an app.</string>
  <key>NSAppleEventsUsageDescription</key>
  <string>Aberrant Computer Use sends Apple events when an action you request needs to control another app.</string>
</dict>
</plist>
`);
    run(["/usr/bin/codesign", "--force", "--sign", "-", stagedBundle]);
    run(["/usr/bin/codesign", "--verify", "--strict", stagedBundle]);

    try {
      await rename(stagedEntry, entry);
    } catch (error) {
      if (!(error instanceof Error && "code" in error &&
            (error.code === "EEXIST" || error.code === "ENOTEMPTY") && existsSync(bundle))) throw error;
      run(["/usr/bin/codesign", "--verify", "--strict", bundle]);
    }
    return bundle;
  } finally {
    await rm(staging, { recursive: true, force: true });
  }
}

try {
  process.stdout.write(`${await build()}\n`);
} catch (error) {
  process.stderr.write(`${error instanceof Error ? error.message : error}\n`);
  process.exitCode = 1;
}

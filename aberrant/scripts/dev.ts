import { existsSync, lstatSync, mkdirSync, writeFileSync } from "node:fs";
import { rename, symlink, unlink } from "node:fs/promises";
import { dirname, join } from "node:path";
import { repoRoot, toolEnv, zigCommand } from "./env";
import { builtApp, launchDebugApp } from "./launch";
import { prepareWorktreeBuild, releaseGhosttyKit, sharedXcodeArgs } from "./worktree";

async function run(command: string[], cwd: string, signal?: AbortSignal) {
  const child = Bun.spawn(command, { cwd, env: toolEnv, signal, killSignal: "SIGKILL", stdout: "inherit", stderr: "inherit" });
  const code = await child.exited;
  if (!signal?.aborted && code !== 0) throw new Error(`${command.join(" ")} exited with ${code}`);
}

async function build(root: string, app: string) {
  const macos = join(root, "macos");
  const framework = join(macos, "GhosttyKit.xcframework");
  await restoreDebugFramework(framework);
  const phase = existsSync(app) ? "incremental" : "clean";
  const start = performance.now();

  await prepareWorktreeBuild(root);
  if (lstatSync(framework, { throwIfNoEntry: false })?.isSymbolicLink()) {
    if (!existsSync(framework) || !existsSync(join(root, "zig-out/share/ghostty"))) {
      throw new Error(`Restore the cached GhosttyKit framework and zig-out/share in ${root}.`);
    }
  } else {
    await run(zigCommand(root, "build", "-Demit-macos-app=false", "-Dxcframework-target=native"), root);
  }
  await run([
    "/usr/bin/xcodebuild", "-project", "Ghostty.xcodeproj", "-scheme", "Ghostty",
    "-configuration", "Debug", "-derivedDataPath", join(macos, "build/DerivedData"),
    ...await sharedXcodeArgs(), `SYMROOT=${join(macos, "build")}`, "build",
  ], macos);
  if (!existsSync(app)) throw new Error(`Build succeeded but ${app} is missing`);
  process.stdout.write(`${phase} build: ${((performance.now() - start) / 1000).toFixed(2)} s\n${app}\n`);
}

const findWindow = String.raw`
import AppKit
import CoreGraphics
import Foundation

guard let pid = Int32(CommandLine.arguments[1]) else { exit(1) }
let previousPid = Int32(CommandLine.arguments[2])

func restoreFocus() -> Bool {
    guard let previousPid, let previous = NSRunningApplication(processIdentifier: previousPid) else { return true }
    let workspace = NSWorkspace.shared
    guard workspace.frontmostApplication?.processIdentifier == pid else { return true }
    let start = ProcessInfo.processInfo.systemUptime
    _ = previous.activate(options: [])
    let deadline = start + 1
    while ProcessInfo.processInfo.systemUptime < deadline {
        if workspace.frontmostApplication?.processIdentifier == previousPid {
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            fputs("Restored focus to PID \(previousPid) in \(Int(elapsed * 1000)) ms after detecting the test window.\n", stderr)
            return true
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.025))
    }
    fputs("Could not restore focus to PID \(previousPid) within one second.\n", stderr)
    return false
}
var lastWindow: Int?
for _ in 0..<100 {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    let owned = (windows as? [[String: Any]] ?? []).filter { $0[kCGWindowOwnerPID as String] as? Int32 == pid }
    if owned.contains(where: { $0[kCGWindowName as String] as? String == "Configuration Errors" }) {
        fputs("Ghostty opened a Configuration Errors window.\n", stderr)
        exit(2)
    }
    let terminal = owned.first { window in
        guard let bounds = window[kCGWindowBounds as String] as? [String: Double] else { return false }
        return window[kCGWindowLayer as String] as? Int == 0 &&
            (bounds["Width"] ?? 0) > 100 && (bounds["Height"] ?? 0) > 100
    }
    let id = terminal?[kCGWindowNumber as String] as? Int
    if let id, id == lastWindow {
        guard restoreFocus() else { exit(3) }
        print(id)
        exit(0)
    }
    lastWindow = id
    Thread.sleep(forTimeInterval: 0.1)
}
exit(1)
`;

async function captureWindow(root: string, scratch: string, pid: number, previousFrontmostPid: string | undefined, signal: AbortSignal) {
  const lookup = Bun.spawn(["/usr/bin/swift", "-e", findWindow, String(pid), previousFrontmostPid ?? ""], {
    cwd: root, env: toolEnv, signal, killSignal: "SIGKILL", stderr: "inherit", timeout: 30_000,
  });
  const [output, code] = await Promise.all([new Response(lookup.stdout).text(), lookup.exited]);
  if (signal.aborted) return;
  const window = output.trim();
  if (code !== 0 || !/^[1-9]\d*$/.test(window)) {
    throw new Error(`No visible Ghostty window for PID ${pid}. Run smoke in a logged-in macOS desktop session.`);
  }
  const screenshot = join(scratch, `smoke-${pid}.png`);
  await run(["/usr/sbin/screencapture", "-x", `-l${window}`, screenshot], root, signal);
  if (signal.aborted) return;
  if (!await Bun.file(screenshot).exists()) throw new Error(`screencapture did not write ${screenshot}`);
  process.stdout.write(`Window ${window} (PID ${pid}): ${screenshot}\n`);
}

const debugFrameworkAside = (framework: string) => `${framework}.debug`;

/** Puts the Debug framework back if a Release build was killed while it was set aside. */
async function restoreDebugFramework(framework: string) {
  const aside = debugFrameworkAside(framework);
  if (!lstatSync(aside, { throwIfNoEntry: false })) return;
  if (lstatSync(framework, { throwIfNoEntry: false })) await unlink(framework);
  await rename(aside, framework);
}

/** The Release app links the ReleaseFast GhosttyKit, swapped in at the project's framework path for the build only. */
async function buildRelease(root: string) {
  const macos = join(root, "macos");
  const framework = join(macos, "GhosttyKit.xcframework");
  const app = builtApp(root, "Release");
  const start = performance.now();
  await restoreDebugFramework(framework);
  const release = await releaseGhosttyKit(root);
  if (!existsSync(join(root, "zig-out/share/ghostty"))) throw new Error(`Run dev.ts build first: ${root}/zig-out/share is missing.`);
  await rename(framework, debugFrameworkAside(framework));
  try {
    await symlink(release, framework);
    await run([
      "/usr/bin/xcodebuild", "-project", "Ghostty.xcodeproj", "-scheme", "Ghostty",
      "-configuration", "Release", "-derivedDataPath", join(macos, "build/DerivedData"),
      ...await sharedXcodeArgs(), `SYMROOT=${join(macos, "build")}`,
      // The ReleaseFast GhosttyKit is built for this machine only, so the app is too.
      `ARCHS=${process.arch === "arm64" ? "arm64" : "x86_64"}`, "ENABLE_HARDENED_RUNTIME=NO", "CODE_SIGN_IDENTITY=-", "build",
    ], macos);
  } finally {
    await restoreDebugFramework(framework);
  }
  if (!existsSync(app)) throw new Error(`Build succeeded but ${app} is missing`);
  process.stdout.write(`Release build: ${((performance.now() - start) / 1000).toFixed(2)} s\n${app}\n`);
}

function worktreeRoot(id: string) {
  if (!/^[a-zA-Z0-9_-]+$/.test(id)) throw new Error(`Invalid worktree id: ${id}`);
  const git = Bun.spawnSync(["git", "rev-parse", "--path-format=absolute", "--git-common-dir"], { cwd: repoRoot });
  if (!git.success) throw new Error(git.stderr.toString().trim());
  const root = join(dirname(dirname(git.stdout.toString().trim())), "aberrant-wt", id);
  if (!existsSync(join(root, "build.zig.zon"))) throw new Error(`Worktree not found: ${root}`);
  return root;
}

try {
  const args = Bun.argv.slice(2);
  const release = args[0] === "build" && args.at(-1) === "--release";
  const [action, flag, id, ...rest] = release ? args.slice(0, -1) : args;
  if ((action !== "build" && action !== "run" && action !== "smoke") ||
      (flag !== undefined && (flag !== "--worktree" || !id || rest.length > 0))) {
    throw new Error(
      "Usage: bun aberrant/scripts/dev.ts <build|run|smoke> [--worktree ID]\n" +
      "       bun aberrant/scripts/dev.ts build [--worktree ID] --release\n" +
      "Use dev.ts run instead of zig build run. Zig's target build does not resolve the AberrantKit package.",
    );
  }
  const root = id ? worktreeRoot(id) : repoRoot;
  const app = join(root, "macos/build/Debug/Ghostty.app");
  if (release) {
    await buildRelease(root);
  } else if (action === "build") {
    await build(root, app);
  } else {
    const scratch = join(root, ".tmp");
    mkdirSync(scratch, { recursive: true });
    const ignore = join(scratch, ".gitignore");
    if (!existsSync(ignore)) writeFileSync(ignore, "*\n");
    await launchDebugApp({
      root, app, homePrefix: join(scratch, "ghostty-config-"),
      inspect: action === "smoke" ? (pid, previousPid, signal) => captureWindow(root, scratch, pid, previousPid, signal) : undefined,
    });
  }
} catch (error) {
  console.error(error instanceof Error ? error.message : error);
  process.exitCode = 1;
}

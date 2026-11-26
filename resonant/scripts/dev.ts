import { existsSync, lstatSync, mkdirSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { repoRoot, toolEnv, zigCommand } from "./env";
import { launchDebugApp } from "./launch";
import { prepareWorktreeBuild, sharedXcodeArgs } from "./worktree";

async function run(command: string[], cwd: string, signal?: AbortSignal) {
  const child = Bun.spawn(command, { cwd, env: toolEnv, signal, killSignal: "SIGKILL", stdout: "inherit", stderr: "inherit" });
  const code = await child.exited;
  if (!signal?.aborted && code !== 0) throw new Error(`${command.join(" ")} exited with ${code}`);
}

async function build(root: string, app: string) {
  const macos = join(root, "macos");
  const framework = join(macos, "GhosttyKit.xcframework");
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
import CoreGraphics
import Foundation

guard let pid = Int(CommandLine.arguments[1]) else { exit(1) }
var lastWindow: Int?
for _ in 0..<100 {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    let owned = (windows as? [[String: Any]] ?? []).filter { $0[kCGWindowOwnerPID as String] as? Int == pid }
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
        print(id)
        exit(0)
    }
    lastWindow = id
    Thread.sleep(forTimeInterval: 0.1)
}
exit(1)
`;

async function captureWindow(root: string, scratch: string, pid: number, signal: AbortSignal) {
  const lookup = Bun.spawn(["/usr/bin/swift", "-e", findWindow, String(pid)], {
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

function worktreeRoot(id: string) {
  if (!/^[a-zA-Z0-9_-]+$/.test(id)) throw new Error(`Invalid worktree id: ${id}`);
  const git = Bun.spawnSync(["git", "rev-parse", "--path-format=absolute", "--git-common-dir"], { cwd: repoRoot });
  if (!git.success) throw new Error(git.stderr.toString().trim());
  const root = join(dirname(dirname(git.stdout.toString().trim())), "resonant-wt", id);
  if (!existsSync(join(root, "build.zig.zon"))) throw new Error(`Worktree not found: ${root}`);
  return root;
}

try {
  const [action, flag, id, ...rest] = Bun.argv.slice(2);
  if ((action !== "build" && action !== "run" && action !== "smoke") ||
      (flag !== undefined && (flag !== "--worktree" || !id || rest.length > 0))) {
    throw new Error("Usage: bun resonant/scripts/dev.ts <build|run|smoke> [--worktree ID]");
  }
  const root = id ? worktreeRoot(id) : repoRoot;
  const app = join(root, "macos/build/Debug/Ghostty.app");
  if (action === "build") {
    await build(root, app);
  } else {
    const scratch = join(root, ".tmp");
    mkdirSync(scratch, { recursive: true });
    const ignore = join(scratch, ".gitignore");
    if (!existsSync(ignore)) writeFileSync(ignore, "*\n");
    await launchDebugApp({
      root, app, homePrefix: join(scratch, "ghostty-config-"),
      inspect: action === "smoke" ? (pid, signal) => captureWindow(root, scratch, pid, signal) : undefined,
    });
  }
} catch (error) {
  console.error(error instanceof Error ? error.message : error);
  process.exitCode = 1;
}

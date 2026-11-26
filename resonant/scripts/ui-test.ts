import { existsSync, mkdirSync, mkdtempSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { repoRoot, toolEnv } from "./env";
import { sharedXcodeArgs } from "./worktree";

const macos = join(repoRoot, "macos");
const build = join(macos, "build");
const app = join(build, "Debug/Ghostty.app");
const xcodebuild = "/usr/bin/xcodebuild";
const usage = "Usage: bun resonant/scripts/ui-test.ts --only <suite name without Tests>";
const desktopScript = String.raw`
ObjC.import("AppKit");
function run([action, bundle, path, previousPid]) {
  const workspace = $.NSWorkspace.sharedWorkspace;
  const running = $.NSRunningApplication.runningApplicationsWithBundleIdentifier(bundle);
  const count = Number(running.count);
  const frontmostPid = () => Number(workspace.frontmostApplication.processIdentifier);
  if (action === "save") {
    if (count > 0) throw new Error("Close the running " + bundle + " instance before testing.");
    return String(frontmostPid());
  }
  for (let i = 0; i < count; i++) {
    const instance = running.objectAtIndex(i);
    if (ObjC.unwrap(instance.bundleURL.path) === path) instance.forceTerminate;
  }
  const pid = Number(previousPid);
  if (frontmostPid() === pid) return;
  const previous = $.NSRunningApplication.runningApplicationWithProcessIdentifier(pid);
  previous.activateWithOptions(0);
  for (let i = 0; i < 20; i++) {
    if (frontmostPid() === pid) return;
    $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.05));
  }
  throw new Error("Could not restore focus to PID " + previousPid);
}
`;

function output(command: string[]) {
  const child = Bun.spawnSync(command, { cwd: macos, env: toolEnv });
  if (!child.success) throw new Error(child.stderr.toString().trim() || `${command[0]} failed`);
  return child.stdout.toString().trim();
}

function run(command: string[]) {
  return Bun.spawn(command, { cwd: macos, env: toolEnv, stdout: "inherit", stderr: "inherit" });
}

async function runLocked(testArgs: string[]) {
  const bundle = output(["/usr/bin/plutil", "-extract", "CFBundleIdentifier", "raw", join(app, "Contents/Info.plist")]);
  const desktop = ["/usr/bin/osascript", "-l", "JavaScript", "-e", desktopScript];
  const previousPid = output([...desktop, "save", bundle, app]);
  if (!/^[1-9]\d*$/.test(previousPid)) throw new Error("No frontmost app found. Run in a logged-in desktop session.");

  const child = run([xcodebuild, ...testArgs]);
  const stop = () => child.kill("SIGTERM");
  process.on("SIGINT", stop);
  process.on("SIGTERM", stop);
  try {
    return await child.exited;
  } finally {
    process.off("SIGINT", stop);
    process.off("SIGTERM", stop);
    output([...desktop, "restore", bundle, app, previousPid]);
    process.stdout.write(`Previous frontmost app restored (PID ${previousPid}).\n`);
  }
}

function executedTests(result: string) {
  const summary: unknown = JSON.parse(output([
    "/usr/bin/xcrun", "xcresulttool", "get", "test-results", "summary", "--path", result,
  ]));
  if (typeof summary !== "object" || !summary || !("totalTestCount" in summary) || !("skippedTests" in summary) ||
      typeof summary.totalTestCount !== "number" || typeof summary.skippedTests !== "number") {
    throw new Error("Unexpected xcresult test summary");
  }
  return summary.totalTestCount - summary.skippedTests;
}

async function main(args: string[]) {
  if (args[0] === "--run-locked") return runLocked(args.slice(1));
  const [flag, suite, ...extra] = args;
  if (flag !== "--only" || !suite || !/^[A-Za-z][A-Za-z0-9_]*$/.test(suite) || extra.length) throw new Error(usage);

  const automationTool = "/usr/bin/automationmodetool";
  if (existsSync(automationTool) && output([automationTool]).includes("Automation Mode is disabled.")) {
    throw new Error("macOS Automation Mode is disabled. Enable UI Automation before running XCTest.");
  }

  const scratch = join(repoRoot, ".tmp");
  mkdirSync(scratch, { recursive: true });
  const ignore = join(scratch, ".gitignore");
  if (!existsSync(ignore)) writeFileSync(ignore, "*\n");
  const result = join(mkdtempSync(join(scratch, "ui-test-")), "results.xcresult");
  if (!existsSync(join(macos, "GhosttyKit.xcframework")) || !existsSync(join(repoRoot, "zig-out/share/ghostty"))) {
    const status = await run([process.execPath, join(import.meta.dir, "dev.ts"), "build"]).exited;
    if (status !== 0) throw new Error(`App build failed (${status})`);
  }
  const project = [
    "-project", "Ghostty.xcodeproj", "-scheme", "Ghostty", "-configuration", "Debug",
    "-destination", "platform=macOS,arch=arm64", "-derivedDataPath", join(build, "DerivedData"),
    ...await sharedXcodeArgs(), `SYMROOT=${build}`,
  ];
  const status = await run([xcodebuild, ...project, "build-for-testing"]).exited;
  if (status !== 0) throw new Error(`Build for testing failed (${status})`);

  const code = await run([
    "/usr/bin/lockf", "-k", `/tmp/resonant-ui-${process.getuid?.()}.lock`, process.execPath, import.meta.path, "--run-locked",
    ...project, "-parallel-testing-enabled", "NO", "-test-timeouts-enabled", "YES",
    "-maximum-test-execution-time-allowance", "60", `-only-testing:GhosttyUITests/${suite}Tests`,
    "-resultBundlePath", result, "test-without-building",
  ]).exited;
  if (!existsSync(result)) throw new Error(`No XCTest results for ${suite} (exit ${code})`);
  const count = executedTests(result);
  process.stdout.write(`Executed tests: ${count}\nResults: ${result}\n`);
  if (count <= 0) throw new Error(`No tests executed for ${suite}`);
  return code;
}

try {
  process.exitCode = await main(Bun.argv.slice(2));
} catch (error) {
  console.error(error instanceof Error ? error.message : error);
  process.exitCode = 1;
}

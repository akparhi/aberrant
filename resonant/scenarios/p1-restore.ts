import assert from "node:assert/strict";
import { randomBytes, randomUUID } from "node:crypto";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { createConnection } from "node:net";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { repoRoot, toolEnv } from "../scripts/env";
import { builtApp } from "../scripts/launch";

// Launches on one home: twice with AppKit persistence on (window-save-state = always), then once with it off.
// workspace.json brings the workspace window's tabs back every time; AppKit brings back only the stock window.

const uiLock = `/tmp/resonant-ui-${process.getuid?.()}.lock`;
const app = builtApp(repoRoot, "Debug");
const token = randomBytes(32).toString("hex");
const project = "restore";
const tabs = { shell: randomUUID().toUpperCase(), agent: randomUUID().toUpperCase(), notes: randomUUID().toUpperCase(),
  gone: randomUUID().toUpperCase() };

type Tab = { id: string; kind: string; path?: string };
type Snapshot = { selectedProject: string | null; projects: { id: string; selectedTab: string | null; tabs: Tab[] }[];
  materializedTabs: string[] };
type Windows = { workspace: number; stock: number; workspaceRestorable: boolean };

const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail}\n`);

const windowProbe = String.raw`
import AppKit
let pid = Int32(CommandLine.arguments[1])!
let want = Int(CommandLine.arguments[2])!
let previous = Int32(CommandLine.arguments[3]).flatMap { NSRunningApplication(processIdentifier: $0) }
var count = -1
for _ in 0..<200 {
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    count = all.filter {
        let bounds = $0[kCGWindowBounds as String] as? [String: Double] ?? [:]
        return $0[kCGWindowOwnerPID as String] as? Int32 == pid && $0[kCGWindowLayer as String] as? Int == 0 &&
            (bounds["Width"] ?? 0) > 100 && (bounds["Height"] ?? 0) > 100
    }.count
    if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { _ = previous?.activate(options: []) }
    if count == want { break }
    Thread.sleep(forTimeInterval: 0.05)
}
print(count)
`;

function frontmostPid() {
  const front = Bun.spawnSync(["/usr/bin/lsappinfo", "front"]);
  const info = Bun.spawnSync(["/usr/bin/lsappinfo", "info", "-only", "pid", front.stdout.toString().trim()]);
  return info.stdout.toString().match(/\bpid\s*=\s*(\d+)/)?.[1] ?? "";
}

/** Waits until the app shows `want` regular windows, handing focus back to the previous app meanwhile. */
function onscreenWindows(pid: number, want: number, previous: string) {
  const probe = Bun.spawnSync(["/usr/bin/swift", "-e", windowProbe, String(pid), String(want), previous],
    { env: toolEnv, timeout: 60_000 });
  assert.equal(probe.exitCode, 0, probe.stderr.toString());
  return Number(probe.stdout.toString().trim());
}

function savedTab(id: string, content: unknown) {
  return { id: { rawValue: id }, content, titleOverride: null, origin: null, isPreview: false };
}

function writeGhosttyConfig(home: string, saveState: "always" | "never") {
  writeFileSync(join(home, "config/ghostty/config.ghostty"),
    `window-save-state = ${saveState}\nconfirm-close-surface = false\nquit-after-last-window-closed = true\n`);
}

function writeFixture(home: string) {
  const projectDir = join(home, "project");
  mkdirSync(join(home, "config/ghostty"), { recursive: true });
  mkdirSync(join(home, "state"), { recursive: true, mode: 0o700 });
  mkdirSync(projectDir, { recursive: true });
  writeFileSync(join(projectDir, "notes.md"), "# Notes\n");
  writeFileSync(join(home, "config/resonant.json"), JSON.stringify({
    projects: [{ name: project, cwd: projectDir, color: "purple" }],
  }));
  const terminal = { kind: "terminal", session: { launcher: null, pullRequests: [], dismissedPullRequests: [] } };
  writeFileSync(join(home, "state/workspace.json"), JSON.stringify({
    version: 1,
    selectedProject: { rawValue: project },
    sidebarCollapsed: false,
    projects: {
      [project]: {
        selectedTab: { rawValue: tabs.agent },
        panel: null,
        tabs: [
          savedTab(tabs.shell, terminal),
          savedTab(tabs.agent, terminal),
          savedTab(tabs.notes, { kind: "file", path: { rawValue: "notes.md" } }),
          savedTab(tabs.gone, { kind: "file", path: { rawValue: "gone.md" } }),
        ],
      },
    },
  }));
}

async function control(socketPath: string, inspect: (call: (method: string, params?: unknown) => Promise<unknown>) => Promise<void>) {
  for (let attempt = 0; !existsSync(socketPath); attempt++) {
    if (attempt > 200) throw new Error(`No control socket at ${socketPath}`);
    await Bun.sleep(50);
  }
  const socket = createConnection(socketPath);
  const frames = createInterface({ input: socket, crlfDelay: Infinity })[Symbol.asyncIterator]();
  socket.on("error", () => socket.destroy());
  let id = 0;
  async function call(method: string, params?: unknown) {
    const op = method === "debug.perform" ? { client: "p1-restore", key: randomUUID() } : undefined;
    socket.write(JSON.stringify({ jsonrpc: "2.0", id: ++id, method, params, op }) + "\n");
    const next = await frames.next();
    assert.ok(!next.done, `Connection closed during ${method}`);
    const reply = JSON.parse(next.value);
    assert.ok("result" in reply, `${method} failed: ${JSON.stringify(reply.error)}`);
    return reply.result;
  }
  try {
    await call("hello", { protocol: 1, client: "resonant-harness", token });
    await inspect(call);
  } finally {
    socket.destroy();
  }
}

/** Launches the app on `home`, runs `inspect`, then quits it through NSApp.terminate so AppKit saves its state. */
async function launch(home: string, stockWindows: number, inspect: (call: (method: string, params?: unknown) => Promise<unknown>) => Promise<void>) {
  const executable = join(app, "Contents/MacOS/ghostty");
  const env: Record<string, string | undefined> = {
    ...toolEnv,
    RESONANT_HOME: home,
    RESONANT_HARNESS_TOKEN: token,
    XDG_CONFIG_HOME: join(home, "config"),
    XDG_DATA_HOME: join(home, "data"),
    XDG_STATE_HOME: join(home, "state"),
    XDG_CACHE_HOME: join(home, "cache"),
    CFFIXED_USER_HOME: join(home, "user"),
    LLVM_PROFILE_FILE: join(home, "%p.profraw"),
    GHOSTTY_CONFIG_PATH: undefined,
  };
  const previous = frontmostPid();
  const child = Bun.spawn([executable], { cwd: home, env, stdout: "ignore", stderr: "ignore" });
  try {
    assert.equal(onscreenWindows(child.pid, 1 + stockWindows, previous), 1 + stockWindows, "windows on screen at launch");
    await control(join(home, "state/control.sock"), async call => {
      await inspect(call);
      await call("debug.perform", { action: "quit", target: "" });
    });
    const code = await Promise.race([child.exited, Bun.sleep(10_000).then(() => "timeout")]);
    assert.equal(code, 0, "the app quits cleanly");
  } finally {
    if (child.exitCode === null) {
      child.kill("SIGKILL");
      await child.exited;
    }
  }
}

async function checkWorkspace(call: (method: string, params?: unknown) => Promise<unknown>, label: string) {
  const snapshot = await call("debug.snapshot") as Snapshot;
  const restored = snapshot.projects.find(entry => entry.id === project);
  assert.ok(restored, `${label}: project is configured`);
  assert.equal(snapshot.selectedProject, project);
  assert.deepEqual(restored.tabs.map(tab => [tab.id, tab.kind]),
    [[tabs.shell, "terminal"], [tabs.agent, "terminal"], [tabs.notes, "file"]], `${label}: tabs in order, gone.md dropped`);
  assert.equal(restored.selectedTab, tabs.agent, `${label}: selection`);
  assert.deepEqual(snapshot.materializedTabs, [tabs.agent, tabs.shell].sort(), `${label}: terminals recreated, file waits`);
  pass(`${label} tabs`, "shell, agent and notes.md restored, gone.md dropped, agent selected, both terminals live");
}

async function checkWindows(call: (method: string, params?: unknown) => Promise<unknown>, label: string, stock: number) {
  const windows = await call("debug.perform", { action: "windows", target: "" }) as Windows;
  assert.deepEqual(windows, { workspace: 1, stock, workspaceRestorable: false }, `${label}: windows`);
  pass(`${label} windows`, `one workspace window, not restorable, and ${stock} stock`);
}

async function main() {
  assert.ok(existsSync(join(app, "Contents/Info.plist")), `Build the app first. Missing ${app}`);
  const home = mkdtempSync("/tmp/rsn-restore-");
  try {
    writeFixture(home);
    writeGhosttyConfig(home, "always");
    const workspaceFile = join(home, "state/workspace.json");
    const seeded = statSync(workspaceFile).mtimeMs;

    await launch(home, 0, async call => {
      await checkWorkspace(call, "first launch");
      await checkWindows(call, "first launch", 0);
      await call("debug.perform", { action: "stock-window", target: "" });
      await checkWindows(call, "after opening a stock window", 1);
    });

    const saved = readFileSync(workspaceFile, "utf8");
    assert.ok(statSync(workspaceFile).mtimeMs > seeded && !saved.includes("gone.md"), "workspace.json rewritten at quit");
    pass("persist", "workspace.json rewritten without gone.md");
    await launch(home, 1, async call => {
      await checkWorkspace(call, "relaunch");
      await checkWindows(call, "relaunch", 1);
    });

    // AppKit keeps its state per bundle id, outside the isolated home. Quitting under "never" discards it.
    writeGhosttyConfig(home, "never");
    await launch(home, 0, async call => {
      await checkWorkspace(call, "relaunch without AppKit state");
      await checkWindows(call, "relaunch without AppKit state", 0);
    });
  } finally {
    rmSync(home, { recursive: true, force: true });
  }
}

if (process.env.RESONANT_UI_LOCKED !== "1") {
  const locked = Bun.spawn(["/usr/bin/lockf", "-k", uiLock, process.execPath, import.meta.path], {
    env: { ...process.env, RESONANT_UI_LOCKED: "1" }, stdout: "inherit", stderr: "inherit",
  });
  process.exitCode = await locked.exited;
} else {
  try {
    await main();
  } catch (error) {
    console.error(error instanceof Error ? error.message : "Scenario failed");
    process.exitCode = 1;
  }
}

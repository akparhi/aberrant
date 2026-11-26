import assert from "node:assert/strict";
import { randomBytes, randomUUID } from "node:crypto";
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createConnection } from "node:net";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { repoRoot, toolEnv } from "../scripts/env";
import { builtApp } from "../scripts/launch";

// Opens six clean files and expects three live editors (D18), makes four dirty and expects all four live, opens a
// live and a stale diff, then kills the app and relaunches on the same home, where every tab must come back.

const uiLock = `/tmp/resonant-ui-${process.getuid?.()}.lock`;
const app = builtApp(repoRoot, "Debug");
const captures = join(repoRoot, ".tmp/verify/p3-14");
const token = randomBytes(32).toString("hex");
const project = "editor-cap";
const files = ["one.swift", "two.ts", "three.json", "four.md", "five.swift", "six.txt"];
const typed = "// edited\n";

type Call = (method: string, params?: unknown) => Promise<unknown>;
type Tab = { id: string; kind: string; path?: string; hasUnsavedEdits: boolean };
type Snapshot = { selectedProject: string | null; projects: { id: string; selectedTab: string | null; tabs: Tab[] }[] };
type Documents = {
  live: string[];
  alive: number;
  mounted: { tab: string; kind: string; loaded: boolean; text: string; focused: boolean } | null;
};

const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail}\n`);

function git(cwd: string, ...args: string[]) {
  const run = Bun.spawnSync(["/usr/bin/git", "-c", "user.name=fixture", "-c", "user.email=fixture@example.com",
    "-c", "commit.gpgsign=false", ...args], { cwd, env: toolEnv });
  assert.equal(run.exitCode, 0, `git ${args.join(" ")}: ${run.stderr.toString()}`);
}

function writeFixture(home: string) {
  const projectDir = join(home, "project");
  mkdirSync(join(home, "config/ghostty"), { recursive: true });
  mkdirSync(join(home, "state"), { recursive: true, mode: 0o700 });
  mkdirSync(projectDir, { recursive: true });
  copyFileSync(join(repoRoot, "resonant/fixtures/base/ghostty/config.ghostty"), join(home, "config/ghostty/config.ghostty"));
  for (const [index, name] of files.entries()) {
    writeFileSync(join(projectDir, name), `${name} line 1\n`.repeat(40 + index));
  }
  writeFileSync(join(projectDir, "changed.md"), "# Changed\n\nbefore\n");
  writeFileSync(join(projectDir, "clean.md"), "# Clean\n");
  git(projectDir, "init", "-q", "-b", "main");
  git(projectDir, "add", ".");
  git(projectDir, "commit", "-q", "-m", "fixture");
  writeFileSync(join(projectDir, "changed.md"), "# Changed\n\nafter\n");
  writeFileSync(join(home, "config/resonant.json"), JSON.stringify({
    projects: [{ name: project, cwd: projectDir, color: "purple" }],
  }));
  return projectDir;
}

/** Waits for the workspace window, handing focus back to the app that had it. */
const windowProbe = String.raw`
import AppKit
let pid = Int32(CommandLine.arguments[1])!
let previous = Int32(CommandLine.arguments[2]).flatMap { NSRunningApplication(processIdentifier: $0) }
for _ in 0..<400 {
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    let window = all.first {
        let bounds = $0[kCGWindowBounds as String] as? [String: Double] ?? [:]
        return $0[kCGWindowOwnerPID as String] as? Int32 == pid && $0[kCGWindowLayer as String] as? Int == 0 &&
            (bounds["Width"] ?? 0) > 100 && (bounds["Height"] ?? 0) > 100
    }
    if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { _ = previous?.activate(options: []) }
    if let number = window?[kCGWindowNumber as String] as? Int { print(number); exit(0) }
    Thread.sleep(forTimeInterval: 0.05)
}
exit(1)
`;

function frontmostPid() {
  const front = Bun.spawnSync(["/usr/bin/lsappinfo", "front"]);
  const info = Bun.spawnSync(["/usr/bin/lsappinfo", "info", "-only", "pid", front.stdout.toString().trim()]);
  return info.stdout.toString().match(/\bpid\s*=\s*(\d+)/)?.[1] ?? "";
}

function workspaceWindow(pid: number, previous: string) {
  const probe = Bun.spawnSync(["/usr/bin/swift", "-e", windowProbe, String(pid), previous], { env: toolEnv, timeout: 60_000 });
  assert.equal(probe.exitCode, 0, `no workspace window: ${probe.stderr.toString()}`);
  return Number(probe.stdout.toString().trim());
}

function capture(window: number, name: string) {
  mkdirSync(captures, { recursive: true });
  const path = join(captures, `${name}.png`);
  const shot = Bun.spawnSync(["/usr/sbin/screencapture", "-x", "-o", `-l${window}`, path]);
  assert.equal(shot.exitCode, 0, `capture ${name}: ${shot.stderr.toString()}`);
  return path;
}

async function control(socketPath: string, inspect: (call: Call) => Promise<void>) {
  for (let attempt = 0; !existsSync(socketPath); attempt++) {
    if (attempt > 400) throw new Error(`No control socket at ${socketPath}`);
    await Bun.sleep(50);
  }
  const socket = createConnection(socketPath);
  const frames = createInterface({ input: socket, crlfDelay: Infinity })[Symbol.asyncIterator]();
  socket.on("error", () => socket.destroy());
  let id = 0;
  const call: Call = async (method, params) => {
    const op = method === "hello" ? undefined : { client: "p3-editor-cap", key: randomUUID() };
    socket.write(JSON.stringify({ jsonrpc: "2.0", id: ++id, method, params, op }) + "\n");
    const next = await frames.next();
    assert.ok(!next.done, `Connection closed during ${method}`);
    const reply = JSON.parse(next.value);
    assert.ok("result" in reply, `${method} failed: ${JSON.stringify(reply.error)}`);
    return reply.result;
  };
  try {
    await call("hello", { protocol: 1, client: "resonant-harness", token });
    await inspect(call);
  } finally {
    socket.destroy();
  }
}

/** Launches the app on `home`, runs `inspect`, then kills it, so the relaunch sees only what was saved as it went. */
async function launch(home: string, inspect: (call: Call, window: number) => Promise<void>) {
  const env: Record<string, string | undefined> = {
    ...toolEnv,
    RESONANT_HOME: home,
    RESONANT_HARNESS_TOKEN: token,
    GHOSTTY_CONFIG_PATH: join(home, "config/ghostty/config.ghostty"),
    XDG_CONFIG_HOME: join(home, "config"),
    XDG_DATA_HOME: join(home, "data"),
    XDG_STATE_HOME: join(home, "state"),
    XDG_CACHE_HOME: join(home, "cache"),
    CFFIXED_USER_HOME: join(home, "user"),
    LLVM_PROFILE_FILE: join(home, "%p.profraw"),
  };
  const previous = frontmostPid();
  const child = Bun.spawn([join(app, "Contents/MacOS/ghostty")], { cwd: home, env, stdout: "ignore", stderr: "ignore" });
  try {
    const window = workspaceWindow(child.pid, previous);
    await control(join(home, "state/control.sock"), call => inspect(call, window));
  } finally {
    child.kill("SIGKILL");
    await child.exited;
  }
}

async function until<T>(label: string, read: () => Promise<T>, done: (value: T) => boolean, timeoutMs = 15_000) {
  const deadline = Date.now() + timeoutMs;
  let value = await read();
  while (!done(value)) {
    if (Date.now() > deadline) throw new Error(`Timed out waiting for ${label}: ${JSON.stringify(value)}`);
    await Bun.sleep(50);
    value = await read();
  }
  return value;
}

const snapshot = async (call: Call) => await call("debug.snapshot") as Snapshot;
const documents = async (call: Call) => await call("debug.perform", { action: "documents", target: "" }) as Documents;
const tabsOf = (state: Snapshot) => state.projects.find(entry => entry.id === project)?.tabs ?? [];

/** Selects the tab and waits until its editor or diff has loaded, holds focus, and, for a file, shows `text`. */
async function select(call: Call, tab: string, text?: string) {
  await call("workspace.tab.select", { tab_id: tab });
  return (await until(`tab ${tab} shown`, () => documents(call), state => state.mounted?.tab === tab &&
    state.mounted.loaded && state.mounted.focused && (text === undefined || state.mounted.text === text))).mounted!;
}

async function firstLaunch(call: Call, window: number, projectDir: string) {
  let state = await snapshot(call);
  if (state.selectedProject !== project) await call("workspace.project.select", { project_id: project });

  const opened: string[] = [];
  for (const name of files) {
    await call("debug.perform", { action: "document-open", target: `file:${name}` });
    state = await until(`${name} opened`, () => snapshot(call), next => tabsOf(next).length === opened.length + 1);
    const tab = tabsOf(state).at(-1)!;
    assert.deepEqual([tab.kind, tab.path], ["file", name]);
    opened.push(tab.id);
    const disk = readFileSync(join(projectDir, name), "utf8");
    await until(`${name} shows the file on disk`, () => documents(call), next => next.mounted?.tab === tab.id &&
      next.mounted.loaded && next.mounted.focused && next.mounted.text === disk);
  }
  const capped = await until("released editors freed", () => documents(call), next => next.alive === 3);
  assert.deepEqual(capped.live, opened.slice(3).sort(), "the three most recent clean editors stay live");
  pass("cap", `six clean files open, live ${capped.live.length}, alive ${capped.alive} (the last three)`);

  // A released editor reloads from disk, so it shows a change made while it was not live.
  writeFileSync(join(projectDir, files[0]), "// changed on disk\n");
  const dirty = opened.slice(0, 4);
  for (const tab of dirty) {
    const name = files[opened.indexOf(tab)];
    await select(call, tab, readFileSync(join(projectDir, name), "utf8"));
    assert.equal(await call("debug.perform", { action: "document-type", target: tab }), true, `typed into ${name}`);
    await until(`${name} marked unsaved`, () => snapshot(call),
      next => tabsOf(next).find(entry => entry.id === tab)?.hasUnsavedEdits === true);
  }
  for (const tab of opened.slice(4)) await select(call, tab);
  const kept = await until("clean editors over the cap freed", () => documents(call), next => next.alive === next.live.length);
  assert.ok(dirty.every(tab => kept.live.includes(tab)), `all four unsaved editors live: ${JSON.stringify(kept.live)}`);
  assert.ok(kept.live.length - dirty.length <= 3, "at most three clean editors live");
  const draft = await select(call, dirty[0]);
  assert.ok(draft.text.startsWith(typed), "the first unsaved editor still holds its draft");
  const unsaved = capture(window, "unsaved");
  pass("dirty", `a released editor reloaded the file changed on disk; four unsaved editors live with ${kept.live.length - dirty.length} clean, draft kept; ${unsaved}`);

  await call("workspace.tab.close", { tab_id: opened[4] });
  const closed = await until("closed editor freed", () => documents(call), next => !next.live.includes(opened[4]) &&
    next.alive === next.live.length);
  pass("close", `closing five.swift drops its editor, live ${closed.live.length}, alive ${closed.alive}`);

  await call("debug.perform", { action: "document-open", target: "diff:changed.md" });
  state = await until("diff opened", () => snapshot(call), next => tabsOf(next).some(tab => tab.kind === "diff"));
  const diffTab = tabsOf(state).find(tab => tab.kind === "diff")!;
  await until("diff shown", () => documents(call), next => next.mounted?.tab === diffTab.id && next.mounted.kind === "diff" &&
    next.mounted.loaded);
  const diffShot = capture(window, "diff");
  await call("debug.perform", { action: "document-open", target: "diff:clean.md" });
  state = await until("stale diff dropped", () => snapshot(call), next =>
    !tabsOf(next).some(tab => tab.path === "clean.md") && next.projects.find(entry => entry.id === project)?.selectedTab !== null);
  pass("diff", `changed.md diff shown, clean.md diff closed on load; ${diffShot}`);

  return tabsOf(state).map(tab => ({ id: tab.id, kind: tab.kind, path: tab.path }));
}

async function relaunch(call: Call, window: number, projectDir: string,
  expected: { id: string; kind: string; path?: string }[]) {
  const state = await snapshot(call);
  assert.deepEqual(tabsOf(state).map(tab => ({ id: tab.id, kind: tab.kind, path: tab.path })), expected,
    "every tab returns in order");
  pass("restore", `${expected.length} tabs returned: ${expected.map(tab => `${tab.kind}:${tab.path}`).join(", ")}`);

  for (const tab of expected.filter(entry => entry.kind === "file")) {
    const mounted = await select(call, tab.id, readFileSync(join(projectDir, tab.path!), "utf8"));
    assert.equal(mounted.kind, "file");
  }
  const after = await snapshot(call);
  assert.ok(tabsOf(after).every(tab => !tab.hasUnsavedEdits), "restored file tabs load clean from disk");
  const live = await until("restored editors capped", () => documents(call), next => next.alive === 3);
  assert.equal(live.live.length, 3, "three live clean editors after visiting every file tab");
  const restored = capture(window, "restored");
  pass("reload", `every file tab reloads from disk clean, live ${live.live.length}; ${restored}`);

  git(projectDir, "checkout", "--", "changed.md");
  const diff = expected.find(tab => tab.kind === "diff")!;
  await call("workspace.tab.select", { tab_id: diff.id });
  await until("restored stale diff dropped", () => snapshot(call), next => !tabsOf(next).some(tab => tab.id === diff.id));
  pass("stale", "the restored diff closes on select once its file is clean");
}

async function main() {
  assert.ok(existsSync(join(app, "Contents/Info.plist")), `Build the app first. Missing ${app}`);
  const home = mkdtempSync("/tmp/rsn-editor-cap-");
  try {
    const projectDir = writeFixture(home);
    let expected: { id: string; kind: string; path?: string }[] = [];
    await launch(home, async (call, window) => { expected = await firstLaunch(call, window, projectDir); });
    await launch(home, (call, window) => relaunch(call, window, projectDir, expected));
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

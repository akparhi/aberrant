// A tab runs a stand-in for Claude that has no hooks: a `sleep` inside a `sh` job, so the Claude pid is not its
// group leader. A `sessions/<pid>.json` record names that pid and its start time, so the panel maps the tab to the
// fixture session by pid and shows its task files, which only the Claude adapter reads. A decoy record names the leader
// with a wrong start time, so a pid-only match would find two sessions and show nothing. An edited task file updates
// the list, removing the task directory removes its rows, and writing it again brings them back. Then
// `resonant todos set` with the tab's token publishes a list that takes over from the Claude list in the same tab.
// It takes the UI lock itself, and focus while it runs, because it drives the window through accessibility.
import assert from "node:assert/strict";
import { randomBytes, randomUUID } from "node:crypto";
import { cpSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { createConnection } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { repoRoot, toolEnv } from "../scripts/env";
import { builtApp } from "../scripts/launch";

const uiLock = `/tmp/resonant-ui-${process.getuid?.()}.lock`;
const lockHeld = "RESONANT_UI_LOCK_HELD";
const app = builtApp(repoRoot, "Debug");
const cli = join(app, "Contents/MacOS/resonant");
const token = randomBytes(32).toString("hex");
const project = "adapters";
const shots = join(repoRoot, ".tmp/verify/p6-09d");
const fixture = join(repoRoot, "resonant/fixtures/todos/claude-2.1.332");
const sessionID = "6d69290c-2b22-4ab7-81e6-096e7ff4e396";
// The first task is PB-04's recorded file; the other two follow its shape.
const tasks = [
  { id: "2", subject: "Count the marbles", description: "Count each color.", status: "pending", blocks: [], blockedBy: ["1"] },
  { id: "3", subject: "Label the jars", description: "One label per color.", status: "pending", blocks: [], blockedBy: [] },
];
const published = [
  { id: "p1", text: "Review the adapter wiring", status: "completed" },
  { id: "p2", text: "Publish over the Claude list", status: "pending" },
];

const probeSource = String.raw`
import AppKit
import ApplicationServices

struct Failure: Error, CustomStringConvertible { let description: String }

func attribute<T>(_ element: AXUIElement, _ key: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
    return value as? T
}

func window(_ pid: pid_t) throws -> AXUIElement {
    let windows: [AXUIElement] = attribute(AXUIElementCreateApplication(pid), kAXWindowsAttribute) ?? []
    guard let window = windows.first(where: { (attribute($0, kAXSubroleAttribute) as String?) == kAXStandardWindowSubrole }) else {
        throw Failure(description: "no workspace window")
    }
    return window
}

func all(_ root: AXUIElement, _ test: (AXUIElement) -> Bool) -> [AXUIElement] {
    var found = test(root) ? [root] : []
    for child in (attribute(root, kAXChildrenAttribute) as [AXUIElement]?) ?? [] { found += all(child, test) }
    return found
}

func texts(_ element: AXUIElement) -> [String] {
    [kAXDescriptionAttribute, kAXIdentifierAttribute, kAXTitleAttribute, kAXValueAttribute].compactMap { attribute(element, $0) }
}

func activate(_ pid: pid_t) throws {
    guard let app = NSRunningApplication(processIdentifier: pid) else { throw Failure(description: "no app") }
    let deadline = Date().addingTimeInterval(10)
    while Date() < deadline {
        if !app.isActive { AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue) }
        if let window = try? window(pid) {
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
            if app.isActive, (attribute(window, kAXMainAttribute) as Bool?) == true { return }
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
    throw Failure(description: "could not activate")
}

func capture(_ pid: pid_t, _ path: String) throws {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    guard let id = windows.first(where: {
        $0[kCGWindowOwnerPID as String] as? Int32 == pid && $0[kCGWindowLayer as String] as? Int == 0
    })?[kCGWindowNumber as String] as? CGWindowID else { throw Failure(description: "no CG window") }
    let tool = Process()
    tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    tool.arguments = ["-x", "-o", "-l", String(id), path]
    try tool.run()
    tool.waitUntilExit()
    guard tool.terminationStatus == 0 else { throw Failure(description: "capture failed") }
}

let args = CommandLine.arguments
do {
    let pid = pid_t(args[2])!
    var result: Any = [String: Any]()
    switch args[1] {
    case "activate": try activate(pid)
    case "focus": AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    case "exists": result = ["exists": !all(try window(pid)) { texts($0).contains(args[3]) }.isEmpty]
    // A todo row combines its number and text into one label.
    case "contains": result = ["exists": !all(try window(pid)) { texts($0).contains { $0.contains(args[3]) } }.isEmpty]
    case "press":
        guard let button = all(try window(pid), { texts($0).contains(args[3]) }).first,
              AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
            throw Failure(description: "press refused: \(args[3])")
        }
    case "capture": try capture(pid, args[3])
    default: throw Failure(description: "unknown command \(args[1])")
    }
    print(String(decoding: try JSONSerialization.data(withJSONObject: result), as: UTF8.self))
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
`;

type Panel = { open: boolean; lower: string };
type Snapshot = { projects: { id: string; selectedTab: string | null; panel: Panel }[] };
type Call = (method: string, params?: unknown) => Promise<unknown>;
type Probe = <T>(...args: (string | number)[]) => T;

const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail}\n`);

function frontmostPid() {
  const front = Bun.spawnSync(["/usr/bin/lsappinfo", "front"]);
  const info = Bun.spawnSync(["/usr/bin/lsappinfo", "info", "-only", "pid", front.stdout.toString().trim()]);
  return info.stdout.toString().match(/\bpid\s*=\s*(\d+)/)?.[1];
}

function ps(field: string, pid: number) {
  const result = Bun.spawnSync(["/bin/ps", "-o", `${field}=`, "-p", String(pid)], { env: toolEnv });
  assert.ok(result.success, `ps -o ${field} -p ${pid}: ${result.stderr}`);
  return result.stdout.toString().trim();
}

/** The fixture session's task directory under an isolated Claude home, and a shell that reports its tab's token, then
 *  runs the stand-in for Claude in the foreground. */
function writeFixture(home: string) {
  const claude = join(home, "claude");
  const projectDir = join(home, "project");
  const reports = join(home, "reports");
  for (const dir of ["config/ghostty", "state", "project", "reports", "claude/sessions", `claude/tasks/${sessionID}`]) {
    mkdirSync(join(home, dir), { recursive: true, mode: 0o700 });
  }
  cpSync(join(fixture, `tasks/${sessionID}/1.json`), join(claude, `tasks/${sessionID}/1.json`));
  for (const task of tasks) writeFileSync(join(claude, `tasks/${sessionID}/${task.id}.json`), JSON.stringify(task, null, 2));

  // `sh` leads the job's process group; its `sleep` child stands in for Claude.
  const script = join(home, "tab.sh");
  writeFileSync(script, `(umask 077; { /usr/bin/env; echo PROBE_END=1; } > ${reports}/shell-$$.env)\n` +
    `/bin/sh -c 'sleep 600 & echo $! > ${reports}/claude.pid; wait'\n`);
  const input = join(home, "surface-input");
  writeFileSync(input, ` unset HISTFILE; . '${script}'\n`);
  writeFileSync(join(home, "config/ghostty/config.ghostty"),
    `window-save-state = never\nconfirm-close-surface = false\nquit-after-last-window-closed = true\ninput = path:${input}\n`);
  writeFileSync(join(home, "config/resonant.json"), JSON.stringify({
    projects: [{ name: project, cwd: projectDir, color: "purple" }],
  }));
  return { claude, projectDir, reports };
}

/** The tab's own environment, as its shell reported it. */
function tabEnv(reports: string, tab: string) {
  for (const name of readdirSync(reports).filter(file => file.startsWith("shell-"))) {
    const text = readFileSync(join(reports, name), "utf8");
    if (!text.endsWith("PROBE_END=1\n")) continue;
    const env = new Map(text.split("\n").map(line => line.match(/^(RESONANT_[A-Z_]+)=(.*)$/)).filter(match => match !== null)
      .map(([, key, value]) => [key, value]));
    if (env.get("RESONANT_TAB_ID")?.toUpperCase() === tab) return env;
  }
  return undefined;
}

async function control(socketPath: string, inspect: (call: Call) => Promise<void>) {
  for (let attempt = 0; !existsSync(socketPath); attempt++) {
    if (attempt > 200) throw new Error(`No control socket at ${socketPath}`);
    await Bun.sleep(50);
  }
  const socket = createConnection(socketPath);
  const frames = createInterface({ input: socket, crlfDelay: Infinity })[Symbol.asyncIterator]();
  socket.on("error", () => socket.destroy());
  let id = 0;
  const call: Call = async (method, params) => {
    const op = method.startsWith("debug.perform") ? { client: "p6-todo-adapters", key: randomUUID() } : undefined;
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

/** Launches the app on `home`, brings it forward, runs `inspect`, then quits it through NSApp.terminate. */
async function launch(home: string, probePath: string, inspect: (call: Call, probe: Probe) => Promise<void>) {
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
    RESONANT_SOCKET: undefined,
    RESONANT_TAB_ID: undefined,
    RESONANT_TAB_TOKEN: undefined,
  };
  const child = Bun.spawn([join(app, "Contents/MacOS/ghostty")], { cwd: home, env, stdout: "ignore", stderr: "ignore" });
  const probe: Probe = (...args) => {
    const result = Bun.spawnSync([probePath, String(args[0]), String(child.pid), ...args.slice(1).map(String)]);
    if (!result.success) throw new Error(`probe ${args.join(" ")}: ${result.stderr.toString().trim()}`);
    return JSON.parse(result.stdout.toString());
  };
  try {
    await control(join(home, "state/control.sock"), async call => {
      probe("activate");
      await inspect(call, probe);
      // The app may close the socket before the reply lands; the exit code below is the check.
      await call("debug.perform", { action: "quit", target: "" }).catch(() => undefined);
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

/** Polls `read` until `accept` holds; the shell, the watcher and SwiftUI each land a beat after the cause. */
async function eventually<T>(label: string, read: () => T | Promise<T>, accept: (value: T) => boolean, tries = 200) {
  const attempt = async () => { try { return { value: await read() }; } catch (error) { return { error }; } };
  let latest = await attempt();
  for (let n = 0; !("value" in latest && accept(latest.value)) && n < tries; n++) {
    await Bun.sleep(100);
    latest = await attempt();
  }
  assert.ok("value" in latest && accept(latest.value), `${label}: got ${"value" in latest ? JSON.stringify(latest.value) : latest.error}`);
  return latest.value;
}

async function scenario(scratch: string, standIn: { pid?: number }) {
  assert.ok(existsSync(cli), `Build the app first. Missing ${cli}`);
  const probePath = join(scratch, "probe");
  await Bun.write(join(scratch, "probe.swift"), probeSource);
  const build = Bun.spawnSync(["/usr/bin/xcrun", "swiftc", "-O", join(scratch, "probe.swift"), "-o", probePath], { env: toolEnv });
  assert.ok(build.success, `Probe build failed\n${build.stderr}`);
  mkdirSync(shots, { recursive: true });

  const home = join(scratch, "home");
  const { claude, projectDir, reports } = writeFixture(home);

  await launch(home, probePath, async (call, probe) => {
    const shown = (text: string) => () => probe<{ exists: boolean }>("exists", text).exists;
    const row = (text: string) => () => probe<{ exists: boolean }>("contains", text).exists;
    const panel = async () => {
      const snapshot = await call("debug.snapshot") as Snapshot;
      return snapshot.projects.find(entry => entry.id === project)!;
    };

    const tab = randomUUID().toUpperCase();
    await call("debug.perform", { action: "create-terminal", target: tab });
    await call("debug.perform", { action: "show", target: tab });
    assert.equal((await panel()).selectedTab, tab, "the new tab is shown");

    const pid = await eventually("the tab runs the stand-in", () => Number(readFileSync(join(reports, "claude.pid"), "utf8")),
      value => Number.isInteger(value) && value > 0);
    standIn.pid = pid;
    const leader = Number(ps("pgid", pid));
    assert.notEqual(pid, leader, "the stand-in for Claude is not its group leader");
    const procStart = ps("lstart", pid);
    const record = JSON.parse(readFileSync(join(fixture, "sessions/70191.json"), "utf8"));
    const decoy = JSON.parse(readFileSync(join(fixture, "sessions/75594.json"), "utf8"));
    assert.notEqual(decoy.procStart, ps("lstart", leader), "the decoy's start time is wrong for the leader");
    writeFileSync(join(claude, `sessions/${leader}.json`),
      JSON.stringify({ ...decoy, pid: leader, sessionId: randomUUID(), cwd: projectDir }, null, 2));
    writeFileSync(join(claude, `sessions/${pid}.json`), JSON.stringify({ ...record, pid, procStart, cwd: projectDir }, null, 2));

    probe("press", "Toggle panel");
    await eventually("the panel opens on Todos", panel, entry => entry.panel.open && entry.panel.lower === "todos");
    for (const text of ["Sort marbles", "Count the marbles", "Label the jars"]) {
      await eventually(`a row shows "${text}"`, row(text), seen => seen);
    }
    await eventually("the Todos segment counts 1 of 3", shown("Todos, 1 / 3"), seen => seen);
    assert.equal(shown("Published by the agent")(), false, "the caption does not name the published source");
    probe("capture", join(shots, "claude-tasks.png"));
    pass("pid mapping", `stand-in pid ${pid} in group ${leader} maps to session ${sessionID.slice(0, 8)}, the leader's decoy record with a wrong start time is ignored; its 3 task files show in Todos`);

    // Claude writes a task file whole, then renames it into place.
    const edited = join(claude, `tasks/${sessionID}/2.json.tmp`);
    writeFileSync(edited, JSON.stringify({ ...tasks[0], status: "completed" }, null, 2));
    const editedAt = performance.now();
    renameSync(edited, join(claude, `tasks/${sessionID}/2.json`));
    await eventually("the edited task file shows", shown("Todos, 2 / 3"), seen => seen);
    pass("task file edit", `a task marked completed on disk shows as 2 / 3 within ${Math.round(performance.now() - editedAt)} ms (polled every 100 ms)`);

    rmSync(join(claude, `tasks/${sessionID}`), { recursive: true });
    await eventually("the removed task directory's rows go", row("Sort marbles"), seen => !seen);
    await eventually("the Todos segment drops its count", shown("Todos, 2 / 3"), seen => !seen);
    pass("task directory removed", "deleting the session's task directory clears its rows; no transcript exists, so the list is empty");

    mkdirSync(join(claude, `tasks/${sessionID}`));
    cpSync(join(fixture, `tasks/${sessionID}/1.json`), join(claude, `tasks/${sessionID}/1.json`));
    for (const task of tasks) writeFileSync(join(claude, `tasks/${sessionID}/${task.id}.json`), JSON.stringify(task, null, 2));
    await eventually("the rewritten task directory shows again", shown("Todos, 1 / 3"), seen => seen);
    pass("task directory created late", "writing the task directory again brings its 3 rows back");

    const env = await eventually("the tab's shell reported its token", () => tabEnv(reports, tab), found => found !== undefined);
    const set = Bun.spawnSync([cli, "todos", "set", JSON.stringify(published)], {
      env: { PATH: "/usr/bin:/bin", RESONANT_SOCKET: env!.get("RESONANT_SOCKET"), RESONANT_TAB_TOKEN: env!.get("RESONANT_TAB_TOKEN") },
    });
    assert.ok(set.success, `resonant todos set failed: ${set.stderr}`);
    assert.equal(JSON.parse(set.stdout.toString()).source, "published", "the CLI's reply names the published source");
    await eventually("the caption names the published source", shown("Published by the agent"), seen => seen);
    for (const item of published) await eventually(`a row shows "${item.text}"`, row(item.text), seen => seen);
    await eventually("the Todos segment counts 1 of 2", shown("Todos, 1 / 2"), seen => seen);
    await eventually("the Claude list is gone", row("Sort marbles"), seen => !seen);
    assert.equal((await panel()).selectedTab, tab, "the same tab is shown");
    probe("capture", join(shots, "published-takes-over.png"));
    pass("published takes over", `\`resonant todos set\` in tab ${tab.slice(0, 8)} replaces the Claude list with ${published.length} published items`);
  });
}

if (process.env[lockHeld] !== "1") {
  const child = Bun.spawn(["/usr/bin/lockf", "-k", uiLock, process.execPath, import.meta.path], {
    env: { ...process.env, [lockHeld]: "1" }, stdout: "inherit", stderr: "inherit",
  });
  process.exitCode = await child.exited;
} else {
  const scratch = mkdtempSync(join(tmpdir(), "resonant-adapters-"));
  const returnTo = frontmostPid();
  const standIn: { pid?: number } = {};
  try {
    await scenario(scratch, standIn);
    process.stdout.write("p6-todo-adapters passed\n");
  } catch (error) {
    process.stderr.write(`${error instanceof Error ? error.message : error}\n`);
    process.exitCode = 1;
  } finally {
    if (standIn.pid) Bun.spawnSync(["/bin/kill", String(standIn.pid)]);
    const probePath = join(scratch, "probe");
    if (returnTo && existsSync(probePath)) Bun.spawnSync([probePath, "focus", returnTo]);
    rmSync(scratch, { recursive: true, force: true });
  }
}

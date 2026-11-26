// A tab's own shell renames the tab and publishes a list with `resonant todos set`; the lower area shows it under a
// caption naming the session and the source. Then a note typed into the Notes area autosaves to the project's
// gitignored scratchpad, and `resonant notes append` with the tab's token lands in the same editor.
// It takes the UI lock itself, and focus while it runs, because it drives the window through accessibility.
import assert from "node:assert/strict";
import { randomBytes, randomUUID } from "node:crypto";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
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
const project = "lower";
const shots = join(repoRoot, ".tmp/verify/p6-09a");
const sessionTitle = "Claude · plan";
const typed = "Typed in the panel";
const appended = "Appended from the socket";
// The list of mock sfJc7: two done, one in progress, three pending.
const todos = [
  { id: "1", text: "Read the PR viewer research notes", status: "completed" },
  { id: "2", text: "Wire the PR chip", active_text: "Wiring the PR chip…", status: "in_progress" },
  { id: "3", text: "Draw the PR list frame", status: "completed" },
  { id: "4", text: "Draw the viewer frame", status: "pending" },
  { id: "5", text: "Draw the popped-out tab", status: "pending" },
  { id: "6", text: "Export and check frames", status: "pending" },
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
    // The window takes the shown tab's title, so match the workspace window by its standard role.
    guard let window = windows.first(where: { (attribute($0, kAXSubroleAttribute) as String?) == kAXStandardWindowSubrole }) else {
        throw Failure(description: "no workspace window")
    }
    return window
}

func frame(_ element: AXUIElement) -> CGRect? {
    guard let position: AXValue = attribute(element, kAXPositionAttribute),
          let extent: AXValue = attribute(element, kAXSizeAttribute) else { return nil }
    var origin = CGPoint.zero, size = CGSize.zero
    guard AXValueGetValue(position, .cgPoint, &origin), AXValueGetValue(extent, .cgSize, &size) else { return nil }
    return CGRect(origin: origin, size: size)
}

/// Depth first, every element that passes the test.
func all(_ root: AXUIElement, _ test: (AXUIElement) -> Bool) -> [AXUIElement] {
    var found = test(root) ? [root] : []
    for child in (attribute(root, kAXChildrenAttribute) as [AXUIElement]?) ?? [] { found += all(child, test) }
    return found
}

func labelled(_ element: AXUIElement, _ text: String) -> Bool {
    [kAXDescriptionAttribute, kAXIdentifierAttribute, kAXTitleAttribute, kAXValueAttribute]
        .contains { (attribute(element, $0) as String?) == text }
}

func element(_ pid: pid_t, _ text: String) throws -> AXUIElement {
    guard let match = all(try window(pid), { labelled($0, text) }).first else { throw Failure(description: "no element \"\(text)\"") }
    return match
}

/// The notes editor: the one text area outside the terminal, which is a text area too.
func textArea(_ pid: pid_t) throws -> AXUIElement {
    func areas(_ root: AXUIElement) -> [AXUIElement] {
        if (attribute(root, kAXDescriptionAttribute) as String?) == "Terminal pane" { return [] }
        let own = (attribute(root, kAXRoleAttribute) as String?) == kAXTextAreaRole ? [root] : []
        return own + ((attribute(root, kAXChildrenAttribute) as [AXUIElement]?) ?? []).flatMap(areas)
    }
    let areas = areas(try window(pid))
    guard areas.count == 1 else { throw Failure(description: "\(areas.count) text areas") }
    return areas[0]
}

func bringToFront(_ pid: pid_t) {
    AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
}

func activate(_ pid: pid_t) throws {
    guard let app = NSRunningApplication(processIdentifier: pid) else { throw Failure(description: "no app") }
    let deadline = Date().addingTimeInterval(10)
    while Date() < deadline {
        if !app.isActive { bringToFront(pid) }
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
    case "focus": bringToFront(pid)
    case "exists": result = ["exists": (try? element(pid, args[3])) != nil]
    case "contains":
        // A todo row combines its number and text into one label.
        let keys = [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute]
        result = ["exists": !all(try window(pid)) { element in
            keys.contains { (attribute(element, $0) as String?)?.contains(args[3]) == true }
        }.isEmpty]
    case "press":
        guard AXUIElementPerformAction(try element(pid, args[3]), kAXPressAction as CFString) == .success else {
            throw Failure(description: "press refused: \(args[3])")
        }
    case "notes": result = ["text": (attribute(try textArea(pid), kAXValueAttribute) as String?) ?? ""]
    case "type":
        // Synthetic key events do not reach the app here; inserting at the selection goes through NSTextView's own
        // edit path, so the editor's delegate sees it as typing.
        let area = try textArea(pid)
        AXUIElementSetAttributeValue(area, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        guard AXUIElementSetAttributeValue(area, kAXSelectedTextAttribute as CFString, args[3] as CFString) == .success else {
            throw Failure(description: "the notes editor refused the text")
        }
    case "frame":
        guard let bounds = frame(try element(pid, args[3])) else { throw Failure(description: "no frame for \(args[3])") }
        result = [bounds.minX, bounds.minY, bounds.width, bounds.height]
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
type Snapshot = { selectedProject: string | null; projects: { id: string; selectedTab: string | null; panel: Panel }[] };
type Call = (method: string, params?: unknown) => Promise<unknown>;
type Probe = <T>(...args: (string | number)[]) => T;

const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail}\n`);

function frontmostPid() {
  const front = Bun.spawnSync(["/usr/bin/lsappinfo", "front"]);
  const info = Bun.spawnSync(["/usr/bin/lsappinfo", "info", "-only", "pid", front.stdout.toString().trim()]);
  return info.stdout.toString().match(/\bpid\s*=\s*(\d+)/)?.[1];
}

function git(cwd: string, ...args: string[]) {
  const result = Bun.spawnSync(["/usr/bin/git", "-C", cwd, ...args], { env: toolEnv });
  assert.ok(result.success, `git ${args.join(" ")}: ${result.stderr}`);
  return result.stdout.toString();
}

/** A project that is a git repository with one commit, and a shell that reports its tab's token, then names its tab
 *  and publishes the mock's list through the CLI. */
function writeFixture(home: string) {
  const projectDir = join(home, "project");
  const reports = join(home, "reports");
  for (const dir of ["config/ghostty", "state", "project", "reports"]) mkdirSync(join(home, dir), { recursive: true, mode: 0o700 });
  writeFileSync(join(projectDir, "README.md"), "fixture\n");
  git(projectDir, "init", "-q");
  git(projectDir, "add", ".");
  git(projectDir, "-c", "user.name=p6", "-c", "user.email=p6@example.invalid", "commit", "-qm", "fixture");

  // Ghostty truncates long input, so the shell sources the commands from a file.
  const script = join(home, "tab.sh");
  writeFileSync(script, `(umask 077; { /usr/bin/env; echo PROBE_END=1; } > ${reports}/shell-$.env)\n` +
    `'${cli}' tab rename '${sessionTitle}' > ${reports}/rename-$.json && ` +
    `'${cli}' todos set '${JSON.stringify(todos)}' > ${reports}/todos-$.json\n`);
  const input = join(home, "surface-input");
  writeFileSync(input, ` unset HISTFILE; . '${script}'\n`);
  writeFileSync(join(home, "config/ghostty/config.ghostty"),
    `window-save-state = never\nconfirm-close-surface = false\nquit-after-last-window-closed = true\ninput = path:${input}\n`);
  writeFileSync(join(home, "config/resonant.json"), JSON.stringify({
    projects: [{ name: project, cwd: projectDir, color: "purple" }],
  }));
  return { projectDir, reports };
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
    const op = method.startsWith("debug.perform") || method.startsWith("workspace.") ? { client: "p6-lower-area", key: randomUUID() } : undefined;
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

/** Polls `read` until `accept` holds; the shell, the socket and SwiftUI each land a beat after the cause. */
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

async function scenario(scratch: string) {
  assert.ok(existsSync(cli), `Build the app first. Missing ${cli}`);
  const probePath = join(scratch, "probe");
  await Bun.write(join(scratch, "probe.swift"), probeSource);
  const build = Bun.spawnSync(["/usr/bin/xcrun", "swiftc", "-O", join(scratch, "probe.swift"), "-o", probePath],
    { env: toolEnv });
  assert.ok(build.success, `Probe build failed\n${build.stderr}`);
  mkdirSync(shots, { recursive: true });

  const home = join(scratch, "home");
  const { projectDir, reports } = writeFixture(home);

  await launch(home, probePath, async (call, probe) => {
    const shown = (text: string) => () => probe<{ exists: boolean }>("exists", text).exists;
    const panel = async () => {
      const snapshot = await call("debug.snapshot") as Snapshot;
      return snapshot.projects.find(entry => entry.id === project)!;
    };

    const tab = randomUUID().toUpperCase();
    await call("debug.perform", { action: "create-terminal", target: tab });
    await call("debug.perform", { action: "show", target: tab });
    assert.equal((await panel()).selectedTab, tab, "the new tab is shown");
    probe("press", "Toggle panel");
    await eventually("the panel opens on Todos", panel, entry => entry.panel.open && entry.panel.lower === "todos");

    const published = await eventually("the tab's shell publishes its list", () => {
      const file = readdirSync(reports).find(name => name.startsWith("todos-"));
      return file ? JSON.parse(readFileSync(join(reports, file), "utf8") || "null") : null;
    }, reply => reply !== null);
    assert.equal(published.source, "published", "the CLI's reply names the published source");
    assert.equal(published.items.length, todos.length, "the CLI's reply holds the whole list");
    for (const text of [sessionTitle, "Published by the agent"]) {
      await eventually(`the caption shows "${text}"`, shown(text), seen => seen);
    }
    for (const text of ["Wiring the PR chip…", "Export and check frames"]) {
      await eventually(`a row shows "${text}"`, () => probe<{ exists: boolean }>("contains", text).exists, seen => seen);
    }
    await eventually("the Todos segment counts 3 of 6", shown("Todos, 3 / 6"), seen => seen);
    probe("capture", join(shots, "todos.png"));
    pass("todos", `\`resonant todos set\` from tab ${tab.slice(0, 8)} shows ${todos.length} items under "${sessionTitle}", published by the agent`);

    probe("press", "Notes");
    await eventually("the lower area switches to Notes", panel, entry => entry.panel.lower === "notes");
    await eventually("the Notes editor shows", () => probe<{ text: string }>("notes").text, text => text === "");
    probe("type", typed);
    await eventually("the typed text shows in the editor", () => probe<{ text: string }>("notes").text, text => text === typed);
    const scratchpad = join(projectDir, ".resonant/scratchpad.md");
    await eventually("the typed note is on disk", () => existsSync(scratchpad) ? readFileSync(scratchpad, "utf8") : "",
      text => text === typed);
    assert.equal(git(projectDir, "status", "--porcelain"), "", "the scratchpad leaves git status clean");
    await eventually("the note shows Saved once it is on disk", shown("Saved"), seen => seen);
    probe("capture", join(shots, "notes-typed.png"));
    pass("typed note", `typed "${typed}", autosaved to .resonant/scratchpad.md, git status clean`);

    const env = await eventually("the tab's shell reported its token", () => tabEnv(reports, tab), found => found !== undefined);
    const append = Bun.spawnSync([cli, "notes", "append", appended], {
      env: { PATH: "/usr/bin:/bin", RESONANT_SOCKET: env!.get("RESONANT_SOCKET"), RESONANT_TAB_TOKEN: env!.get("RESONANT_TAB_TOKEN") },
    });
    assert.ok(append.success, `resonant notes append failed: ${append.stderr}`);
    const both = `${typed}\n${appended}`;
    await eventually("the appended note shows in the editor", () => probe<{ text: string }>("notes").text, text => text === both);
    assert.equal(readFileSync(scratchpad, "utf8"), both, "the file holds the typed note and the appended one");
    probe("capture", join(shots, "notes-appended.png"));
    pass("append", "`resonant notes append` with the tab's token landed below the typed note, in the editor and on disk");
  });
}

if (process.env[lockHeld] !== "1") {
  const child = Bun.spawn(["/usr/bin/lockf", "-k", uiLock, process.execPath, import.meta.path], {
    env: { ...process.env, [lockHeld]: "1" }, stdout: "inherit", stderr: "inherit",
  });
  process.exitCode = await child.exited;
} else {
  const scratch = mkdtempSync(join(tmpdir(), "resonant-lower-"));
  const returnTo = frontmostPid();
  try {
    await scenario(scratch);
    process.stdout.write("p6-lower-area passed\n");
  } catch (error) {
    process.stderr.write(`${error instanceof Error ? error.message : error}\n`);
    process.exitCode = 1;
  } finally {
    const probePath = join(scratch, "probe");
    if (returnTo && existsSync(probePath)) Bun.spawnSync([probePath, "focus", returnTo]);
    rmSync(scratch, { recursive: true, force: true });
  }
}

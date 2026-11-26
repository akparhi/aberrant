// Drives the right panel by real input: the Toggle panel button, a mouse drag on the divider and each area's
// collapse button. A second project keeps its own closed panel. Then relaunches on the same home and expects the split,
// the collapse state and the open panel back.
// It takes the UI lock itself, and focus while it runs, because it drags with real mouse events.
import assert from "node:assert/strict";
import { randomBytes, randomUUID } from "node:crypto";
import { existsSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { createConnection } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { repoRoot, toolEnv } from "../scripts/env";
import { builtApp } from "../scripts/launch";

const uiLock = `/tmp/resonant-ui-${process.getuid?.()}.lock`;
const lockHeld = "RESONANT_UI_LOCK_HELD";
const app = builtApp(repoRoot, "Debug");
const token = randomBytes(32).toString("hex");
const project = "panel";
const other = "other";
const shots = join(repoRoot, ".tmp/verify/p3-15p");
const dividerHeight = 7;
const dragBy = -120;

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
    guard let window = windows.first(where: { (attribute($0, kAXTitleAttribute) as String?) == "Resonant" }) else {
        throw Failure(description: "no Resonant window")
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

/// The first element, depth first, whose label or identifier is the given text.
func find(_ root: AXUIElement, _ text: String) -> AXUIElement? {
    for key in [kAXDescriptionAttribute, kAXIdentifierAttribute, kAXTitleAttribute] {
        if (attribute(root, key) as String?) == text { return root }
    }
    for child in (attribute(root, kAXChildrenAttribute) as [AXUIElement]?) ?? [] {
        if let match = find(child, text) { return match }
    }
    return nil
}

func element(_ pid: pid_t, _ text: String) throws -> AXUIElement {
    guard let match = find(try window(pid), text) else { throw Failure(description: "no element \"\(text)\"") }
    return match
}

func post(_ type: CGEventType, _ at: CGPoint, holding milliseconds: UInt32 = 30) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(milliseconds * 1000)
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

func rect(_ r: CGRect) -> [Double] { [r.minX, r.minY, r.width, r.height] }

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
    case "frame":
        let target = try element(pid, args[3])
        guard let bounds = frame(target) else { throw Failure(description: "no frame for \(args[3])") }
        result = rect(bounds)
    case "window":
        guard let bounds = frame(try window(pid)) else { throw Failure(description: "no window frame") }
        result = rect(bounds)
    case "exists": result = ["exists": (try? element(pid, args[3])) != nil]
    case "press":
        guard AXUIElementPerformAction(try element(pid, args[3]), kAXPressAction as CFString) == .success else {
            throw Failure(description: "press refused: \(args[3])")
        }
    case "drag":
        guard let bounds = frame(try element(pid, args[3])) else { throw Failure(description: "no frame for \(args[3])") }
        let start = CGPoint(x: bounds.midX, y: bounds.midY), dy = Double(args[4])!
        post(.mouseMoved, start)
        post(.leftMouseDown, start, holding: 80)
        for step in 1...12 { post(.leftMouseDragged, CGPoint(x: start.x, y: start.y + dy * Double(step) / 12)) }
        post(.leftMouseUp, CGPoint(x: start.x, y: start.y + dy))
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    case "capture": try capture(pid, args[3])
    default: throw Failure(description: "unknown command \(args[1])")
    }
    print(String(decoding: try JSONSerialization.data(withJSONObject: result), as: UTF8.self))
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
`;

type Panel = { open: boolean; upper: string; lower: string; collapsed: string[]; split: number; width: number };
type Snapshot = { selectedProject: string | null; projects: { id: string; panel: Panel }[] };
type Call = (method: string, params?: unknown) => Promise<unknown>;
type Probe = <T>(...args: (string | number)[]) => T;

const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail}\n`);

function frontmostPid() {
  const front = Bun.spawnSync(["/usr/bin/lsappinfo", "front"]);
  const info = Bun.spawnSync(["/usr/bin/lsappinfo", "info", "-only", "pid", front.stdout.toString().trim()]);
  return info.stdout.toString().match(/\bpid\s*=\s*(\d+)/)?.[1];
}

function writeFixture(home: string) {
  const projectDir = join(home, "project");
  for (const dir of ["config/ghostty", "state", "project"]) mkdirSync(join(home, dir), { recursive: true, mode: 0o700 });
  writeFileSync(join(home, "config/ghostty/config.ghostty"),
    "window-save-state = never\nconfirm-close-surface = false\nquit-after-last-window-closed = true\n");
  writeFileSync(join(home, "config/resonant.json"), JSON.stringify({
    projects: [{ name: project, cwd: projectDir, color: "purple" }, { name: other, cwd: projectDir, color: "blue" }],
  }));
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
    const op = method === "debug.perform" ? { client: "p3-panel", key: randomUUID() } : undefined;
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

async function panel(call: Call, selected = project) {
  const snapshot = await call("debug.snapshot") as Snapshot;
  assert.equal(snapshot.selectedProject, selected, `${selected} is selected`);
  const entry = snapshot.projects.find(candidate => candidate.id === selected);
  assert.ok(entry, `${selected} is in the snapshot`);
  return entry.panel;
}

/** Polls an accessibility read until `accept` holds; SwiftUI updates the tree after the store changes. */
async function eventually<T>(label: string, read: () => T, accept: (value: T) => boolean) {
  const attempt = () => { try { return { value: read() }; } catch (error) { return { error }; } };
  let latest = attempt();
  for (let tries = 0; !("value" in latest && accept(latest.value)) && tries < 60; tries++) {
    await Bun.sleep(50);
    latest = attempt();
  }
  assert.ok("value" in latest && accept(latest.value), `${label}: got ${"value" in latest ? JSON.stringify(latest.value) : latest.error}`);
  return latest.value;
}

/** Polls the snapshot until `accept` holds, so a slow main thread on a loaded machine still passes. */
async function settle(call: Call, label: string, accept: (panel: Panel) => boolean, selected = project) {
  let latest = await panel(call, selected).catch(() => undefined);
  for (let attempt = 0; !(latest && accept(latest)) && attempt < 60; attempt++) {
    await Bun.sleep(50);
    latest = await panel(call, selected).catch(() => undefined);
  }
  assert.ok(latest, `${label}: ${selected} never became the selected project`);
  assert.ok(accept(latest), `${label}: snapshot panel is ${JSON.stringify(latest)}`);
  return latest;
}

async function scenario(scratch: string) {
  assert.ok(existsSync(join(app, "Contents/Info.plist")), `Build the app first. Missing ${app}`);
  const probePath = join(scratch, "probe");
  await Bun.write(join(scratch, "probe.swift"), probeSource);
  const build = Bun.spawnSync(["/usr/bin/xcrun", "swiftc", "-O", join(scratch, "probe.swift"), "-o", probePath],
    { env: toolEnv });
  assert.ok(build.success, `Probe build failed\n${build.stderr}`);
  mkdirSync(shots, { recursive: true });

  const home = join(scratch, "home");
  writeFixture(home);
  let saved: Panel | undefined;

  await launch(home, probePath, async (call, probe) => {
    const divider = () => probe<{ exists: boolean }>("exists", "Panel divider").exists;
    const dividerFrame = () => probe<number[]>("frame", "Panel divider");

    const initial = await panel(call);
    assert.equal(initial.open, false, "a new project starts with the panel closed");
    await eventually("no divider while closed", divider, shown => !shown);
    probe("capture", join(shots, "closed.png"));

    probe("press", "Toggle panel");
    await settle(call, "toggle opens", state => state.open);
    probe("press", "Toggle panel");
    await settle(call, "toggle closes", state => !state.open);
    probe("press", "Toggle panel");
    const opened = await settle(call, "toggle reopens", state => state.open);
    await eventually("divider shown once open", divider, shown => shown);
    // The panel is flush with the window top and bottom; the divider spans its width.
    const windowFrame = probe<number[]>("window");
    const panelWidth = dividerFrame()[2];
    assert.equal(panelWidth, opened.width, `the panel is ${opened.width} pt wide`);
    probe("capture", join(shots, "open.png"));
    pass("toggle", `Toggle panel opened, closed and reopened a ${panelWidth} pt panel`);

    const areaHeight = windowFrame[3]! - dividerHeight;
    const expected = opened.split + dragBy / areaHeight;
    const before = dividerFrame();
    probe("drag", "Panel divider", dragBy);
    const dragged = await settle(call, "divider drag", state => state.split !== opened.split);
    assert.ok(Math.abs(dragged.split - expected) < 0.02,
      `a ${dragBy} pt drag moved the split from ${opened.split} to ${dragged.split}, expected about ${expected.toFixed(3)}`);
    const after = await eventually("divider follows the drag", dividerFrame, frame => Math.abs(frame[1]! - before[1]! - dragBy) < 3);
    probe("capture", join(shots, "dragged.png"));
    pass("drag", `split ${opened.split} -> ${dragged.split.toFixed(4)} (expected ${expected.toFixed(4)}), divider moved ${after[1]! - before[1]!} pt`);

    probe("press", "Collapse upper panel");
    await settle(call, "collapse upper", state => state.collapsed.join() === "upper");
    await eventually("no draggable divider while collapsed", divider, shown => !shown);
    probe("capture", join(shots, "upper-collapsed.png"));
    probe("press", "Expand upper panel");
    await settle(call, "expand upper", state => state.collapsed.length === 0);
    probe("press", "Collapse lower panel");
    saved = await settle(call, "collapse lower", state => state.collapsed.join() === "lower");
    assert.equal(saved.split, dragged.split, "collapsing keeps the split");
    probe("capture", join(shots, "lower-collapsed.png"));
    pass("collapse", "upper collapsed and expanded, lower collapsed, split kept");

    probe("press", other);
    const otherPanel = await settle(call, `select ${other}`, state => !state.open, other);
    assert.equal(otherPanel.split, initial.split, `${other} keeps the default split`);
    await eventually(`${other} shows no panel`, () => probe<{ exists: boolean }>("exists", "Collapse upper panel").exists,
      shown => !shown);
    probe("press", project);
    assert.deepEqual(await settle(call, `select ${project} again`, state => state.open), saved, `${project} keeps its panel`);
    pass("per project", `${other} shows a closed panel, ${project} gets its own back`);
  });

  await launch(home, probePath, async (call, probe) => {
    const restored = await panel(call);
    assert.deepEqual(restored, saved, "the panel comes back as it was saved");
    const snapshot = await call("debug.snapshot") as Snapshot;
    assert.equal(snapshot.projects.find(entry => entry.id === other)?.panel.open, false, `${other} stays closed`);
    probe("press", "Expand lower panel");
    const expanded = await settle(call, "expand lower after relaunch", state => state.collapsed.length === 0);
    const windowFrame = probe<number[]>("window");
    const drawnSplit = (frame: number[]) => (frame[1]! - windowFrame[1]!) / (windowFrame[3]! - dividerHeight);
    const divider = await eventually("divider drawn at the saved split", () => probe<number[]>("frame", "Panel divider"),
      frame => Math.abs(drawnSplit(frame) - expanded.split) < 0.01);
    probe("capture", join(shots, "relaunched.png"));
    pass("relaunch", `open, split ${restored.split.toFixed(4)}, collapsed [${restored.collapsed}] restored; divider drawn at ${drawnSplit(divider).toFixed(4)}`);
  });
}

if (process.env[lockHeld] !== "1") {
  const child = Bun.spawn(["/usr/bin/lockf", "-k", uiLock, process.execPath, import.meta.path], {
    env: { ...process.env, [lockHeld]: "1" }, stdout: "inherit", stderr: "inherit",
  });
  process.exitCode = await child.exited;
} else {
  const scratch = mkdtempSync(join(tmpdir(), "resonant-panel-"));
  const returnTo = frontmostPid();
  try {
    await scenario(scratch);
    process.stdout.write("p3-panel passed\n");
  } catch (error) {
    process.stderr.write(`${error instanceof Error ? error.message : error}\n`);
    process.exitCode = 1;
  } finally {
    const probePath = join(scratch, "probe");
    if (returnTo && existsSync(probePath)) Bun.spawnSync([probePath, "focus", returnTo]);
    rmSync(scratch, { recursive: true, force: true });
  }
}

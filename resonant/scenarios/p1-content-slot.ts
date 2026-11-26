import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { mkdirSync, mkdtempSync, rmSync } from "node:fs";
import { join } from "node:path";
import { repoRoot, toolEnv } from "../scripts/env";
import { withInstance } from "../scripts/harness";

// Shows a content tab, then presses each terminal menu item through accessibility with the workspace window key,
// and checks the host state, the window list and the process after each press. The app is frontmost for that block
// only; the previous frontmost app is reactivated in `finally`.

const uiLock = `/tmp/resonant-ui-${process.getuid?.()}.lock`;
const captures = join(repoRoot, ".tmp/verify/p1-09d");

/** Menu paths of the first-responder items in `MainMenu.xib` that act on the focused terminal, as in CanaryTests. */
const terminalItems = [
  "File/Split Right", "File/Split Left", "File/Split Down", "File/Split Up", "File/Close",
  "Edit/Undo", "Edit/Redo", "Edit/Copy", "Edit/Paste", "Edit/Paste Selection", "Edit/Select All",
  "Edit/Find/Find...", "Edit/Find/Find Next", "Edit/Find/Find Previous", "Edit/Find/Hide Find Bar",
  "Edit/Find/Use Selection for Find", "Edit/Find/Jump to Selection",
  "View/Reset Font Size", "View/Increase Font Size", "View/Decrease Font Size",
  "View/Change Terminal Title...", "View/Terminal Read-only", "View/Terminal Inspector",
  "Window/Zoom Split", "Window/Select Previous Split", "Window/Select Next Split",
  "Window/Select Split/Select Split Above", "Window/Select Split/Select Split Below",
  "Window/Select Split/Select Split Left", "Window/Select Split/Select Split Right",
  "Window/Resize Split/Equalize Splits", "Window/Resize Split/Move Divider Up", "Window/Resize Split/Move Divider Down",
  "Window/Resize Split/Move Divider Left", "Window/Resize Split/Move Divider Right", "Window/Return To Default Size",
];

const probeSource = String.raw`
import AppKit
import ApplicationServices

func attribute<T>(_ element: AXUIElement, _ key: String) -> T? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value as? T : nil
}
func children(_ element: AXUIElement) -> [AXUIElement] { attribute(element, kAXChildrenAttribute) ?? [] }
func emit(_ object: Any) {
    print(String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self))
}
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data(message.utf8))
    exit(1)
}

let command = CommandLine.arguments[1]
let pid = pid_t(CommandLine.arguments[2])!
let app = AXUIElementCreateApplication(pid)
let windows: [AXUIElement] = attribute(app, kAXWindowsAttribute) ?? []

switch command {
case "activate":
    guard let running = NSRunningApplication(processIdentifier: pid), let window = windows.first else { fail("no window") }
    for _ in 0..<100 where !running.isActive || attribute(window, kAXMainAttribute) != true {
        _ = running.activate(options: [])
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
    guard running.isActive, attribute(window, kAXMainAttribute) == true else { fail("could not make the window main and the app active") }
    emit([:])
case "restore":
    _ = NSRunningApplication(processIdentifier: pid)?.activate(options: [])
    emit([:])
case "windows":
    func find(_ element: AXUIElement, _ identifier: String) -> AXUIElement? {
        if attribute(element, kAXIdentifierAttribute) == identifier { return element }
        return children(element).lazy.compactMap { find($0, identifier) }.first
    }
    let placeholder = windows.lazy.compactMap { find($0, "resonant.content-placeholder") }.first
    let focused: AXUIElement? = attribute(app, kAXFocusedUIElementAttribute)
    emit([
        "windows": windows.count,
        "sheets": windows.reduce(0) { count, window in
            count + children(window).filter { attribute($0, kAXRoleAttribute) == kAXSheetRole as String }.count
        },
        "placeholder": placeholder != nil,
        "placeholderFocused": placeholder.map { element in focused.map { CFEqual($0, element) } ?? false } ?? false,
    ])
case "press":
    var element: AXUIElement? = attribute(app, kAXMenuBarAttribute)
    for title in CommandLine.arguments[3].split(separator: "/").map(String.init) {
        // A menu bar item and a submenu item each hold one AXMenu whose children are the items.
        let items = element.map { children($0).flatMap { child in
            attribute(child, kAXRoleAttribute) == kAXMenuRole as String ? children(child) : [child]
        } } ?? []
        element = items.first { attribute($0, kAXTitleAttribute) == title }
    }
    guard let item = element else { fail("no menu item " + CommandLine.arguments[3]) }
    let enabled: Bool = attribute(item, kAXEnabledAttribute) ?? false
    let pressed = enabled && AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
    RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    emit(["enabled": enabled, "pressed": pressed])
default:
    fail("unknown command " + command)
}
`;

type State = Record<string, unknown> & { active: string | null; tree: string[]; firstResponder: string | null; focusedSurface: string | null };
type Windows = { windows: number; sheets: number; placeholder: boolean; placeholderFocused: boolean };

function frontmostPid() {
  const front = Bun.spawnSync(["/usr/bin/lsappinfo", "front"]);
  const info = Bun.spawnSync(["/usr/bin/lsappinfo", "info", "-only", "pid", front.stdout.toString().trim()]);
  return info.stdout.toString().match(/\bpid\s*=\s*(\d+)/)?.[1];
}

async function main() {
  mkdirSync(captures, { recursive: true });
  const scratch = mkdtempSync("/tmp/rsn-content-slot-");
  const returnTo = frontmostPid();
  try {
    const probe = join(scratch, "probe");
    await Bun.write(`${probe}.swift`, probeSource);
    const build = Bun.spawnSync(["/usr/bin/xcrun", "swiftc", "-O", "-o", probe, `${probe}.swift`], { env: toolEnv });
    if (!build.success) throw new Error(`Probe build failed\n${build.stderr}`);

    await withInstance({}, async instance => {
      const run = <T>(...args: string[]): T => {
        const result = Bun.spawnSync([probe, args[0]!, String(instance.pid), ...args.slice(1)], { timeout: 15_000 });
        if (!result.success) throw new Error(`probe ${args.join(" ")}: ${result.stderr.toString().trim()}`);
        return JSON.parse(result.stdout.toString());
      };

      await instance.withControl(async ({ call }) => {
        const perform = async (action: string, target = "") => {
          const { showMs: _, ...state } = await call("debug.perform", { action, target }, { client: "p1-content-slot", key: randomUUID() }) as State;
          return state as State;
        };
        const [terminal, content] = [randomUUID(), randomUUID()].map(id => id.toUpperCase());
        await perform("create-terminal", terminal);
        await perform("create-content", content);
        await perform("show", terminal);
        let state = await perform("show", content);
        assert.equal(state.active, content);
        assert.deepEqual(state.tree, []);

        run("activate");
        const frame = run<Windows>("windows");
        assert.ok(frame.placeholder, "placeholder view is not in the window");
        assert.ok(frame.placeholderFocused, "placeholder view is not the focused element");
        state = await perform("state");
        assert.equal(state.firstResponder, null);
        assert.equal(state.focusedSurface, null);
        const shot = join(captures, "content-slot.png");
        const capture = Bun.spawnSync(["/usr/sbin/screencapture", "-x", "-o", "-l", String(state.windowNumber), shot]);
        assert.equal(capture.exitCode, 0, capture.stderr.toString());
        process.stdout.write(`PASS placeholder: mounted and focused, tree empty, no focused surface (${shot})\n`);

        const pressed: string[] = [];
        const disabled: string[] = [];
        for (const path of terminalItems) {
          // Another app may take focus mid-run; the press compares focus, so re-take it first (a no-op when still active).
          run("activate");
          const before = await perform("state");
          const result = run<{ enabled: boolean; pressed: boolean }>("press", path);
          (result.pressed ? pressed : disabled).push(path);
          assert.ok(result.pressed || !result.enabled, `${path} is enabled but the press failed`);
          process.kill(instance.pid, 0);
          assert.deepEqual(await perform("state"), before, `${path} changed the host state`);
          assert.deepEqual(run<Windows>("windows"), frame, `${path} changed the windows or focus`);
        }
        process.stdout.write(`PASS menu actions: ${pressed.length} pressed, ${disabled.length} disabled, ` +
          `no crash and no change in host state, windows, sheets or focus\n`);
        if (disabled.length) process.stdout.write(`     disabled: ${disabled.join(", ")}\n`);
      });
    });
  } finally {
    if (returnTo) Bun.spawnSync([join(scratch, "probe"), "restore", returnTo]);
    rmSync(scratch, { recursive: true, force: true });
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
    process.stdout.write("p1-content-slot: placeholder shown, every terminal menu action is a no-op\n");
  } catch (error) {
    console.error(error instanceof Error ? error.message : "p1-content-slot failed");
    process.exitCode = 1;
  }
}

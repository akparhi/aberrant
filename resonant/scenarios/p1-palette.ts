// ui: focus
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { mkdirSync } from "node:fs";
import { join } from "node:path";
import { repoRoot, toolEnv } from "../scripts/env";
import { withInstance } from "../scripts/harness";

// Opens the palette through the controller's toggle override, the method the menu item and Ghostty's keybind call,
// and reads it back through accessibility, so the app is never activated. AppKit disables menu items while the
// app is inactive, so the menu item itself cannot be pressed from here.

const axProbe = String.raw`
import ApplicationServices
import Foundation

let args = CommandLine.arguments
let app = AXUIElementCreateApplication(Int32(args[2])!)

func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
}

func string(_ element: AXUIElement, _ key: String) -> String {
    attribute(element, key) as? String ?? ""
}

func children(_ element: AXUIElement) -> [AXUIElement] {
    attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
}

func all(_ element: AXUIElement, _ match: (AXUIElement) -> Bool) -> [AXUIElement] {
    (match(element) ? [element] : []) + children(element).flatMap { all($0, match) }
}

func press(_ element: AXUIElement?) {
    guard let element, AXUIElementPerformAction(element, kAXPressAction as CFString) == .success else { exit(4) }
}

let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
func inWindows(_ match: (AXUIElement) -> Bool) -> [AXUIElement] { windows.flatMap { all($0, match) } }
let isField = { (e: AXUIElement) in string(e, kAXRoleAttribute) == kAXTextFieldRole }
let isButton = { (e: AXUIElement) in string(e, kAXRoleAttribute) == kAXButtonRole }
let search = inWindows { isField($0) && string($0, kAXDescriptionAttribute) == "Search commands" }.first

/// The palette's rows: the buttons under the nearest ancestor of its search field that has any. The chrome
/// behind the palette has buttons with the same names, such as Toggle Sidebar.
func rows() -> [AXUIElement] {
    var node = search
    while let current = node {
        let buttons = all(current, isButton)
        if !buttons.isEmpty { return buttons }
        node = attribute(current, kAXParentAttribute).map { $0 as! AXUIElement }
    }
    return []
}

switch args[1] {
case "state":
    let fields = inWindows(isField)
    let state: [String: Any] = [
        "resonant": search != nil,
        "upstream": fields.contains { string($0, kAXPlaceholderValueAttribute) == "Execute a command\u{2026}" },
        "rows": rows().map { string($0, kAXDescriptionAttribute) },
    ]
    print(String(decoding: try! JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]), as: UTF8.self))
case "row":
    press(rows().first { string($0, kAXDescriptionAttribute).hasPrefix(args[3]) })
default:
    exit(3)
}
`;

type Palette = { resonant: boolean; upstream: boolean; rows: string[] };

const captures = join(repoRoot, ".tmp/verify/p1-15b");
mkdirSync(captures, { recursive: true });
const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail}\n`);

function ax(pid: number, ...args: string[]) {
  const run = Bun.spawnSync(["/usr/bin/swift", "-e", axProbe, ...args.slice(0, 1), String(pid), ...args.slice(1)], { env: toolEnv });
  assert.equal(run.exitCode, 0, `ax ${args.join(" ")} exited ${run.exitCode}: ${run.stderr}`);
  return run.stdout.toString();
}

await withInstance({}, async instance => {
  await instance.withControl(async ({ call }) => {
    const perform = async (action: string, target = "") =>
      await call("debug.perform", { action, target }, { client: "p1-palette", key: randomUUID() });
    const palette = () => JSON.parse(ax(instance.pid, "state")) as Palette;
    async function until<T>(what: string, read: () => T | Promise<T>, ok: (value: T) => boolean, timeoutMs = 5_000) {
      const deadline = Date.now() + timeoutMs;
      for (;;) {
        const value = await read();
        if (ok(value)) return value;
        if (Date.now() > deadline) throw new Error(`Timed out waiting for ${what}: ${JSON.stringify(value)}`);
        await Bun.sleep(50);
      }
    }
    const toggle = async () => await perform("toggle-palette") as { resonant: boolean; upstream: boolean };
    const opened = () => until("the resonant palette", palette, p => p.resonant || p.upstream);
    const closed = () => until("the palette to close", palette, p => !p.resonant && !p.upstream);

    const [terminal, placeholder] = [randomUUID(), randomUUID()].map(id => id.toUpperCase());
    await perform("create-terminal", terminal);
    await perform("create-content", placeholder);

    for (const [tab, kind] of [[terminal, "terminal"], [placeholder, "placeholder"]] as const) {
      await perform("show", tab);
      assert.deepEqual(await toggle(), { resonant: true, upstream: false }, kind);
      const shown = await opened();
      assert.ok(shown.resonant && !shown.upstream, `${kind}: ${JSON.stringify(shown)}`);
      for (const title of ["New Terminal", "Toggle Sidebar", "Cycle Theme"]) {
        assert.ok(shown.rows.some(row => row.startsWith(title)), `${kind}: no ${title} row in ${shown.rows}`);
      }
      Bun.spawnSync(["/usr/sbin/screencapture", "-x", "-o", "-l", String(await windowNumber()), join(captures, `${kind}.png`)]);
      assert.deepEqual(await toggle(), { resonant: false, upstream: false }, kind);
      await closed();
      pass(`open from ${kind} tab`, `resonant palette shown with its command rows, upstream absent; toggled closed`);
    }

    const collapsed = async () => (await call("debug.snapshot") as { sidebarCollapsed: boolean }).sidebarCollapsed;
    const before = await collapsed();
    await toggle();
    await opened();
    ax(instance.pid, "row", "Toggle Sidebar");
    await closed();
    await until("the sidebar to toggle", collapsed, value => value !== before);
    pass("run a command", `Toggle Sidebar from the palette moved sidebarCollapsed ${before} -> ${!before}; palette closed`);

    async function windowNumber() {
      return (await perform("state") as { windowNumber: number }).windowNumber;
    }
  });
});

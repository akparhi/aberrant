// The P3 exit criteria the other P3 scenarios leave open. The Show Files and Show Changes menu items carry ⇧⌘E and
// ⇧⌘D and open the selected project's panel only. A second single click replaces the preview tab and a keystroke pins
// it. The editor colors Swift from the active theme and follows a theme change, and a file over 1 MB opens without
// highlighting. A staged and an unstaged diff tab each switch from Unified to Split.
// Real keys and double clicks are P3-15c's; p3-files-open, p3-panel and p3-editor-cap cover the rest of the criterion.
// It takes the UI lock itself because it drives the window through accessibility and captures it.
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
const shots = join(repoRoot, ".tmp/verify/p3-15b");
const projects = ["alpha", "beta"];

const probeSource = String.raw`
import AppKit
import ApplicationServices

struct Failure: Error, CustomStringConvertible { let description: String }

func attribute<T>(_ element: AXUIElement, _ key: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
    return value as? T
}

func children(_ element: AXUIElement) -> [AXUIElement] { attribute(element, kAXChildrenAttribute) ?? [] }

func all(_ root: AXUIElement, _ test: (AXUIElement) -> Bool) -> [AXUIElement] {
    var found = test(root) ? [root] : []
    for child in children(root) { found += all(child, test) }
    return found
}

func window(_ pid: pid_t) throws -> AXUIElement {
    let windows: [AXUIElement] = attribute(AXUIElementCreateApplication(pid), kAXWindowsAttribute) ?? []
    guard let window = windows.first(where: { (attribute($0, kAXSubroleAttribute) as String?) == kAXStandardWindowSubrole }) else {
        throw Failure(description: "no workspace window")
    }
    return window
}

func role(_ element: AXUIElement) -> String { attribute(element, kAXRoleAttribute) ?? "" }

/// Static text matches on its value too; a text area's value is the whole document, so it never does.
func labelled(_ element: AXUIElement, _ text: String) -> Bool {
    [kAXDescriptionAttribute, kAXTitleAttribute, kAXIdentifierAttribute].contains { (attribute(element, $0) as String?) == text }
        || (role(element) == kAXStaticTextRole && (attribute(element, kAXValueAttribute) as String?) == text)
}

func element(_ pid: pid_t, _ text: String) throws -> AXUIElement {
    guard let match = all(try window(pid), { labelled($0, text) }).first else { throw Failure(description: "no element \"\(text)\"") }
    return match
}

func frame(_ element: AXUIElement) -> CGRect? {
    guard let position: AXValue = attribute(element, kAXPositionAttribute), let size: AXValue = attribute(element, kAXSizeAttribute)
    else { return nil }
    var origin = CGPoint.zero
    var extent = CGSize.zero
    AXValueGetValue(position, .cgPoint, &origin)
    AXValueGetValue(size, .cgSize, &extent)
    return CGRect(origin: origin, size: extent)
}

func menuItem(_ pid: pid_t, _ title: String) throws -> AXUIElement {
    guard let bar: AXUIElement = attribute(AXUIElementCreateApplication(pid), kAXMenuBarAttribute),
          let item = all(bar, { role($0) == kAXMenuItemRole && (attribute($0, kAXTitleAttribute) as String?) == title }).first
    else { throw Failure(description: "no menu item \"\(title)\"") }
    return item
}

func cgWindow(_ pid: pid_t) throws -> (id: CGWindowID, bounds: CGRect) {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    let rows = windows.compactMap { info -> (CGWindowID, CGRect)? in
        guard info[kCGWindowOwnerPID as String] as? Int32 == pid, info[kCGWindowLayer as String] as? Int == 0,
              let id = info[kCGWindowNumber as String] as? CGWindowID,
              let bounds = info[kCGWindowBounds as String] as? [String: Double] else { return nil }
        return (id, CGRect(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0, width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0))
    }
    guard let row = rows.max(by: { $0.1.width * $0.1.height < $1.1.width * $1.1.height }) else { throw Failure(description: "no CG window") }
    return (id: row.0, bounds: row.1)
}

/// screencapture sometimes refuses a window mid-redraw, so it tries again.
func capture(_ pid: pid_t, _ path: String) throws -> CGRect {
    let target = try cgWindow(pid)
    for _ in 0..<5 {
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        tool.arguments = ["-x", "-o", "-l", String(target.id), path]
        try tool.run()
        tool.waitUntilExit()
        if tool.terminationStatus == 0 { return target.bounds }
        Thread.sleep(forTimeInterval: 0.2)
    }
    throw Failure(description: "capture failed")
}

/// Captures the window and counts saturated pixels by hue, in twelve buckets, inside the editor's visible text.
func textColors(_ pid: pid_t, _ path: String) throws -> [String: Any] {
    guard let scroll = all(try window(pid), { role($0) == kAXScrollAreaRole && children($0).contains { role($0) == kAXTextAreaRole } })
        .first, let area = frame(scroll) else { throw Failure(description: "no editor text area") }
    let bounds = try capture(pid, path)
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Failure(description: "unreadable capture") }
    let scale = CGFloat(image.width) / bounds.width
    let crop = CGRect(x: (area.minX - bounds.minX) * scale, y: (area.minY - bounds.minY) * scale,
                      width: area.width * scale, height: area.height * scale).integral
    guard let region = image.cropping(to: crop) else { throw Failure(description: "editor outside the capture") }
    let rep = NSBitmapImageRep(cgImage: region)
    var buckets = [Int](repeating: 0, count: 12)
    var sampled = 0
    for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
        for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
            guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
            sampled += 1
            if color.saturationComponent > 0.2 && color.brightnessComponent > 0.35 {
                buckets[min(11, Int(color.hueComponent * 12))] += 1
            }
        }
    }
    return ["buckets": buckets, "sampled": sampled, "width": Int(area.width), "height": Int(area.height)]
}

let args = CommandLine.arguments
do {
    let pid = pid_t(args[2])!
    var result: Any = [String: Any]()
    switch args[1] {
    case "focus":
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    case "exists": result = ["exists": (try? element(pid, args[3])) != nil]
    case "selected": result = ["selected": (attribute(try element(pid, args[3]), kAXSelectedAttribute) as Bool?) ?? false]
    case "press":
        guard AXUIElementPerformAction(try element(pid, args[3]), kAXPressAction as CFString) == .success else {
            throw Failure(description: "press refused: \(args[3])")
        }
    case "menu":
        let item = try menuItem(pid, args[3])
        result = ["key": (attribute(item, kAXMenuItemCmdCharAttribute) as String?) ?? "",
                  "modifiers": (attribute(item, kAXMenuItemCmdModifiersAttribute) as Int?) ?? -1]
    case "press-button":
        // A changed-file row is a plain button whose tooltip is its repository path.
        let button = all(try window(pid), { role($0) == kAXButtonRole && (attribute($0, kAXHelpAttribute) as String?) == args[3] }).first
        guard let button, AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
            throw Failure(description: "no pressable button holds \"\(args[3])\"")
        }
    case "press-menu":
        guard AXUIElementPerformAction(try menuItem(pid, args[3]), kAXPressAction as CFString) == .success else {
            throw Failure(description: "menu press refused: \(args[3])")
        }
    case "capture": _ = try capture(pid, args[3])
    case "text-colors": result = try textColors(pid, args[3])
    default: throw Failure(description: "unknown command \(args[1])")
    }
    print(String(decoding: try JSONSerialization.data(withJSONObject: result), as: UTF8.self))
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
`;

type Tab = { id: string; kind: string; path?: string; staged?: boolean; isPreview: boolean };
type Panel = { open: boolean; upper: string };
type Entry = { id: string; selectedTab: string | null; tabs: Tab[]; panel: Panel };
type Snapshot = { selectedProject: string | null; theme: { ghostty: string }; projects: Entry[] };
type Mounted = { tab: string; kind: string; loaded: boolean; text: string };
type Colors = { buckets: number[]; sampled: number; width: number; height: number };
type Call = (method: string, params?: unknown) => Promise<unknown>;
type Probe = <T>(...args: string[]) => T;

const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail}\n`);

function frontmostPid() {
  const front = Bun.spawnSync(["/usr/bin/lsappinfo", "front"]);
  const info = Bun.spawnSync(["/usr/bin/lsappinfo", "info", "-only", "pid", front.stdout.toString().trim()]);
  return info.stdout.toString().match(/\bpid\s*=\s*(\d+)/)?.[1];
}

function git(cwd: string, ...args: string[]) {
  const result = Bun.spawnSync(["/usr/bin/git", "-C", cwd, "-c", "user.name=p3", "-c", "user.email=p3@example.invalid",
    "-c", "commit.gpgsign=false", ...args], { env: toolEnv });
  assert.ok(result.success, `git ${args.join(" ")}: ${result.stderr}`);
}

/** Swift with keywords, strings, numbers and comments on every screenful, so highlighting has colors to show. */
function swiftSource(name: string, lines: number) {
  const body = [`import Foundation`, ``, `/// ${name} fixture.`, `struct ${name} {`];
  for (let index = 0; body.length < lines - 1; index++) {
    body.push(`    // Row ${index} keeps a comment, a string and a number on screen.`,
      `    static let label${index} = "row ${index}"`, `    func value${index}(_ input: Int) -> Int { return input + ${index} }`);
  }
  return [...body.slice(0, lines - 1), `}`, ``].join("\n");
}

/** Repo per project. alpha holds three Swift files, a file over 1 MB, a staged edit and an unstaged edit. */
function writeFixture(home: string) {
  for (const dir of ["config/ghostty", "state"]) mkdirSync(join(home, dir), { recursive: true, mode: 0o700 });
  const roots = Object.fromEntries(projects.map(name => [name, join(home, name)]));
  for (const root of Object.values(roots)) mkdirSync(join(root, "Sources"), { recursive: true });
  for (const name of ["First", "Second", "Third", "Staged", "Unstaged"]) {
    writeFileSync(join(roots.alpha, `Sources/${name}.swift`), swiftSource(name, 60));
  }
  // About 1.2 MB of valid Swift: highlighting it would color it, so plain text proves the limit held.
  writeFileSync(join(roots.alpha, "Sources/Huge.swift"), swiftSource("Huge", 18_000));
  writeFileSync(join(roots.beta, "README.md"), "# beta\n");
  for (const root of Object.values(roots)) {
    git(root, "init", "-q", "-b", "main");
    git(root, "add", ".");
    git(root, "commit", "-qm", "fixture");
  }
  writeFileSync(join(roots.alpha, "Sources/Staged.swift"), swiftSource("Staged", 60).replace("row 3\"", "row three\""));
  git(roots.alpha, "add", "Sources/Staged.swift");
  writeFileSync(join(roots.alpha, "Sources/Unstaged.swift"), swiftSource("Unstaged", 60).replace("row 5\"", "row five\""));

  writeFileSync(join(home, "config/ghostty/config.ghostty"),
    "window-save-state = never\nconfirm-close-surface = false\nquit-after-last-window-closed = true\n");
  writeFileSync(join(home, "config/resonant.json"), JSON.stringify({
    projects: projects.map(name => ({ name, cwd: roots[name], color: "blue" })),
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
    const op = method === "hello" ? undefined : { client: "p3-accept-exit", key: randomUUID() };
    socket.write(JSON.stringify({ jsonrpc: "2.0", id: ++id, method, params, op }) + "\n");
    const next = await Promise.race([frames.next(), Bun.sleep(30_000).then(() => assert.fail(`${method} got no reply in 30 s`))]);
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
    const result = Bun.spawnSync([probePath, args[0], String(child.pid), ...args.slice(1)]);
    if (!result.success) throw new Error(`probe ${args.join(" ")}: ${result.stderr.toString().trim()}`);
    return JSON.parse(result.stdout.toString());
  };
  try {
    await control(join(home, "state/control.sock"), call => inspect(call, probe));
  } finally {
    child.kill("SIGKILL");
    await child.exited;
  }
}

/** Polls `read` until `accept` holds; the watcher, git, the socket and SwiftUI each land a beat after the cause. */
async function eventually<T>(label: string, read: () => T | Promise<T>, accept: (value: T) => boolean, tries = 150) {
  const attempt = async () => { try { return { value: await read() }; } catch (error) { return { error }; } };
  let latest = await attempt();
  for (let n = 0; !("value" in latest && accept(latest.value)) && n < tries; n++) {
    await Bun.sleep(100);
    latest = await attempt();
  }
  assert.ok("value" in latest && accept(latest.value), `${label}: got ${"value" in latest ? JSON.stringify(latest.value) : latest.error}`);
  return latest.value;
}

/** Hue buckets holding at least 0.05% of the sampled editor pixels: one per syntax color, roughly. */
const hues = (colors: Colors) => colors.buckets.flatMap((count, bucket) => count >= colors.sampled * 0.0005 ? [bucket] : []);

async function scenario(scratch: string) {
  assert.ok(existsSync(join(app, "Contents/MacOS/ghostty")), `Build the app first. Missing ${app}`);
  const probePath = join(scratch, "probe");
  await Bun.write(join(scratch, "probe.swift"), probeSource);
  const build = Bun.spawnSync(["/usr/bin/xcrun", "swiftc", "-O", join(scratch, "probe.swift"), "-o", probePath], { env: toolEnv });
  assert.ok(build.success, `Probe build failed\n${build.stderr}`);
  mkdirSync(shots, { recursive: true });
  const home = join(scratch, "home");
  writeFixture(home);

  await launch(home, probePath, async (call, probe) => {
    const snapshot = async () => await call("debug.snapshot") as Snapshot;
    const entry = async (id = "alpha") => (await snapshot()).projects.find(item => item.id === id)!;
    const mounted = async () => ((await call("debug.perform", { action: "documents", target: "" })) as { mounted: Mounted | null }).mounted;
    const shown = (label: string) => () => probe<{ exists: boolean }>("exists", label).exists;
    // The window briefly leaves the accessibility tree while a theme applies.
    const colors = (path: string) => eventually(`editor colors for ${path}`, () => probe<Colors>("text-colors", path), () => true, 30);
    const fileTabs = (next: Entry) => next.tabs.filter(tab => tab.kind === "file");
    const shownTab = (id: string) => eventually(`tab ${id.slice(0, 8)} loads`, mounted, next => next?.tab === id && next.loaded);

    await eventually("both projects load", snapshot, next => next.projects.length === projects.length);
    await call("workspace.project.select", { project_id: "alpha" });

    for (const [title, key] of [["Show Files", "E"], ["Show Changes", "D"]] as const) {
      const item = probe<{ key: string; modifiers: number }>("menu", title);
      // kAXMenuItemModifiers counts ⌘ as implied; 1 adds ⇧.
      assert.deepEqual([item.key.toUpperCase(), item.modifiers], [key, 1], `${title} carries ⇧⌘${key}`);
    }
    probe("press-menu", "Show Changes");
    await eventually("Show Changes opens alpha's panel on Changes", entry, next => next.panel.open && next.panel.upper === "changes");
    probe("press-menu", "Show Files");
    await eventually("Show Files switches alpha's panel to Files", entry, next => next.panel.open && next.panel.upper === "files");
    assert.equal((await entry("beta")).panel.open, false, "beta's panel stays closed");
    await call("workspace.project.select", { project_id: "beta" });
    probe("press-menu", "Show Changes");
    await eventually("Show Changes opens beta's panel", () => entry("beta"), next => next.panel.open && next.panel.upper === "changes");
    assert.equal((await entry()).panel.upper, "files", "alpha keeps Files");
    await call("workspace.project.select", { project_id: "alpha" });
    pass("shortcuts", "Show Files carries ⇧⌘E and Show Changes ⇧⌘D; each opened only the selected project's panel on its area");

    await eventually("the tree lists Sources", shown("Sources"), seen => seen);
    probe("press", "Sources");
    await eventually("Sources expands", shown("First.swift"), seen => seen);
    probe("press", "First.swift");
    const first = await eventually("a click opens a preview", entry, next => fileTabs(next).some(tab => tab.path === "Sources/First.swift"));
    const firstTab = fileTabs(first)[0];
    assert.equal(firstTab.isPreview, true, "a single click opens a preview");
    probe("press", "Second.swift");
    const replaced = await eventually("a second click replaces the preview", entry,
      next => fileTabs(next).length === 1 && fileTabs(next)[0].path === "Sources/Second.swift");
    const secondTab = fileTabs(replaced)[0];
    assert.ok(secondTab.isPreview && replaced.selectedTab === secondTab.id, "the replacement is the selected preview");
    await shownTab(secondTab.id);
    // The host can remount the replacement once more after it loads; the action types only into a mounted editor.
    await eventually("typed into the editor", () => call("debug.perform", { action: "document-type", target: secondTab.id }),
      typed => typed === true);
    await eventually("a keystroke pins the preview", entry, next => fileTabs(next).some(tab => tab.id === secondTab.id && !tab.isPreview));
    probe("press", "Third.swift");
    const kept = await eventually("the next click opens a new preview beside the pinned tab", entry,
      next => fileTabs(next).length === 2 && fileTabs(next).some(tab => tab.path === "Sources/Third.swift" && tab.isPreview));
    const thirdTab = fileTabs(kept).find(tab => tab.path === "Sources/Third.swift")!;
    pass("preview", "a second single click replaced the preview; a keystroke pinned it, and the next click opened a new preview beside it");

    await shownTab(thirdTab.id);
    assert.ok(probe<{ exists: boolean }>("exists", "Open in External Editor").exists, "the file tab has the external-editor button");
    await Bun.sleep(500);
    const themed = await colors(join(shots, "editor-theme-a.png"));
    const themeA = (await snapshot()).theme.ghostty;
    await call("workspace.theme.cycle", {});
    await eventually("the theme changes", snapshot, next => next.theme.ghostty !== themeA);
    await Bun.sleep(1_000);
    const recolored = await colors(join(shots, "editor-theme-b.png"));
    const [huesA, huesB] = [hues(themed), hues(recolored)];
    assert.ok(huesA.length >= 2 && huesB.length >= 2, `Swift shows at least two syntax hues in each theme: ${huesA} / ${huesB}`);
    assert.notDeepEqual(themed.buckets, recolored.buckets, "the editor's colors follow the theme");
    pass("syntax", `Third.swift shows hue buckets [${huesA}] in ${themeA} and [${huesB}] after a theme cycle; ` +
      `${join(shots, "editor-theme-a.png")}, ${join(shots, "editor-theme-b.png")}`);

    await call("debug.perform", { action: "document-open", target: "file:Sources/Huge.swift" });
    const huge = await eventually("Huge.swift opens", entry, next => next.tabs.some(tab => tab.path === "Sources/Huge.swift"));
    const hugeTab = huge.tabs.find(tab => tab.path === "Sources/Huge.swift")!;
    await shownTab(hugeTab.id);
    await Bun.sleep(1_000);
    const plain = await colors(join(shots, "editor-huge.png"));
    assert.ok(hues(plain).length <= 1, `a file over 1 MB opens without highlighting: hue buckets [${hues(plain)}]`);
    pass("large file", `Huge.swift (over 1 MB) shows hue buckets [${hues(plain)}] against [${huesB}] for Third.swift; ${join(shots, "editor-huge.png")}`);

    probe("press-menu", "Show Changes");
    await eventually("Show Changes switches alpha's panel to Changes", entry, next => next.panel.upper === "changes");
    for (const [path, staged, side] of [
      ["Sources/Staged.swift", true, "Staged"],
      ["Sources/Unstaged.swift", false, "Working tree"],
    ] as const) {
      await eventually(`a click on the ${path} Changes row`, () => probe("press-button", path), () => true, 50);
      const opened = await eventually(`${path} opens as a diff`, entry,
        next => next.tabs.some(tab => tab.kind === "diff" && tab.path === path && tab.staged === staged));
      const diffTab = opened.tabs.find(tab => tab.kind === "diff" && tab.path === path)!;
      await eventually(`the ${path} diff loads`, mounted, next => next?.tab === diffTab.id && next.kind === "diff" && next.loaded);
      await eventually("the diff opens in Unified", () => probe<{ selected: boolean }>("selected", "Unified").selected, selected => selected);
      assert.equal(shown(side)(), false, `Unified shows no ${side} column header`);
      probe("press", "Split");
      await eventually("Split is selected", () => probe<{ selected: boolean }>("selected", "Split").selected, selected => selected);
      await eventually(`Split shows the ${side} column`, shown(side), seen => seen);
      const shot = join(shots, `diff-${staged ? "staged" : "unstaged"}-split.png`);
      probe("capture", shot);
      pass(`diff ${staged ? "staged" : "unstaged"}`, `a click on its Changes row opened ${path} in Unified, and Split showed the HEAD and ${side} columns; ${shot}`);
    }
  });
}

if (process.env[lockHeld] !== "1") {
  const child = Bun.spawn(["/usr/bin/lockf", "-k", uiLock, process.execPath, import.meta.path], {
    env: { ...process.env, [lockHeld]: "1" }, stdout: "inherit", stderr: "inherit",
  });
  process.exitCode = await child.exited;
} else {
  const scratch = mkdtempSync(join(tmpdir(), "resonant-accept-"));
  const returnTo = frontmostPid();
  try {
    await scenario(scratch);
    process.stdout.write("p3-accept-exit passed\n");
  } catch (error) {
    process.stderr.write(`${error instanceof Error ? error.message : error}\n`);
    process.exitCode = 1;
  } finally {
    const probePath = join(scratch, "probe");
    if (returnTo && existsSync(probePath)) Bun.spawnSync([probePath, "focus", returnTo]);
    rmSync(scratch, { recursive: true, force: true });
  }
}

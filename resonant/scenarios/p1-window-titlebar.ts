// Checks the workspace window's 38 pt title row: that no system titlebar or title is drawn, where the row drags the
// window, and that the traffic lights keep the mock's 12 pt size and centers (z7betm) through clicks, keystrokes,
// focus changes, drags, a resize and a fullscreen round trip, in two launches, with AppKit's glyphs on hover.
// P0-09c saw the lights drop to 16 pt after tab clicks, a split, a shrink and ⌘T.
// AppKit's drag region ends at 32 pt, so the row's last 6 pt are not asserted.
// It takes the UI lock itself, and focus while it runs, because it drags with real mouse events.
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { repoRoot, toolEnv } from "../scripts/env";
import { withInstance } from "../scripts/harness";

const uiLock = `/tmp/resonant-ui-${process.getuid?.()}.lock`;
const lockHeld = "RESONANT_UI_LOCK_HELD";

/** Centers of the close, minimize and zoom buttons in points from the window's top-left, as the mock draws them. */
const expectedCenters = [[26, 19], [46, 19], [66, 19]] as const;
const expectedDiameter = 12;
const titleRow = 38;
const tolerance = 0.5;
const captureTolerance = 1;

const probeSource = String.raw`
import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

let titleRowPoints = 38

struct Failure: Error, CustomStringConvertible { let description: String }

func attribute<T>(_ element: AXUIElement, _ key: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
    return value as? T
}

func point(_ element: AXUIElement, _ key: String) -> CGPoint? {
    guard let value: AXValue = attribute(element, key) else { return nil }
    var result = CGPoint.zero
    return AXValueGetValue(value, .cgPoint, &result) ? result : nil
}

func size(_ element: AXUIElement, _ key: String) -> CGSize? {
    guard let value: AXValue = attribute(element, key) else { return nil }
    var result = CGSize.zero
    return AXValueGetValue(value, .cgSize, &result) ? result : nil
}

func window(_ pid: pid_t) throws -> AXUIElement {
    let app = AXUIElementCreateApplication(pid)
    let windows: [AXUIElement] = attribute(app, kAXWindowsAttribute) ?? []
    // ⌘T can open a terminal window beside the workspace window.
    let standard = windows.filter {
        (attribute($0, kAXSubroleAttribute) as String?) == kAXStandardWindowSubrole
            && (attribute($0, kAXTitleAttribute) as String?) == "Resonant"
    }
    guard standard.count == 1 else {
        let found = windows.map { "\((attribute($0, kAXSubroleAttribute) as String?) ?? "?") \((attribute($0, kAXTitleAttribute) as String?) ?? "")" }
        throw Failure(description: "expected one Resonant window, found \(found)")
    }
    return standard[0]
}

func frame(_ element: AXUIElement) throws -> CGRect {
    guard let origin = point(element, kAXPositionAttribute), let extent = size(element, kAXSizeAttribute) else {
        throw Failure(description: "no frame")
    }
    return CGRect(origin: origin, size: extent)
}

func geometry(_ pid: pid_t) throws -> [String: Any] {
    let window = try window(pid)
    let bounds = try frame(window)
    var lights: [[Double]] = []
    // AppKit reports a window button's accessibility frame 1 pt larger than the button on every side.
    let accessibilityOutset = 1.0
    for key in [kAXCloseButtonAttribute, kAXMinimizeButtonAttribute, kAXZoomButtonAttribute] {
        guard let button: AXUIElement = attribute(window, key) else { throw Failure(description: "no \(key)") }
        let rect = try frame(button)
        lights.append([rect.midX - bounds.minX, rect.midY - bounds.minY, rect.width - 2 * accessibilityOutset, rect.height - 2 * accessibilityOutset])
    }
    let fullscreen: Bool = attribute(window, "AXFullScreen") ?? false
    // A visible system title is an AXStaticText child of the window.
    let children: [AXUIElement] = attribute(window, kAXChildrenAttribute) ?? []
    let systemTitle = children.contains { (attribute($0, kAXRoleAttribute) as String?) == kAXStaticTextRole }
    return [
        "frame": [bounds.minX, bounds.minY, bounds.width, bounds.height], "lights": lights,
        "fullscreen": fullscreen, "systemTitle": systemTitle,
    ]
}

func waitUntil(_ seconds: Double, _ condition: () throws -> Bool) throws {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if try condition() { return }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
    throw Failure(description: "timed out")
}

func post(_ type: CGEventType, _ at: CGPoint, holding milliseconds: UInt32 = 30) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(milliseconds * 1000)
}

/// Drags from a point given in window coordinates and returns how far the window moved.
func drag(_ pid: pid_t, x: Double, y: Double, dx: Double, dy: Double) throws -> [Double] {
    let window = try window(pid)
    let before = try frame(window)
    let start = CGPoint(x: before.minX + x, y: before.minY + y)
    post(.mouseMoved, start)
    post(.leftMouseDown, start)
    for step in 1...12 {
        let t = Double(step) / 12
        post(.leftMouseDragged, CGPoint(x: start.x + dx * t, y: start.y + dy * t))
    }
    // A loaded machine can start the window drag late; the button must still be down when it does.
    usleep(400_000)
    post(.leftMouseUp, CGPoint(x: start.x + dx, y: start.y + dy))
    RunLoop.current.run(until: Date().addingTimeInterval(0.4))
    let after = try frame(window)
    return [after.minX - before.minX, after.minY - before.minY]
}

/// Clicks a point given in window coordinates.
func click(_ pid: pid_t, x: Double, y: Double) throws {
    let bounds = try frame(try window(pid))
    let at = CGPoint(x: bounds.minX + x, y: bounds.minY + y)
    post(.mouseMoved, at)
    post(.leftMouseDown, at, holding: 60)
    post(.leftMouseUp, at)
    RunLoop.current.run(until: Date().addingTimeInterval(0.4))
}

/// Presses a key with Command held.
func command(_ keyCode: CGKeyCode) {
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: down)
        event?.flags = .maskCommand
        event?.post(tap: .cghidEventTap)
        usleep(40_000)
    }
    RunLoop.current.run(until: Date().addingTimeInterval(0.8))
}

/// Brings the app forward through accessibility, which macOS allows even when the caller is not the active app.
func bringToFront(_ pid: pid_t) {
    AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
}

func activate(_ pid: pid_t) throws {
    guard let app = NSRunningApplication(processIdentifier: pid) else { throw Failure(description: "no app") }
    try waitUntil(10) {
        if !app.isActive { bringToFront(pid) }
        guard let window = try? window(pid) else { return false }
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        let main: Bool = attribute(window, kAXMainAttribute) ?? false
        return app.isActive && main
    }
}

func windowID(_ pid: pid_t) throws -> CGWindowID {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    guard let match = windows.first(where: {
        $0[kCGWindowOwnerPID as String] as? Int32 == pid && $0[kCGWindowLayer as String] as? Int == 0
    }), let id = match[kCGWindowNumber as String] as? CGWindowID else { throw Failure(description: "no CG window") }
    return id
}

/// Moves the pointer to a point given in window coordinates.
func hover(_ pid: pid_t, x: Double, y: Double) throws {
    let bounds = try frame(try window(pid))
    post(.mouseMoved, CGPoint(x: bounds.minX + x, y: bounds.minY + y))
    RunLoop.current.run(until: Date().addingTimeInterval(0.5))
}

/// Captures the window without its shadow and measures the red, yellow and green lights in points: center, width,
/// height, and how many dark glyph pixels sit inside each.
func capture(_ pid: pid_t, _ path: String) throws -> [String: Any] {
    let id = try windowID(pid)
    let tool = Process()
    tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    tool.arguments = ["-x", "-o", "-l", String(id), path]
    try tool.run()
    tool.waitUntilExit()
    guard tool.terminationStatus == 0, let image = NSBitmapImageRep(data: try Data(contentsOf: URL(fileURLWithPath: path))) else {
        throw Failure(description: "capture failed")
    }
    let bounds = try frame(try window(pid))
    let scale = Double(image.pixelsWide) / bounds.width
    var sums = Array(repeating: (x: 0.0, y: 0.0, n: 0.0, minX: Int.max, maxX: Int.min, minY: Int.max, maxY: Int.min), count: 3)
    for y in 0..<Int(Double(titleRowPoints) * scale) {
        for x in 0..<Int(100 * scale) {
            guard let c = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                  c.saturationComponent > 0.35, c.brightnessComponent > 0.35 else { continue }
            let hue = c.hueComponent
            let light: Int? = hue < 0.04 || hue > 0.95 ? 0 : hue > 0.08 && hue < 0.16 ? 1 : hue > 0.22 && hue < 0.45 ? 2 : nil
            guard let light else { continue }
            sums[light].x += Double(x) + 0.5
            sums[light].y += Double(y) + 0.5
            sums[light].n += 1
            sums[light].minX = min(sums[light].minX, x)
            sums[light].maxX = max(sums[light].maxX, x + 1)
            sums[light].minY = min(sums[light].minY, y)
            sums[light].maxY = max(sums[light].maxY, y + 1)
        }
    }
    let minimum = 20 * scale * scale
    guard sums.allSatisfy({ $0.n > minimum }) else {
        throw Failure(description: "lights not found in capture: \(sums.map { Int($0.n) })")
    }
    // AppKit draws the hover glyphs in a darker shade of each light; the light's own edge stays out of the 4 pt radius.
    let glyphs = sums.map { light -> Int in
        let cx = light.x / light.n, cy = light.y / light.n, radius = 4 * scale
        var levels: [CGFloat] = []
        for y in Int(cy - radius)...Int(cy + radius) {
            for x in Int(cx - radius)...Int(cx + radius) where hypot(Double(x) + 0.5 - cx, Double(y) + 0.5 - cy) <= radius {
                guard let c = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                levels.append((c.redComponent + c.greenComponent + c.blueComponent) / 3)
            }
        }
        let brightest = levels.max() ?? 0
        return levels.filter { $0 < 0.6 * brightest }.count
    }
    func rgb(_ x: Int, _ y: Int) -> [CGFloat] {
        guard let c = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return [-1, -1, -1] }
        return [c.redComponent, c.greenComponent, c.blueComponent]
    }
    func differs(_ a: [CGFloat], _ b: [CGFloat]) -> Bool { zip(a, b).contains { abs($0 - $1) > 0.03 } }
    // The sidebar's corner of the row holds only the lights, so a system titlebar's 32 pt band would show as a color change.
    let sidebarX = Int(150 * scale)
    let sidebarRow = rgb(sidebarX, Int(Double(titleRowPoints - 2) * scale))
    let titlebarBand = (Int(scale)..<Int(Double(titleRowPoints - 1) * scale)).filter { differs(rgb(sidebarX, $0), sidebarRow) }.count
    // Past the action buttons, the row's color runs down to where the content starts.
    let edgeX = image.pixelsWide - Int(3 * scale)
    let rowColor = rgb(edgeX, Int(20 * scale))
    var rowEnd = Int(20 * scale)
    while rowEnd < Int(60 * scale), !differs(rgb(edgeX, rowEnd), rowColor) { rowEnd += 1 }
    let lights = sums.map {
        [$0.x / $0.n / scale, $0.y / $0.n / scale, Double($0.maxX - $0.minX) / scale, Double($0.maxY - $0.minY) / scale]
    }
    return [
        "scale": scale, "lights": lights, "glyphs": glyphs, "titlebarBand": titlebarBand, "rowHeight": Double(rowEnd) / scale,
    ]
}

let args = CommandLine.arguments
do {
    let pid = pid_t(args[2])!
    let result: Any
    switch args[1] {
    case "geometry": result = try geometry(pid)
    case "activate": try activate(pid); result = try geometry(pid)
    case "drag": result = try drag(pid, x: Double(args[3])!, y: Double(args[4])!, dx: Double(args[5])!, dy: Double(args[6])!)
    case "click": try click(pid, x: Double(args[3])!, y: Double(args[4])!); result = try geometry(pid)
    case "command": command(CGKeyCode(args[3])!); result = [:] as [String: Any]
    case "resize":
        let window = try window(pid)
        var extent = CGSize(width: Double(args[3])!, height: Double(args[4])!)
        guard let value = AXValueCreate(.cgSize, &extent),
              AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value) == .success else {
            throw Failure(description: "resize refused")
        }
        try waitUntil(3) { try frame(window).size == extent }
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        result = try geometry(pid)
    case "fullscreen":
        let window = try window(pid)
        let on = args[3] == "on"
        guard AXUIElementSetAttributeValue(window, "AXFullScreen" as CFString, on as CFBoolean) == .success else {
            throw Failure(description: "fullscreen refused")
        }
        try waitUntil(10) { (attribute(window, "AXFullScreen") as Bool?) == on }
        // The Space transition animates after the attribute flips.
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        result = try geometry(pid)
    case "capture": result = try capture(pid, args[3])
    case "hover": try hover(pid, x: Double(args[3])!, y: Double(args[4])!); result = [:] as [String: Any]
    case "focus":
        bringToFront(pid)
        result = [:] as [String: Any]
    default: throw Failure(description: "unknown command \(args[1])")
    }
    let data = try JSONSerialization.data(withJSONObject: result)
    print(String(decoding: data, as: UTF8.self))
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
`;

type Geometry = { frame: number[]; lights: number[][]; fullscreen: boolean; systemTitle: boolean };
type Capture = { scale: number; lights: number[][]; glyphs: number[]; titlebarBand: number; rowHeight: number };

function frontmostPid() {
  const front = Bun.spawnSync(["/usr/bin/lsappinfo", "front"]);
  const info = Bun.spawnSync(["/usr/bin/lsappinfo", "info", "-only", "pid", front.stdout.toString().trim()]);
  return info.stdout.toString().match(/\bpid\s*=\s*(\d+)/)?.[1];
}

/** Each light is `[centerX, centerY, width, height]` in points from the window's top-left. */
function assertLights(label: string, lights: number[][], within: number) {
  lights.forEach(([x, y, width, height], index) => {
    const [ex, ey] = expectedCenters[index]!;
    if (Math.abs(x! - ex) > within || Math.abs(y! - ey) > within) {
      throw new Error(`${label}: light ${index} center is (${x!.toFixed(2)}, ${y!.toFixed(2)}), expected (${ex}, ${ey})`);
    }
    if (Math.abs(width! - expectedDiameter) > within || Math.abs(height! - expectedDiameter) > within) {
      throw new Error(`${label}: light ${index} is ${width} x ${height} pt, expected ${expectedDiameter} pt`);
    }
  });
  const shown = lights.map(([x, y, width, height]) => `(${x!.toFixed(2)}, ${y!.toFixed(2)}) ${width!.toFixed(1)}x${height!.toFixed(1)}`);
  process.stdout.write(`${label}: ${shown.join(" ")}\n`);
}

const shots = join(repoRoot, ".tmp/verify/p1-window-titlebar");

async function scenario(scratch: string) {
  const probe = join(scratch, "probe");
  const source = join(scratch, "probe.swift");
  await Bun.write(source, probeSource);
  const build = Bun.spawnSync(["/usr/bin/xcrun", "swiftc", "-O", source, "-o", probe], { env: toolEnv });
  if (!build.success) throw new Error(`Probe build failed\n${build.stderr}`);

  const returnTo = frontmostPid();
  const launchCenters: number[][][] = [];
  try {
    for (const launch of [1, 2]) {
      await withInstance({}, async instance => {
        const run = <T>(...args: (string | number)[]): T => {
          const result = Bun.spawnSync([probe, args[0]!.toString(), String(instance.pid), ...args.slice(1).map(String)]);
          if (!result.success) throw new Error(`probe ${args.join(" ")}: ${result.stderr.toString().trim()}`);
          return JSON.parse(result.stdout.toString());
        };
        const checkCapture = (label: string) => {
          const shot = join(shots, `launch${launch}-${label}.png`);
          const capture = run<Capture>("capture", shot);
          assertLights(`launch ${launch} ${label} capture`, capture.lights, captureTolerance);
          if (capture.titlebarBand !== 0) {
            throw new Error(`launch ${launch} ${label}: ${capture.titlebarBand} pixel rows in the sidebar's top 38 pt differ, so a system titlebar is drawn`);
          }
          if (Math.abs(capture.rowHeight - titleRow) > tolerance) {
            throw new Error(`launch ${launch} ${label}: the title row is ${capture.rowHeight} pt tall, expected ${titleRow}`);
          }
          return capture;
        };

        await instance.withControl(async control => {
          const snapshot = await control.call("debug.snapshot") as { version?: unknown };
          if (snapshot.version !== 1) throw new Error("debug.snapshot did not return version 1");
        });

        const start = run<Geometry>("activate");
        if (start.systemTitle) throw new Error(`launch ${launch}: the window shows a system title`);
        assertLights(`launch ${launch} start`, start.lights, tolerance);
        launchCenters.push(start.lights);
        const resting = checkCapture("start");

        run("hover", ...expectedCenters[0]);
        const hovered = checkCapture("hover");
        run("hover", start.frame[2]! / 2, 200);
        if (resting.glyphs.some(count => count !== 0) || hovered.glyphs.some(count => count < 20)) {
          throw new Error(`launch ${launch}: hovering the lights showed no glyphs (dark pixels ${resting.glyphs} at rest, ${hovered.glyphs} on hover)`);
        }
        process.stdout.write(`launch ${launch}: glyph pixels ${resting.glyphs} at rest, ${hovered.glyphs} on hover\n`);

        const width = start.frame[2]!;
        const height = start.frame[3]!;
        const afterEach = (label: string) => assertLights(`launch ${launch} after ${label}`, run<Geometry>("geometry").lights, tolerance);

        // Where the tab strip's tabs sit, in AppKit's titlebar and in the band below it, then in the content.
        for (const [x, y] of [[140, 19], [300, 35], [width / 2, 200]] as const) {
          assertLights(`launch ${launch} after click at (${x}, ${y})`, run<Geometry>("click", x, y).lights, tolerance);
        }
        for (const [name, keyCode] of [["⌘T", 17], ["⌘D", 2]] as const) {
          run("command", keyCode);
          afterEach(name);
          run("activate");
          afterEach(`${name} and refocus`);
        }

        const dragAt = (y: number, dx: number, dy: number) => run<number[]>("drag", width / 2, y, dx, dy);
        for (const [y, dx, dy] of [[30, 40, 20], [16, -40, -20]] as const) {
          const moved = dragAt(y, dx, dy);
          if (Math.abs(moved[0]! - dx) > 1 || Math.abs(moved[1]! - dy) > 1) {
            throw new Error(`A drag at y=${y} moved the window by (${moved}), expected (${dx}, ${dy})`);
          }
          process.stdout.write(`launch ${launch}: drag at y=${y} moved (${moved})\n`);
        }
        const belowRow = dragAt(titleRow + 3, 40, 20);
        if (belowRow[0] !== 0 || belowRow[1] !== 0) {
          throw new Error(`A drag at y=${titleRow + 3} moved the window by (${belowRow}), expected no move`);
        }
        afterEach("drag");
        checkCapture("drag");

        const shrunk = run<Geometry>("resize", width - 200, height - 120);
        assertLights(`launch ${launch} after shrink`, shrunk.lights, tolerance);
        checkCapture("resize");

        if (!run<Geometry>("fullscreen", "on").fullscreen) throw new Error("Window did not enter fullscreen");
        const restored = run<Geometry>("fullscreen", "off");
        if (restored.fullscreen) throw new Error("Window did not leave fullscreen");
        assertLights(`launch ${launch} after fullscreen`, restored.lights, tolerance);
        run("activate");
        checkCapture("fullscreen");
      });
    }
  } finally {
    if (returnTo) Bun.spawnSync([probe, "focus", returnTo]);
  }

  const [first, second] = launchCenters;
  first!.forEach(([x, y], index) => {
    const [x2, y2] = second![index]!;
    if (x !== x2 || y !== y2) throw new Error(`Light ${index} moved between launches: (${x}, ${y}) then (${x2}, ${y2})`);
  });
  process.stdout.write("Traffic-light centers match across launches\n");
}

if (process.env[lockHeld] !== "1") {
  const child = Bun.spawn(["/usr/bin/lockf", "-k", uiLock, process.execPath, import.meta.path], {
    env: { ...process.env, [lockHeld]: "1" }, stdout: "inherit", stderr: "inherit",
  });
  process.exitCode = await child.exited;
} else {
  const scratch = mkdtempSync(join(tmpdir(), "resonant-titlebar-"));
  try {
    await Bun.$`mkdir -p ${shots}`.quiet();
    await scenario(scratch);
    process.stdout.write("p1-window-titlebar passed\n");
  } catch (error) {
    process.stderr.write(`${error instanceof Error ? error.message : error}\n`);
    process.exitCode = 1;
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
}

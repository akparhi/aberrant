// Changes the theme over the control socket and reads the window through accessibility. The theme HUD appears
// 72 pt below the window top, centred over the content column right of the 288 pt sidebar; a cycle restarts its
// 1.5 s clock, and it then fades. The first change selects Noctis so the capture shows mock c4F9HF's state.
import assert from "node:assert/strict";
import { cpSync, mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { repoRoot, toolEnv } from "../scripts/env";
import { withInstance } from "../scripts/harness";

const shots = join(repoRoot, ".tmp/verify/theme-hud");
const hud = "resonant.theme-hud";

const probeSource = String.raw`
import AppKit
import ApplicationServices

func attribute<T>(_ element: AXUIElement, _ key: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
    return value as? T
}

func frame(_ element: AXUIElement) -> CGRect? {
    guard let position: AXValue = attribute(element, kAXPositionAttribute),
          let extent: AXValue = attribute(element, kAXSizeAttribute) else { return nil }
    var origin = CGPoint.zero, size = CGSize.zero
    guard AXValueGetValue(position, .cgPoint, &origin), AXValueGetValue(extent, .cgSize, &size) else { return nil }
    return CGRect(origin: origin, size: size)
}

func find(_ root: AXUIElement, _ id: String) -> AXUIElement? {
    if (attribute(root, kAXIdentifierAttribute) as String?) == id { return root }
    for child in (attribute(root, kAXChildrenAttribute) as [AXUIElement]?) ?? [] {
        if let match = find(child, id) { return match }
    }
    return nil
}

func rect(_ r: CGRect?) -> Any { r.map { ["x": $0.minX, "y": $0.minY, "width": $0.width, "height": $0.height] } ?? NSNull() }

let args = CommandLine.arguments
let pid = pid_t(args[2])!
let windows: [AXUIElement] = attribute(AXUIElementCreateApplication(pid), kAXWindowsAttribute) ?? []
guard let window = windows.first(where: { (attribute($0, kAXTitleAttribute) as String?) == "Resonant" }) else {
    FileHandle.standardError.write(Data("no Resonant window\n".utf8))
    exit(1)
}
switch args[1] {
case "frames":
    let found = find(window, args[3])
    let result: [String: Any] = ["window": rect(frame(window)), "element": rect(found.flatMap(frame))]
    print(String(decoding: try! JSONSerialization.data(withJSONObject: result), as: UTF8.self))
case "capture":
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    guard let id = list.first(where: {
        $0[kCGWindowOwnerPID as String] as? Int32 == pid && $0[kCGWindowLayer as String] as? Int == 0
    })?[kCGWindowNumber as String] as? CGWindowID else { exit(1) }
    let tool = Process()
    tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    tool.arguments = ["-x", "-o", "-l", String(id), args[3]]
    try! tool.run()
    tool.waitUntilExit()
    exit(tool.terminationStatus)
default:
    exit(2)
}
`;

type Rect = { x: number; y: number; width: number; height: number };
type Frames = { window: Rect | null; element: Rect | null };

mkdirSync(shots, { recursive: true });
const probePath = join(shots, "hud-probe");
writeFileSync(`${probePath}.swift`, probeSource);
const build = Bun.spawnSync(["/usr/bin/xcrun", "swiftc", "-O", `${probePath}.swift`, "-o", probePath], { env: toolEnv });
assert.ok(build.success, `Probe build failed\n${build.stderr}`);

const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail}\n`);

try {
  await withInstance({}, async instance => {
    cpSync(join(repoRoot, "resonant/themes"), join(instance.home, "config/ghostty/themes"), { recursive: true });
    const probe = (...args: string[]) => {
      const result = Bun.spawnSync([probePath, args[0]!, String(instance.pid), ...args.slice(1)]);
      if (!result.success) throw new Error(`probe ${args.join(" ")}: ${result.stderr.toString().trim()}`);
      return result.stdout.toString();
    };
    const frames = () => JSON.parse(probe("frames", hud)) as Frames;
    const capture = (name: string) => probe("capture", join(shots, name));
    const waitFor = async (label: string, accept: (f: Frames) => boolean, tries = 100) => {
      let latest = frames();
      for (let attempt = 0; !accept(latest) && attempt < tries; attempt++) {
        await Bun.sleep(50);
        latest = frames();
      }
      assert.ok(accept(latest), `${label}: ${JSON.stringify(latest)}`);
      return latest;
    };

    await waitFor("window is readable", f => f.window !== null);
    assert.equal(frames().element, null, "no HUD at launch");
    capture("real-before.png");
    pass("launch", "no HUD before the first cycle");

    await instance.withControl(async control => {
      const op = (key: string) => ({ client: "p2-theme-hud", key });
      await control.call("workspace.theme.set", { ghostty: "Noctis", claude: "noctis" }, op("noctis"));
      const shown = await waitFor("HUD appears after a theme change", f => f.element !== null);
      capture("real-hud.png");
      const window = shown.window!, element = shown.element!;
      assert.equal(element.width, 420, "HUD is 420 pt wide");
      assert.equal(element.y - window.y, 72, "HUD top is 72 pt below the window top");
      assert.equal(element.x - window.x, 288 + (window.width - 288 - element.width) / 2, "HUD is centred in the content column");
      pass("shown", `HUD ${element.width}x${element.height} at ${element.x - window.x},${element.y - window.y} in a ${window.width}x${window.height} window`);

      await Bun.sleep(1_000);
      await control.call("workspace.theme.cycle", {}, op("cycle"));
      await Bun.sleep(1_000);
      assert.notEqual(frames().element, null, "a cycle restarts the HUD clock");
      pass("restart", "HUD still up 2 s after the first change, 1 s after the cycle");

      const started = performance.now();
      await waitFor("HUD fades after the clock runs out", f => f.element === null, 100);
      capture("real-after.png");
      pass("hidden", `HUD gone ${Math.round(1_000 + performance.now() - started)} ms after the cycle`);
    });
  });
  process.stdout.write("p2-theme-hud-ui: the HUD shows on a theme change, restarts on the next and fades\n");
} catch (error) {
  console.error(error instanceof Error ? error.message : "p2-theme-hud-ui failed");
  process.exitCode = 1;
}

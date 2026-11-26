import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { appendFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { repoRoot, toolEnv } from "../scripts/env";
import { withInstance } from "../scripts/harness";
import { builtApp } from "../scripts/launch";

// Resonant reads its terminal and resonant settings from <config>/config alone. Font sizes planted in Ghostty's own
// config files inside the isolated home must not reach the terminal; edits to the resonant file must, on SIGUSR2,
// with resonant keys and no Configuration Errors window. A launcher prints one full block at the terminal's first cell,
// and a window capture puts its edge at defaults.ghostty's padding. A first launch writes a template the core accepts.

const uiLock = `/tmp/resonant-ui-${process.getuid?.()}.lock`;
const evidence = join(repoRoot, ".tmp/verify/p1-config-file");
const executable = join(builtApp(repoRoot, "Debug"), "Contents/MacOS/ghostty");
const op = () => ({ client: "p1-config-file", key: randomUUID() });
type Snapshot = { projects: { id: string }[] };
type Frame = { x: number; y: number; width: number; height: number; scale: number };
type Loaded = { fontSize: number; launchers: string[]; shortcuts: Record<string, string>; surface: Frame | null };
const defaults = { fontSize: 16, paddingLeft: 10, paddingTop: 6 };

const windowProbe = String.raw`
import CoreGraphics
let pid = Int32(CommandLine.arguments[1])!
let windows = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
for window in windows where window[kCGWindowOwnerPID as String] as? Int32 == pid {
    print(window[kCGWindowName as String] as? String ?? "")
}
`;

// Prints the first pixel, in points from the rect's top-left, that differs from the rect's corner pixel.
const inkProbe = String.raw`
import AppKit
let arguments = CommandLine.arguments
let image = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: arguments[1])))!
let scale = Double(arguments[6])!
let rect = arguments[2...5].map { Int(Double($0)! * scale) }
func pixel(_ x: Int, _ y: Int) -> [Int] {
    let color = image.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
    return [color.redComponent, color.greenComponent, color.blueComponent].map { Int($0 * 255) }
}
let background = pixel(rect[0] + 1, rect[1] + 1)
var left = Int.max, top = Int.max
for y in rect[1]..<(rect[1] + rect[3] / 4) {
    for x in rect[0]..<(rect[0] + rect[2] / 4) where zip(pixel(x, y), background).map({ abs($0 - $1) }).max()! > 64 {
        left = min(left, x - rect[0])
        top = min(top, y - rect[1])
    }
}
print(Double(left) / scale, Double(top) / scale)
`;

function compile(scratch: string, name: string, program: string) {
  const source = join(scratch, `${name}.swift`);
  writeFileSync(source, program);
  const binary = join(scratch, name);
  const result = Bun.spawnSync(["/usr/bin/swiftc", "-O", "-o", binary, source], { env: toolEnv });
  if (!result.success) throw new Error(`${name} did not compile:\n${result.stderr}`);
  return binary;
}

async function until<T>(read: () => Promise<T> | T, done: (value: T) => boolean, what: string, timeoutMs = 10_000) {
  const deadline = Date.now() + timeoutMs;
  for (;;) {
    const value = await read();
    if (done(value)) return value;
    if (Date.now() > deadline) throw new Error(`Timed out waiting for ${what}: ${JSON.stringify(value)}`);
    await Bun.sleep(100);
  }
}

const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail}\n`);

async function runningApp(probe: string, ink: string) {
  const record: Record<string, unknown> = {};
  await withInstance({}, async instance => {
    const config = join(instance.home, "config");
    const windowNames = () => Bun.spawnSync([probe, String(instance.pid)]).stdout.toString().split("\n").filter(Boolean);
    const errorsWindow = () => windowNames().includes("Configuration Errors");
    const project = join(instance.home, "project");
    mkdirSync(project);
    writeFileSync(join(config, "resonant.json"), JSON.stringify({ projects: [{ name: "alpha", cwd: project }] }));

    await instance.withControl(async ({ call }) => {
      const loaded = async () => await call("debug.perform", { action: "config", target: "" }, op()) as Loaded;
      const fontSize = async () => (await loaded()).fontSize;
      const snapshot = async () => await call("debug.snapshot") as Snapshot;

      await until(snapshot, state => state.projects.length === 1, "alpha to load from resonant.json");
      const initial = await fontSize();
      assert.equal(initial, defaults.fontSize, `with no font-size line anywhere the terminal uses defaults.ghostty's ${defaults.fontSize}`);
      pass("default", `font-size ${initial} from defaults.ghostty`);

      mkdirSync(join(config, "ghostty"));
      writeFileSync(join(config, "ghostty/config"), "font-size = 21\n");
      writeFileSync(join(config, "ghostty/config.ghostty"), "font-size = 22\n");
      appendFileSync(join(config, "config"), `font-size = 15\nresonant-launcher = name:Probe,run:"clear; echo █"\nresonant-shortcut = showFiles=shift+super+y\n`);
      process.kill(instance.pid, "SIGUSR2");
      const edited = await until(fontSize, size => size !== defaults.fontSize, "the edited font-size");
      assert.equal(edited, 15, "the resonant file's font-size wins and Ghostty's own files are not read");
      pass("reload", `font-size ${edited} from the resonant file; Ghostty's config (21) and config.ghostty (22) ignored`);

      const { launchers, shortcuts } = await until(loaded, state => state.launchers.includes("Probe"), "the reloaded resonant-launcher");
      assert.equal(shortcuts.showFiles, "shift+super+y", "the reloaded resonant-shortcut binds showFiles");
      pass("resonant keys", `reload applied launchers ${JSON.stringify(launchers)} and showFiles = ${shortcuts.showFiles}`);

      await call("workspace.tab.new", { project_id: "alpha", launcher: "probe" }, op());
      await Bun.sleep(2_500);
      const surface = (await loaded()).surface;
      assert.ok(surface, "the probe tab's terminal is the focused surface");
      const { windowNumber } = await call("debug.perform", { action: "state", target: "" }, op()) as { windowNumber: number };
      const shot = join(evidence, "padding.png");
      const capture = Bun.spawnSync(["/usr/sbin/screencapture", "-x", "-o", "-l", String(windowNumber), shot]);
      assert.equal(capture.exitCode, 0, capture.stderr.toString());
      const [left, top] = Bun.spawnSync([ink, shot, ...[surface.x, surface.y, surface.width, surface.height, surface.scale].map(String)])
        .stdout.toString().trim().split(" ").map(Number);
      const off = (actual: number, wanted: number) => Math.abs(actual - wanted) > 1 / surface.scale;
      assert.ok(!off(left, defaults.paddingLeft) && !off(top, defaults.paddingTop),
        `the block starts ${left} pt left and ${top} pt down, expected ${defaults.paddingLeft} and ${defaults.paddingTop} (${shot})`);
      pass("padding", `the first cell's block starts ${left} pt from the terminal's left and ${top} pt from its top (${shot})`);
      Object.assign(record, { surface, padding: { left, top } });

      await Bun.sleep(1_000);
      const names = windowNames();
      assert.ok(!names.includes("Configuration Errors"), `resonant keys raise no Configuration Errors window; windows ${JSON.stringify(names)}`);
      pass("no errors window", `windows ${JSON.stringify(names)}`);

      appendFileSync(join(config, "config"), "not-a-ghostty-key = 1\n");
      process.kill(instance.pid, "SIGUSR2");
      await until(errorsWindow, Boolean, "the Configuration Errors window for an unknown Ghostty key");
      pass("control", "an unknown Ghostty key in the same file does open Configuration Errors, so the probe sees it");
      Object.assign(record, { initial, edited, names, launchers, settings: readFileSync(join(config, "config"), "utf8") });
    });
  });
  return record;
}

async function firstLaunch() {
  const home = mkdtempSync("/tmp/rsn-first-");
  let child: ReturnType<typeof Bun.spawn> | undefined;
  try {
    const env = {
      ...toolEnv, RESONANT_HOME: home, XDG_CONFIG_HOME: join(home, "config"), XDG_DATA_HOME: join(home, "data"),
      XDG_STATE_HOME: join(home, "state"), XDG_CACHE_HOME: join(home, "cache"), CFFIXED_USER_HOME: join(home, "user"),
      LLVM_PROFILE_FILE: join(home, "%p.profraw"), GHOSTTY_CONFIG_PATH: undefined, RESONANT_HARNESS_TOKEN: undefined,
    };
    const settings = join(home, "config/config");
    child = Bun.spawn([executable], { cwd: home, env, stdout: "ignore", stderr: "ignore" });
    await until(() => existsSync(settings), Boolean, "the first launch to write the resonant config", 30_000);
    await Bun.sleep(200);
    const template = readFileSync(settings, "utf8");
    const validation = Bun.spawnSync([executable, "+validate-config", `--config-file=${settings}`], { env });
    const output = validation.stdout.toString() + validation.stderr.toString();
    writeFileSync(join(evidence, "first-launch-config"), template);
    writeFileSync(join(evidence, "validate-config.txt"), `exit ${validation.exitCode}\n${output}`);
    assert.equal(validation.exitCode, 0, `+validate-config rejects the created file:\n${output}`);
    assert.ok(template.split("\n").every(line => line === "" || line.startsWith("#")), "the template holds only comments");
    pass("first launch", `wrote ${template.split("\n").length} comment lines; +validate-config exits 0`);
  } finally {
    if (child && child.exitCode === null) {
      const escalation = setTimeout(() => child?.kill("SIGKILL"), 3000);
      child.kill("SIGTERM");
      await child.exited;
      clearTimeout(escalation);
    }
    rmSync(home, { recursive: true, force: true });
  }
}

async function main() {
  mkdirSync(evidence, { recursive: true });
  const scratch = mkdtempSync("/tmp/rsn-config-probe-");
  try {
    const record = await runningApp(compile(scratch, "window-probe", windowProbe), compile(scratch, "ink-probe", inkProbe));
    await firstLaunch();
    writeFileSync(join(evidence, "p1-config-file.json"), JSON.stringify(record, null, 2));
    process.stdout.write(`p1-config-file: evidence in ${evidence}\n`);
  } finally {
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
  } catch (error) {
    console.error(error instanceof Error ? error.message : "Scenario failed");
    process.exitCode = 1;
  }
}

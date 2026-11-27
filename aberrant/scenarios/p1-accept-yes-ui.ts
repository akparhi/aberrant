// ui: focus
import assert from "node:assert/strict";
import { createHash, randomUUID } from "node:crypto";
import { existsSync, mkdirSync, readdirSync, writeFileSync } from "node:fs";
import { appendFile, mkdir, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { repoRoot, toolEnv } from "../scripts/env";
import { builtApp } from "../scripts/launch";
import { withInstance } from "../scripts/harness";

// The P0-09f frame check on the real host (P0-09g parity rule). Workspace tabs and native Ghostty tabs in one
// instance swap between a quiet cyan terminal and a magenta one with `yes` running, each in a key window. One
// ScreenCaptureKit helper captures both paths, so frame times and switch times share the Mach clock.

type State = { active: string | null; tabs: Record<string, { surfaces: { id: string; pid: number }[] }>; firstResponder: string | null;
  windowNumber: number; showMs: number | null };
type Frame = { at: number; cyan: number; magenta: number; total: number };
type Switch = { path: Path; to: Marker; entry: number; ms?: number };
type Marker = "cyan" | "magenta";
type Path = "workspace" | "native";

const rounds = 5;
const switchesPerRound = 24;
const dwellMs = 300;
const markerShare = 0.05;
const out = join(repoRoot, ".tmp/verify/p1-16");
mkdirSync(out, { recursive: true });

// The budgets hold for the binary that ships. A Debug Zig core parses `yes` so slowly that its reader thread starves the
// main thread of the terminal mutex for seconds (P0-09a), so this runs only against the Release app.
// gate: release
const configuration = "Release";
assert.ok(existsSync(builtApp(repoRoot, configuration)), "build the Release app first: bun aberrant/scripts/dev.ts build --release");

const helperSource = String.raw`
import AppKit
import ApplicationServices
import CoreMedia
import ScreenCaptureKit

var timebase = mach_timebase_info_data_t()
mach_timebase_info(&timebase)
func nanos(_ ticks: UInt64) -> UInt64 { ticks * UInt64(timebase.numer) / UInt64(timebase.denom) }
let lock = NSLock()
func emit(_ line: String) { lock.lock(); print(line); fflush(stdout); lock.unlock() }

let pid = pid_t(CommandLine.arguments[1])!
let app = AXUIElementCreateApplication(pid)

func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
}

@_silgen_name("_AXUIElementGetWindow")
func axWindowNumber(_ element: AXUIElement, _ number: UnsafeMutablePointer<CGWindowID>) -> AXError

func axWindow(_ window: CGWindowID) -> AXUIElement? {
    (attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).first { candidate in
        var number: CGWindowID = 0
        return axWindowNumber(candidate, &number) == .success && number == window
    }
}

func focus(_ window: CGWindowID) -> Bool {
    guard let target = axWindow(window) else {
        FileHandle.standardError.write("focus \(window): no AX window has this number among \((attribute(app, kAXWindowsAttribute) as? [AXUIElement])?.count ?? -1) AX windows\n".data(using: .utf8)!)
        return false
    }
    let deadline = Date().addingTimeInterval(3)
    while Date() < deadline {
        _ = NSRunningApplication(processIdentifier: pid)?.activate(options: [])
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(target, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(target, kAXMainAttribute as CFString, kCFBooleanTrue)
        if attribute(app, kAXFrontmostAttribute) as? Bool == true,
           let focused = attribute(app, kAXFocusedWindowAttribute), CFEqual(focused, target) { return true }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
    let front = attribute(app, kAXFrontmostAttribute) as? Bool ?? false
    FileHandle.standardError.write("focus \(window): app frontmost \(front), focused window matches \(attribute(app, kAXFocusedWindowAttribute).map { CFEqual($0, target) } ?? false)\n".data(using: .utf8)!)
    return false
}

func post(_ key: CGKeyCode, _ flags: UInt64) {
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)!
        event.flags = CGEventFlags(rawValue: flags)
        event.postToPid(pid)
    }
}

final class Sink: NSObject, SCStreamOutput {
    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let info = attachments.first, let status = info[.status] as? Int, SCFrameStatus(rawValue: status) == .complete,
              let display = info[.displayTime] as? UInt64, let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels), row = CVPixelBufferGetBytesPerRow(pixels)
        let base = CVPixelBufferGetBaseAddress(pixels)!.assumingMemoryBound(to: UInt8.self)
        var cyan = 0, magenta = 0, total = 0
        for y in stride(from: 0, to: height, by: 4) {
            for x in stride(from: 0, to: width, by: 4) {
                let pixel = base + y * row + x * 4
                let (b, g, r) = (pixel[0], pixel[1], pixel[2])
                total += 1
                // Ghostty lightens the cyan background to about (135, 250, 253), so markers are told apart by the missing channel.
                if g > 170, b > 170, Int(r) + 80 < Int(g) { cyan += 1 } else if r > 170, b > 170, Int(g) + 80 < Int(r) { magenta += 1 }
            }
        }
        emit("F \(nanos(display)) \(cyan) \(magenta) \(total)")
    }
}

let sink = Sink()
var stream: SCStream?

func wait(_ work: @escaping @Sendable () async throws -> Void) -> Bool {
    let done = DispatchSemaphore(value: 0)
    var failure: Error?
    Task { do { try await work() } catch { failure = error }; done.signal() }
    done.wait()
    if let failure { FileHandle.standardError.write("\(failure)\n".data(using: .utf8)!) }
    return failure == nil
}

func start(_ window: CGWindowID, hiding other: CGWindowID) -> Bool {
    wait {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let target = content.windows.first(where: { $0.windowID == window }),
              let owner = content.applications.first(where: { $0.processID == pid }),
              let display = content.displays.first(where: { $0.frame.contains(CGPoint(x: target.frame.midX, y: target.frame.midY)) })
        else { throw CocoaError(.fileNoSuchFile) }
        // Each native tab is its own window, so the capture is the app's pixels inside the key window's frame, without the
        // other path's window, which would show through wherever the two frames differ.
        let config = SCStreamConfiguration()
        config.sourceRect = target.frame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        config.width = Int(target.frame.width)
        config.height = Int(target.frame.height)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 120)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false
        config.queueDepth = 6
        let started = SCStream(filter: SCContentFilter(display: display, including: [owner], exceptingWindows: content.windows.filter { $0.windowID == other }), configuration: config, delegate: nil)
        try started.addStreamOutput(sink, type: .screen, sampleHandlerQueue: DispatchQueue(label: "frames"))
        try await started.startCapture()
        stream = started
    }
}

emit("FRONT \(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0)")
Thread.detachNewThread {
    while let line = readLine() {
        let words = line.split(separator: " ").map(String.init)
        switch words.first {
        case "WINDOWS":
            // Accessibility lists only the selected tab of a native tab group; the window server also lists helper windows.
            let numbers = (attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).compactMap { window -> CGWindowID? in
                var number: CGWindowID = 0
                return axWindowNumber(window, &number) == .success ? number : nil
            }
            emit("W " + numbers.map(String.init).joined(separator: " "))
        case "FOCUS": emit("FOCUSED \(focus(CGWindowID(words[1])!))")
        case "START": emit("STARTED \(start(CGWindowID(words[1])!, hiding: CGWindowID(words[2])!))")
        case "STOP":
            let current = stream
            stream = nil
            emit("STOPPED \(wait { try await current?.stopCapture() })")
        case "MARK": emit("M \(words[1]) \(nanos(mach_absolute_time()))")
        case "KEY":
            emit("M \(words[1]) \(nanos(mach_absolute_time()))")
            post(CGKeyCode(words[2])!, UInt64(words[3])!)
        case "RESTORE":
            AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid_t(words[1])!), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            emit("RESTORED")
        default: exit(0)
        }
    }
    exit(0)
}
dispatchMain()
`;

function compileHelper() {
  const hash = createHash("sha256").update(helperSource).digest("hex").slice(0, 12);
  const binary = join(out, `frames-${hash}`);
  if (existsSync(binary)) return binary;
  const source = join(out, `frames-${hash}.swift`);
  writeFileSync(source, helperSource);
  const built = Bun.spawnSync(["/usr/bin/xcrun", "swiftc", "-O", "-o", binary, source], { env: toolEnv });
  assert.equal(built.exitCode, 0, built.stderr.toString());
  return binary;
}

/** The helper's stdout as lines; replies are read in order, frames go to whichever capture is open. */
function startHelper(pid: number) {
  const child = Bun.spawn([compileHelper(), String(pid)], { stdin: "pipe", stdout: "pipe", stderr: "inherit", env: toolEnv });
  const replies: string[] = [];
  let frames: Frame[] | undefined;
  const marks = new Map<string, number>();
  (async () => {
    let pending = "";
    for await (const chunk of child.stdout.pipeThrough(new TextDecoderStream())) {
      pending += chunk;
      const lines = pending.split("\n");
      pending = lines.pop()!;
      for (const line of lines) {
        const words = line.split(" ");
        if (words[0] === "F") {
          frames?.push({ at: Number(words[1]), cyan: Number(words[2]), magenta: Number(words[3]), total: Number(words[4]) });
        } else if (words[0] === "M") {
          marks.set(words[1], Number(words[2]));
        } else {
          replies.push(line);
        }
      }
    }
  })();
  async function reply(prefix: string, timeoutMs = 10_000) {
    const deadline = Date.now() + timeoutMs;
    for (;;) {
      const index = replies.findIndex(line => line.startsWith(prefix));
      if (index >= 0) return replies.splice(index, 1)[0].slice(prefix.length).trim();
      assert.ok(Date.now() < deadline, `frame helper did not answer ${prefix}`);
      assert.equal(child.exitCode, null, "frame helper exited");
      await Bun.sleep(5);
    }
  }
  const send = (line: string) => { child.stdin.write(line + "\n"); child.stdin.flush(); };
  async function mark(label: string) {
    send(`MARK ${label}`);
    while (!marks.has(label)) await Bun.sleep(1);
    return marks.get(label)!;
  }
  return {
    child, reply, send, mark, marks,
    async capture() {
      frames = [];
      return frames;
    },
    endCapture() { frames = undefined; },
  };
}

const flags = { shift: 1 << 17, control: 1 << 18, option: 1 << 19 };
const chord = flags.control | flags.option | flags.shift;
const keys = { t: 17, one: 18, two: 19 };

function ancestors(pid: number) {
  const parents = new Map(Bun.spawnSync(["/bin/ps", "-A", "-o", "pid=,ppid="]).stdout.toString().trim().split("\n")
    .map(row => row.trim().split(/\s+/).map(Number) as [number, number]));
  const chain: number[] = [];
  for (let at = parents.get(pid); at && at > 1; at = parents.get(at)) chain.push(at);
  return chain;
}

const cpuSeconds = (pid: number) => {
  const [minutes, seconds] = Bun.spawnSync(["/bin/ps", "-o", "time=", "-p", String(pid)]).stdout.toString().trim().split(":");
  return Number(minutes) * 60 + Number(seconds);
};

/** The app process's CPU over `ms`, in percent of one logical core. */
async function appCpu(pid: number, ms: number) {
  const [cpu, at] = [cpuSeconds(pid), performance.now()];
  await Bun.sleep(ms);
  return (cpuSeconds(pid) - cpu) / ((performance.now() - at) / 1000) * 100;
}

const percentile =(values: number[], p: number) => [...values].sort((x, y) => x - y)[Math.ceil(values.length * p) - 1];
const median = (values: number[]) => percentile(values, 0.5);
const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail}\n`);

function classify(frame: Frame, to: Marker) {
  const threshold = frame.total * markerShare;
  const dest = (to === "cyan" ? frame.cyan : frame.magenta) >= threshold;
  const outgoing = (to === "cyan" ? frame.magenta : frame.cyan) >= threshold;
  if (dest && outgoing) return "both";
  if (dest) return "destination";
  if (outgoing) return "stale";
  return "blank";
}

type Tally = { switches: number; reached: number; blank: number; stale: number; staleAfterDestination: number; both: number;
  rates: number[] };

function analyze(tally: Tally, frames: Frame[], switches: Switch[], dwellStart: number) {
  const dwell = frames.filter(frame => frame.at >= dwellStart && frame.at < switches[0].entry);
  tally.rates.push(dwell.length / ((switches[0].entry - dwellStart) / 1e9));
  switches.forEach((entry, index) => {
    const end = switches[index + 1]?.entry ?? entry.entry + dwellMs * 1e6;
    let reached = false;
    for (const frame of frames.filter(frame => frame.at >= entry.entry && frame.at < end)) {
      const kind = classify(frame, entry.to);
      if (kind === "destination") reached = true;
      if (kind === "stale") { tally.stale++; if (reached) tally.staleAfterDestination++; }
      if (kind === "blank") tally.blank++;
      if (kind === "both") tally.both++;
    }
    tally.switches++;
    if (reached) tally.reached++;
  });
}

const reportTally = (name: string, tally: Tally) =>
  `${name}: ${tally.switches} switches, ${tally.reached} reached a destination frame, ${tally.blank} blank, ` +
  `${tally.stale} stale from switch entry (${tally.staleAfterDestination} after the first destination frame), ` +
  `${tally.both} with both markers, busy-dwell capture rate median ${median(tally.rates).toFixed(1)} fps ` +
  `(${Math.min(...tally.rates).toFixed(1)} to ${Math.max(...tally.rates).toFixed(1)})`;

await withInstance({ configuration }, async instance => {
  const roles = join(instance.home, "roles");
  await mkdir(roles, { mode: 0o700 });
  const next = join(instance.home, "next-role");
  const script = join(instance.home, "role.sh");
  await writeFile(script, [
    `if mv ${next} ${roles}/$$ 2>/dev/null; then`,
    `  read -r role < ${roles}/$$`,
    `  case $role in`,
    String.raw`    quiet) printf '\033[?25l\033[48;2;0;255;255m\033[2J\033[H'; exec /bin/sleep 86400;;`,
    String.raw`    busy) printf '\033[?25l\033[48;2;255;0;255m\033[2J'; exec /usr/bin/yes "$(printf '\033[48;2;255;0;255m%200s' '')";;`,
    `  esac`,
    `fi`,
  ].join("\n") + "\n");
  const input = join(instance.home, "surface-input");
  await writeFile(input, ` unset HISTFILE; . ${script}\n`);
  await appendFile(join(instance.home, "config/config"), [
    `input = path:${input}`,
    "keybind = ctrl+alt+shift+t=new_tab",
    "keybind = ctrl+alt+shift+digit_1=goto_tab:1",
    "keybind = ctrl+alt+shift+digit_2=goto_tab:2",
  ].join("\n") + "\n");
  process.kill(instance.pid, "SIGUSR2");
  await Bun.sleep(1_000);

  async function surfaceTakes(role: "quiet" | "busy", create: () => Promise<unknown>) {
    const before = readdirSync(roles).length;
    await writeFile(next, role + "\n");
    await create();
    const deadline = Date.now() + 15_000;
    while (readdirSync(roles).length === before) {
      assert.ok(Date.now() < deadline, `a new surface's shell took the ${role} role`);
      await Bun.sleep(50);
    }
  }

  const helper = startHelper(instance.pid);
  const previousFront = Number(await helper.reply("FRONT"));
  try {
    await instance.withControl(async ({ call }) => {
      const perform = async (action: string, target = "") =>
        await call("debug.perform", { action, target }, { client: "p1-accept-frames", key: randomUUID() }) as State;
      async function shown(tab: string) {
        const deadline = Date.now() + 2_000;
        for (;;) {
          const state = await perform("state");
          if (state.active === tab && state.tabs[tab].surfaces.some(surface => surface.id === state.firstResponder)) return state;
          assert.ok(Date.now() < deadline, `focus reached ${tab.slice(0, 8)}: ${JSON.stringify(state)}`);
          await Bun.sleep(10);
        }
      }

      const [quiet, busy] = [randomUUID(), randomUUID()].map(id => id.toUpperCase());
      await surfaceTakes("quiet", () => perform("create-terminal", quiet));
      await surfaceTakes("busy", () => perform("create-terminal", busy));
      const workspaceWindow = (await perform("show", quiet)).windowNumber;
      await perform("show", busy);

      await surfaceTakes("quiet", () => perform("stock-window"));
      /** The on-screen window of the native tab group, whose number follows the selected tab. A busy app can miss an AX read. */
      async function nativeWindow() {
        for (const deadline = Date.now() + 5_000; ; await Bun.sleep(50)) {
          helper.send("WINDOWS");
          const found = (await helper.reply("W")).split(" ").map(Number).find(n => n > 0 && n !== workspaceWindow);
          if (found) return found;
          assert.ok(Date.now() < deadline, "the native tab group has a window on screen");
        }
      }
      const stockWindow = await nativeWindow();
      helper.send(`FOCUS ${stockWindow}`);
      assert.equal(await helper.reply("FOCUSED"), "true", "the stock window became key");
      await surfaceTakes("busy", async () => helper.send(`KEY newtab ${keys.t} ${chord}`));
      pass("setup", `workspace window ${workspaceWindow} and stock window ${stockWindow}, each with a cyan quiet tab and a magenta tab running yes`);

      const tallies: Record<Path, Tally> = {
        workspace: { switches: 0, reached: 0, blank: 0, stale: 0, staleAfterDestination: 0, both: 0, rates: [] },
        native: { switches: 0, reached: 0, blank: 0, stale: 0, staleAfterDestination: 0, both: 0, rates: [] },
      };
      const perRound: Record<Path, { blank: number; stale: number }[]> = { workspace: [], native: [] };
      const latency: Record<Marker, number[]> = { cyan: [], magenta: [] };
      const log: string[] = [];

      async function round(path: Path, index: number) {
        const window = path === "workspace" ? workspaceWindow : await nativeWindow();
        helper.send(`FOCUS ${window}`);
        assert.equal(await helper.reply("FOCUSED"), "true", `the ${path} window became key`);
        if (path === "workspace") await shown((await perform("show", busy)).active!);
        else helper.send(`KEY ${path}-${index}-prep ${keys.two} ${chord}`);
        await Bun.sleep(300);
        const frames = await helper.capture();
        helper.send(`START ${window} ${path === "workspace" ? await nativeWindow() : workspaceWindow}`);
        assert.equal(await helper.reply("STARTED"), "true", `capture started on the ${path} window`);
        const dwellStart = await helper.mark(`${path}-${index}-dwell`);
        await Bun.sleep(1_000);
        const switches: Switch[] = [];
        for (let step = 0; step < switchesPerRound; step++) {
          const to: Marker = step % 2 === 0 ? "cyan" : "magenta";
          const label = `${path}-${index}-${step}`;
          let entry: number;
          let ms: number | undefined;
          const started = performance.now();
          if (path === "workspace") {
            const tab = to === "cyan" ? quiet : busy;
            entry = await helper.mark(label);
            ms = (await perform("show", tab)).showMs!;
            await shown(tab);
            latency[to === "cyan" ? "magenta" : "cyan"].push(ms);
          } else {
            helper.send(`KEY ${label} ${to === "cyan" ? keys.one : keys.two} ${chord}`);
            while (!helper.marks.has(label)) await Bun.sleep(1);
            entry = helper.marks.get(label)!;
          }
          switches.push({ path, to, entry, ms });
          await Bun.sleep(Math.max(0, dwellMs - (performance.now() - started)));
        }
        await Bun.sleep(dwellMs);
        helper.send("STOP");
        await helper.reply("STOPPED");
        helper.endCapture();
        const before = { blank: tallies[path].blank, stale: tallies[path].stale };
        analyze(tallies[path], frames, switches, dwellStart);
        perRound[path][index] = { blank: tallies[path].blank - before.blank, stale: tallies[path].stale - before.stale };
        for (const frame of frames) log.push(`${path}\t${index}\t${frame.at}\t${frame.cyan}\t${frame.magenta}\t${frame.total}`);
        for (const entry of switches) log.push(`${path}\t${index}\tswitch\t${entry.entry}\t${entry.to}\t${entry.ms ?? ""}`);
      }

      for (let index = 0; index < rounds; index++) {
        const order: Path[] = index % 2 === 0 ? ["workspace", "native"] : ["native", "workspace"];
        for (const path of order) await round(path, index);
      }
      writeFileSync(join(out, "frames.tsv"), log.join("\n") + "\n");

      const [workspace, native] = [tallies.workspace, tallies.native];
      process.stdout.write(reportTally("workspace tabs", workspace) + "\n" + reportTally("native tabs", native) + "\n");
      for (let index = 0; index < rounds; index++) {
        const [w, n] = [perRound.workspace[index], perRound.native[index]];
        process.stdout.write(`round ${index}: workspace ${w.blank} blank ${w.stale} stale, native ${n.blank} blank ${n.stale} stale\n`);
      }
      const all = [...latency.cyan, ...latency.magenta];
      const p95 = percentile(all, 0.95);
      process.stdout.write(`switch with yes running, Release, ${all.length} switches: median ${median(all).toFixed(2)} ms, away from the busy tab median ` +
        `${median(latency.magenta).toFixed(2)} ms p95 ${percentile(latency.magenta, 0.95).toFixed(2)} ms, to the busy tab median ` +
        `${median(latency.cyan).toFixed(2)} ms p95 ${percentile(latency.cyan, 0.95).toFixed(2)} ms\n`);
      assert.equal(native.reached, native.switches, "every native switch showed its destination, so the control is valid");
      assert.equal(workspace.reached, workspace.switches, "every workspace switch showed its destination");
      // Acceptance is "no worse than native tabs in the same capture" (user, 27 Nov), in total.
      assert.ok(workspace.blank <= native.blank, `workspace blank frames ${workspace.blank} are no more than native ${native.blank}`);
      assert.ok(workspace.stale <= native.stale, `workspace stale frames ${workspace.stale} are no more than native ${native.stale}`);
      pass("frames", `Release build, key windows, yes running: workspace ${workspace.blank} blank and ${workspace.stale} stale vs native ` +
        `${native.blank} blank and ${native.stale} stale over ${workspace.switches} + ${native.switches} switches`);

      assert.ok(p95 <= 50, `tab switch with yes running p95 ${p95.toFixed(2)} ms is at most 50 ms`);
      pass("yes switch budget", `p95 ${p95.toFixed(2)} ms, median ${median(all).toFixed(2)} ms (budget 50 ms, Release)`);

      // Both busy tabs go hidden; stopping one `yes` at a time leaves the other as the app's only output load.
      await shown((await perform("show", quiet)).active!);
      helper.send(`FOCUS ${stockWindow}`);
      await helper.reply("FOCUSED");
      helper.send(`KEY hide-native ${keys.one} ${chord}`);
      const workspaceYes = (await perform("state")).tabs[busy].surfaces[0].pid;
      const yesPids = Bun.spawnSync(["/usr/bin/pgrep", "-x", "yes"]).stdout.toString().trim().split("\n").map(Number)
        .filter(yes => ancestors(yes).includes(instance.pid));
      const nativeYes = yesPids.find(yes => yes !== workspaceYes);
      assert.ok(workspaceYes && yesPids.includes(workspaceYes) && nativeYes, `one yes per busy tab: ${yesPids}, workspace ${workspaceYes}`);
      const cpu: Record<Path, number[]> = { workspace: [], native: [] };
      try {
        for (let sample = 0; sample < 6; sample++) {
          const path: Path = sample % 2 === 0 ? "workspace" : "native";
          process.kill(path === "workspace" ? nativeYes : workspaceYes, "SIGSTOP");
          process.kill(path === "workspace" ? workspaceYes : nativeYes, "SIGCONT");
          await Bun.sleep(1_000);
          cpu[path].push(await appCpu(instance.pid, 3_000));
        }
      } finally {
        for (const yes of [workspaceYes, nativeYes]) process.kill(yes, "SIGCONT");
      }
      const [hiddenWorkspace, hiddenNative] = [median(cpu.workspace), median(cpu.native)];
      process.stdout.write(`hidden busy tab, app CPU over 3 s, Release: workspace ${cpu.workspace.map(c => c.toFixed(0))}%, ` +
        `native ${cpu.native.map(c => c.toFixed(0))}%\n`);
      assert.ok(hiddenWorkspace <= hiddenNative * 1.1,
        `hidden workspace tab CPU ${hiddenWorkspace.toFixed(0)}% is at parity with a hidden native tab ${hiddenNative.toFixed(0)}% (10% margin)`);
      pass("hidden tab CPU", `median ${hiddenWorkspace.toFixed(0)}% workspace vs ${hiddenNative.toFixed(0)}% native, one logical core is 100%`);
      process.stdout.write("UNMEASURED hidden renderer frames: debug.counters has no frames-drawn counter (P1-09a gap)\n");
    });
  } finally {
    if (previousFront > 0) {
      helper.send(`RESTORE ${previousFront}`);
      await helper.reply("RESTORED").catch(() => {});
    }
    helper.child.kill();
  }
});

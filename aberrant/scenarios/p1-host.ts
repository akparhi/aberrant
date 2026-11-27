// ui: focus
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { mkdirSync, mkdtempSync, rmSync } from "node:fs";
import { join } from "node:path";
import { repoRoot, toolEnv } from "../scripts/env";
import { withInstance } from "../scripts/harness";
import { holdUiLock } from "../scripts/ui-lock";

type Surface = { id: string; visible: boolean; pid: number };
type TabState = { kind: "terminal" | "content"; focus: string | null; surfaces: Surface[] };
type State = {
  active: string | null;
  tabs: Record<string, TabState>;
  tree: string[];
  firstResponder: string | null;
  focusedSurface: string | null;
  windowVisible: boolean;
  windowNumber: number;
  canUndo: boolean;
  canRedo: boolean;
  undoTimeoutMs: number;
  showMs: number | null;
};

// Step 10 covers the screen and moves focus between apps, so the run holds the UI lock.
await holdUiLock();

const captures = join(repoRoot, ".tmp/verify/p1-09a");
mkdirSync(captures, { recursive: true });

const brightPixels = String.raw`
import AppKit
let image = NSImage(contentsOfFile: CommandLine.arguments[1])!
let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
let (left, top, width, height) = (Int(CommandLine.arguments[2])!, Int(CommandLine.arguments[3])!, Int(CommandLine.arguments[4])!, Int(CommandLine.arguments[5])!)
var count = 0
for y in stride(from: top, to: min(top + height, rep.pixelsHigh), by: 2) {
    for x in stride(from: left, to: min(left + width, rep.pixelsWide), by: 2) {
        guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
        if color.redComponent + color.greenComponent + color.blueComponent > 1.8 { count += 1 }
    }
}
print(count)
`;

/**
 * Sets the stage for step 10 whatever the user has on screen. `cover` puts an opaque window over every screen, which
 * occludes the app's window. `reveal` activates the app (bringing its Space forward), removes the cover and takes
 * activation back, which leaves the app's window visible but not key. `restore` reactivates the given pid.
 */
const stageSource = String.raw`
import AppKit
import ApplicationServices
func activate(_ pid: pid_t) -> Bool {
    guard let running = NSRunningApplication(processIdentifier: pid) else { return false }
    for _ in 0..<100 where !running.isActive {
        _ = running.activate(options: [])
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
    return running.isActive
}
NSApplication.shared.setActivationPolicy(.accessory)
let covers = NSScreen.screens.map { screen in
    let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.backgroundColor = .black
    window.level = .floating
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    return window
}
while let line = readLine() {
    let words = line.split(separator: " ").map(String.init)
    var ok = true
    switch words.first {
    case "cover": covers.forEach { $0.orderFrontRegardless() }
    case "reveal":
        ok = activate(pid_t(words[1])!)
        covers.forEach { $0.orderOut(nil) }
        ok = ok && activate(getpid())
    case "restore": ok = activate(pid_t(words[1])!)
    default: ok = false
    }
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    print(ok ? "ok" : "failed " + line)
    fflush(stdout)
}
`;

async function startStage() {
  const scratch = mkdtempSync("/tmp/rsn-host-stage-");
  const binary = join(scratch, "stage");
  await Bun.write(`${binary}.swift`, stageSource);
  const build = Bun.spawnSync(["/usr/bin/xcrun", "swiftc", "-O", "-o", binary, `${binary}.swift`], { env: toolEnv });
  if (!build.success) throw new Error(`Stage build failed\n${build.stderr}`);
  const front = Bun.spawnSync(["/usr/bin/lsappinfo", "info", "-only", "pid", Bun.spawnSync(["/usr/bin/lsappinfo", "front"]).stdout.toString().trim()]);
  const returnTo = front.stdout.toString().match(/\bpid\s*=\s*(\d+)/)?.[1];
  const stage = Bun.spawn([binary], { stdin: "pipe", stdout: "pipe", stderr: "inherit" });
  // One short reply line per command, and one command in flight at a time.
  const replies = stage.stdout.pipeThrough(new TextDecoderStream()).getReader();
  const send = async (command: string) => {
    stage.stdin.write(`${command}\n`);
    stage.stdin.flush();
    assert.equal((await replies.read()).value?.trim(), "ok", `stage ${command}`);
  };
  return {
    send,
    async close() {
      try {
        if (returnTo) await send(`restore ${returnTo}`);
      } finally {
        stage.kill();
        rmSync(scratch, { recursive: true, force: true });
      }
    },
  };
}

type SurfaceFrame = { x: number; y: number; width: number; height: number; scale: number };

/** Captures the window, even when covered, and counts bright pixels inside the terminal surface, clear of the chrome. */
function captureBright(windowNumber: number, name: string, frame: SurfaceFrame) {
  const file = join(captures, `${name}.png`);
  const shot = Bun.spawnSync(["/usr/sbin/screencapture", "-x", "-o", "-l", String(windowNumber), file]);
  assert.equal(shot.exitCode, 0, shot.stderr.toString());
  const region = [frame.x, frame.y, frame.width, frame.height].map(points => String(Math.round(points * frame.scale)));
  const count = Bun.spawnSync(["/usr/bin/swift", "-e", brightPixels, file, ...region], { env: toolEnv });
  assert.equal(count.exitCode, 0, count.stderr.toString());
  return Number(count.stdout.toString().trim());
}

const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail}\n`);
const ids = (tab: TabState) => tab.surfaces.map(surface => surface.id);
const short = (id: string | null) => id?.slice(0, 8) ?? "none";

function alive(pid: number) {
  try {
    process.kill(pid, 0);
    return true;
  } catch {
    return false;
  }
}

function childPids(parent: number) {
  const result = Bun.spawnSync(["/usr/bin/pgrep", "-P", String(parent)]);
  return result.stdout.toString().trim().split("\n").filter(Boolean).map(Number).sort((x, y) => x - y);
}

/** The process on the surface's pty that the app's login child started; the foreground pid can be a short-lived command. */
function shellOf(foreground: number, logins: number[]) {
  const tty = Bun.spawnSync(["/bin/ps", "-o", "tty=", "-p", String(foreground)]).stdout.toString().trim();
  if (!tty || tty === "??") return 0;
  const rows = Bun.spawnSync(["/bin/ps", "-t", tty, "-o", "pid=,ppid="]).stdout.toString().trim().split("\n");
  const shell = rows.map(row => row.trim().split(/\s+/).map(Number)).find(([, ppid]) => logins.includes(ppid));
  return shell?.[0] ?? 0;
}

function median(values: number[]) {
  const sorted = [...values].sort((x, y) => x - y);
  return sorted[Math.floor(sorted.length / 2)];
}

await withInstance({}, async instance => {
  await instance.withControl(async ({ call }) => {
    const perform = async (action: string, target = "") => await call("debug.perform", { action, target }, { client: "p1-host", key: randomUUID() }) as State;
    const state = () => perform("state");
    async function until(what: string, predicate: (state: State) => boolean, timeoutMs = 1_000) {
      const deadline = Date.now() + timeoutMs;
      for (;;) {
        const current = await state();
        if (predicate(current)) return current;
        if (Date.now() > deadline) throw new Error(`Timed out waiting for ${what}: ${JSON.stringify(current)}`);
        await Bun.sleep(20);
      }
    }
    async function show(tab: string) {
      const shown = await perform("show", tab);
      assert.equal(shown.active, tab);
      if (shown.tabs[tab].kind === "terminal") {
        return await until(`focus in ${short(tab)}`, current =>
          ids(current.tabs[tab]).includes(current.firstResponder ?? "") && current.focusedSurface === current.firstResponder);
      }
      return shown;
    }
    const shells = (tab: TabState) => tab.surfaces.map(surface => shellOf(surface.pid, childPids(instance.pid)));
    const shellsReady = (tab: string) => (current: State) => shells(current.tabs[tab]).every(pid => pid > 0);

    const [a, b, c] = [randomUUID(), randomUUID(), randomUUID()].map(id => id.toUpperCase());
    await perform("create-terminal", a);
    await perform("create-terminal", b);
    await perform("create-content", c);
    await perform("create-terminal", a);
    const snapshot = await call("debug.snapshot") as { materializedTabs: string[] };
    assert.deepEqual(snapshot.materializedTabs, [a, b, c].sort());
    let current = await state();
    assert.equal(current.active, null);
    assert.deepEqual(current.tree, []);
    assert.equal(ids(current.tabs[a]).length, 1);
    pass("1 create", `materializedTabs lists A, B and content C; a second create of A kept its one surface`);

    await until("shells in A and B", current => shellsReady(a)(current) && shellsReady(b)(current), 10_000);
    const before = await state();
    const logins = childPids(instance.pid);
    await show(a);
    await show(b);
    current = await show(a);
    const kept = [...shells(before.tabs[a]), ...shells(before.tabs[b])];
    assert.deepEqual([...shells(current.tabs[a]), ...shells(current.tabs[b])], kept);
    assert.deepEqual(childPids(instance.pid), logins);
    pass("2 shells survive", `A→B→A kept shells ${kept} and app children ${logins}`);

    assert.deepEqual(current.tree, ids(current.tabs[a]));
    assert.ok(current.tabs[b].surfaces.every(surface => !surface.visible));
    assert.ok(current.tabs[a].surfaces.every(surface => surface.visible === current.windowVisible));
    assert.ok(ids(current.tabs[a]).includes(current.firstResponder ?? ""));
    pass("3 show A", `tree = A, B not visible, A visible=${current.windowVisible} (window occlusion visible=${current.windowVisible}), first responder ${short(current.firstResponder)} is A's`);

    current = await show(c);
    assert.equal(current.active, c);
    assert.deepEqual(current.tree, []);
    assert.equal(current.firstResponder, null);
    assert.ok([...current.tabs[a].surfaces, ...current.tabs[b].surfaces].every(surface => !surface.visible));
    pass("4 content tab", "tree empty, no terminal is first responder, every terminal surface not visible");

    const original = (await show(a)).tabs[a].surfaces[0].id;
    current = await perform("split-right");
    assert.equal(ids(current.tabs[a]).length, 2);
    const split = ids(current.tabs[a]).find(id => id !== original)!;
    await until("shell in A's split", shellsReady(a), 10_000);
    current = await show(b);
    const beforeUndo = [ids(current.tabs[a]), ids(current.tabs[b])];
    assert.equal(current.canUndo, false);
    current = await perform("undo");
    assert.deepEqual([ids(current.tabs[a]), ids(current.tabs[b])], beforeUndo);
    current = await show(a);
    assert.equal(current.canUndo, true);
    current = await perform("undo");
    assert.deepEqual(ids(current.tabs[a]), [original]);
    assert.deepEqual(current.tree, [original]);
    assert.equal(current.canRedo, true);
    current = await perform("redo");
    assert.deepEqual(new Set(ids(current.tabs[a])), new Set([original, split]));
    assert.deepEqual(ids(current.tabs[b]), beforeUndo[1]);
    pass("5 cross-tab undo", "undo in B changed neither tab; in A undo removed the split and redo restored the same surface");

    await until("focus on A's second split", current => current.firstResponder === split);
    await show(b);
    await show(a);
    current = await until("focus back on A's second split", current => current.firstResponder === split);
    await Bun.sleep(300);
    current = await state();
    assert.equal(current.firstResponder, split);
    pass("6 focus restore", `after A→B→A the first responder is A's second split ${short(split)} and still is 300 ms later`);

    const latencies: number[] = [];
    for (let index = 0; index < 20; index++) {
      const shown = await perform("show", index % 2 === 0 ? b : a);
      latencies.push(shown.showMs!);
    }
    current = await until("focus on A's split after the latency run", current => current.firstResponder === split);
    const sorted = [...latencies].sort((x, y) => x - y);
    pass("9 show latency", `Debug, ${latencies.length} switches: median ${median(latencies).toFixed(2)} ms, p95 ${sorted[Math.ceil(sorted.length * 0.95) - 1].toFixed(2)} ms, max ${sorted.at(-1)!.toFixed(2)} ms`);

    current = await until("shells in A", shellsReady(a), 10_000);
    const closing = shells(current.tabs[a])[ids(current.tabs[a]).indexOf(split)];
    current = await perform("close-focused-split");
    assert.deepEqual(ids(current.tabs[a]), [original]);
    assert.equal(current.canUndo, true);
    assert.ok(alive(closing), "closed split keeps its shell while undo can bring it back");
    await Bun.sleep(current.undoTimeoutMs + 1_000);
    current = await until("closed split's shell to exit", current => !current.canUndo && !alive(closing), 5_000);
    assert.deepEqual(ids(current.tabs[a]), [original]);
    pass("7 undo expiry", `after undo-timeout ${current.undoTimeoutMs} ms canUndo=false, A has 1 surface, closed shell ${closing} exited`);

    current = await until("shells in A and B", current => shellsReady(a)(current) && shellsReady(b)(current), 10_000);
    const bShells = shells(current.tabs[b]);
    const aShells = shells(current.tabs[a]);
    current = await perform("discard", b);
    assert.equal(current.tabs[b], undefined);
    assert.equal(current.active, a);
    current = await perform("discard", a);
    assert.equal(current.tabs[a], undefined);
    assert.equal(current.active, null);
    assert.deepEqual(current.tree, []);
    await until("discarded shells to exit", () => [...bShells, ...aShells].every(pid => !alive(pid)), 5_000);
    const remaining = await call("debug.snapshot") as { materializedTabs: string[] };
    assert.deepEqual(remaining.materializedTabs, [c]);
    pass("8 discard", `hidden B and active A removed, shells ${bShells} and ${aShells} exited, only C remains`);

    const d = randomUUID().toUpperCase();
    await perform("create-terminal", d);
    current = await show(d);
    assert.deepEqual(current.tree, ids(current.tabs[d]));
    pass("8b after discard", `a new terminal tab ${short(d)} mounts in the rebuilt terminal view and takes focus`);

    const [e, f] = [randomUUID(), randomUUID()].map(id => id.toUpperCase());
    for (const tab of [e, f]) await perform("create-terminal", tab);
    const stage = await startStage();
    let occluded: number, visible: number, surface: SurfaceFrame;
    try {
      await stage.send("cover");
      current = await until("an occluded window", current => !current.windowVisible, 3_000);
      current = await show(e);
      assert.ok(current.tabs[e].surfaces.every(surface => !surface.visible));
      surface = ((await perform("config")) as unknown as { surface: SurfaceFrame }).surface;
      assert.ok(surface, "the shown tab has a focused surface frame");
      await Bun.sleep(500);
      occluded = captureBright(current.windowNumber, "occluded-show", surface);
      await stage.send(`reveal ${instance.pid}`);
      current = await until("a visible background window", current => current.windowVisible, 3_000);
      current = await until("E's surfaces marked visible", current => current.tabs[e].surfaces.every(surface => surface.visible), 3_000);
      current = await show(f);
      assert.ok(current.tabs[f].surfaces.every(surface => surface.visible), "the incoming tree is visible at once in a visible window");
      assert.ok(current.tabs[e].surfaces.every(surface => !surface.visible));
      await Bun.sleep(500);
      visible = captureBright(current.windowNumber, "visible-show", surface);
    } finally {
      await stage.close();
    }
    assert.ok(visible > 20 * Math.max(occluded, 1), `visible background swap drew text: ${visible} bright pixels vs ${occluded} occluded`);
    pass("10 background window", `occluded window: swapped-in tab stays occluded, ${occluded} bright pixels (blank); visible non-key window: swapped-in tab marked visible at once, ${visible} bright pixels`);

    process.stdout.write(`counters ${JSON.stringify(await call("debug.counters"))}\n`);
  });
});

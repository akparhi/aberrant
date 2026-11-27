// ui: focus
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { existsSync, statSync } from "node:fs";
import { mkdir, writeFile } from "node:fs/promises";
import { cpus } from "node:os";
import { join } from "node:path";
import { dlopen, ptr } from "bun:ffi";
import { repoRoot, toolEnv } from "../scripts/env";
import { builtApp } from "../scripts/launch";
import { withInstance, type HarnessInstance } from "../scripts/harness";

// P1 budgets that need no output load: idle tab and project switches, chrome overhead at 10 surfaces and launch to
// the first shell, each against a stock instance of the same Release build (ABERRANT_DISABLE=1). PLAN §4.3 rules.
// Both sides draw their terminals at the same pane size, stock's 10-tab pane, so the overhead is chrome, not pixels.

const surfaces = 10;
const runs = 5;
const switches = 40;
const settleMs = 8_000;
const overheadBudget = 20 * 2 ** 20;
const evidence = join(repoRoot, ".tmp/verify/p1-accept-budget-ui");
const mib = (bytes: number) => `${(bytes / 2 ** 20).toFixed(1)} MiB`;
const percentile = (values: number[], p: number) => [...values].sort((x, y) => x - y)[Math.ceil(values.length * p) - 1];
const median = (values: number[]) => percentile(values, 0.5);
const spread = (values: number[]) => Math.max(...values) - Math.min(...values);
// The budgets hold for the binary that ships, so this runs only against the Release app.
// gate: release
const configuration = "Release";
assert.ok(existsSync(builtApp(repoRoot, configuration)), "build the Release app first: bun aberrant/scripts/dev.ts build --release");
await mkdir(evidence, { recursive: true });
// Each budget reports before any fails, so one run measures all of them.
const misses: string[] = [];
function check(ok: boolean, name: string, detail: string) {
  process.stdout.write(`${ok ? "PASS" : "FAIL"} ${name}: ${detail}\n`);
  if (!ok) misses.push(name);
}
const op = () => ({ client: "p1-accept-budget", key: randomUUID() });
const loadAverage = () => Bun.spawnSync(["/usr/sbin/sysctl", "-n", "vm.loadavg"]).stdout.toString().replace(/[{}]/g, "").trim();
const nowMicros = () => (performance.timeOrigin + performance.now()) * 1000;
process.stdout.write(`load at start ${loadAverage()} on ${cpus().length} cores\n`);

const libproc = dlopen("/usr/lib/libproc.dylib", {
  proc_pidinfo: { args: ["i32", "i32", "u64", "ptr", "i32"], returns: "i32" },
});

/** Process start in microseconds since the epoch, from `proc_bsdinfo.pbi_start_tvsec` and `_tvusec`. */
function startMicros(pid: number) {
  const info = new BigUint64Array(17);
  const size = libproc.symbols.proc_pidinfo(pid, 3, 0n, ptr(info), info.byteLength);
  assert.equal(size, info.byteLength, `proc_pidinfo for ${pid}`);
  return Number(info[15]) * 1e6 + Number(info[16]);
}

function shells(appPid: number) {
  const rows = Bun.spawnSync(["/bin/ps", "-A", "-o", "pid=,ppid=,comm="]).stdout.toString().trim().split("\n")
    .map(row => row.trim().match(/^(\d+)\s+(\d+)\s+(.*)$/)!).map(([, pid, ppid, comm]) => ({ pid: Number(pid), ppid: Number(ppid), comm }));
  const under = new Set([appPid]);
  for (let grew = true; grew;) {
    grew = false;
    for (const row of rows) if (under.has(row.ppid) && !under.has(row.pid)) { under.add(row.pid); grew = true; }
  }
  return rows.filter(row => under.has(row.pid) && /(^|\/)-?zsh$/.test(row.comm)).map(row => row.pid);
}

async function untilShells(appPid: number, count: number, timeoutMs = 20_000) {
  const deadline = Date.now() + timeoutMs;
  for (;;) {
    const found = shells(appPid);
    if (found.length >= count) return found;
    if (Date.now() > deadline) return found;
    await Bun.sleep(100);
  }
}

function footprint(pid: number) {
  const report = Bun.spawnSync([process.execPath, join(repoRoot, "aberrant/scripts/footprint.ts"), "--pid", String(pid), "--samples", "3"]);
  const line = report.stdout.toString().match(/^Footprint ([\d.]+) MiB median of 3 \(spread ([\d.]+) MiB\), (\S+)/m);
  assert.ok(line, `footprint.ts --pid ${pid}: ${report.stderr.toString()}`);
  return { bytes: Number(line[1]) * 2 ** 20, spread: Number(line[2]) * 2 ** 20, status: line[3] };
}

/** The app process alone, by footprint category, and the pixel size of its terminal frame buffers. */
async function regions(pid: number, name: string) {
  const summary = Bun.spawnSync(["/usr/bin/footprint", "-f", "bytes", String(pid)]).stdout.toString();
  const verbose = Bun.spawnSync(["/usr/bin/footprint", "-v", "-f", "bytes", String(pid)]).stdout.toString();
  await writeFile(join(evidence, `${name}-categories.txt`), summary);
  const categories = new Map([...summary.matchAll(/^\s*(\d+) B\s+\d+ B\s+\d+ B\s+\d+\s+(.+)$/gm)]
    .map(([, dirty, category]) => [category.trim(), Number(dirty)]));
  const buffers = [...verbose.matchAll(/IOSurface SID: \S+\s+(\d+)x(\d+) \(\w+\)\s+'ghostty'/g)]
    .map(([, width, height]) => `${width}x${height}`).filter(size => size !== "1x1");
  return { categories, buffers: [...new Set(buffers)].join(" ") || "none", bufferCount: buffers.length };
}

// Stock tabs come from Cmd+T, which needs the app frontmost; the previous app gets focus back at once.
const newTabsSource = String.raw`
import AppKit
let pid = pid_t(CommandLine.arguments[1])!
let count = Int(CommandLine.arguments[2])!
let previous = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
// NSWorkspace caches the front app from notifications, so the app itself answers whether it is frontmost.
func isFront(_ target: pid_t) -> Bool {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(AXUIElementCreateApplication(target), kAXFrontmostAttribute as CFString, &value) == .success
        && value as? Bool == true
}
func front(_ target: pid_t) -> Bool {
    let deadline = Date().addingTimeInterval(5)
    while !isFront(target), Date() < deadline {
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(target), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
    return isFront(target)
}
guard front(pid) else { exit(2) }
for _ in 0..<count {
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: 17, keyDown: down)!
        event.flags = .maskCommand
        event.postToPid(pid)
    }
    Thread.sleep(forTimeInterval: 0.4)
}
if previous != 0 { _ = front(previous) }
`;

// Prints the first window's size and its terminal's size in points, after resizing the window when given a size.
// Setting an AX size neither activates the app nor moves focus.
const windowSource = String.raw`
import AppKit
func value<T>(_ element: AXUIElement, _ key: String) -> T? {
    var raw: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &raw) == .success else { return nil }
    return raw as? T
}
func size(_ element: AXUIElement) -> CGSize {
    guard let raw: AXValue = value(element, kAXSizeAttribute) else { return .zero }
    var size = CGSize.zero
    AXValueGetValue(raw, .cgSize, &size)
    return size
}
func pane(_ element: AXUIElement, _ depth: Int = 0) -> CGSize? {
    if (value(element, kAXRoleAttribute) as String?) == kAXTextAreaRole { return size(element) }
    guard depth < 30, let children: [AXUIElement] = value(element, kAXChildrenAttribute) else { return nil }
    return children.lazy.compactMap { pane($0, depth + 1) }.first
}
let app = AXUIElementCreateApplication(pid_t(CommandLine.arguments[1])!)
guard let window = (value(app, kAXWindowsAttribute) as [AXUIElement]?)?.first else { exit(2) }
if CommandLine.arguments.count == 4 {
    var target = CGSize(width: Double(CommandLine.arguments[2])!, height: Double(CommandLine.arguments[3])!)
    guard AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &target)!) == .success else { exit(3) }
}
let terminal = pane(window) ?? .zero
print(Int(size(window).width), Int(size(window).height), Int(terminal.width), Int(terminal.height))
`;
type Size = { width: number; height: number };
function window(pid: number, resize?: Size) {
  const result = Bun.spawnSync(["/usr/bin/swift", "-e", windowSource, String(pid), ...(resize ? [String(resize.width), String(resize.height)] : [])],
    { env: toolEnv, timeout: 60_000 });
  const sizes = result.stdout.toString().trim().split(" ").map(Number);
  assert.ok(result.exitCode === 0 && sizes.length === 4, `window sizes for ${pid}: ${result.stderr.toString()}`);
  return { window: { width: sizes[0], height: sizes[1] }, pane: { width: sizes[2], height: sizes[3] } };
}

type Run = { launchMs: number | undefined; launchDetail: string; bytes: number; spread: number; status: string } & Awaited<ReturnType<typeof regions>>;
let pane: Size | undefined;
const switchLines: string[] = [];

async function measureLaunch(instance: HarnessInstance) {
  const appStart = startMicros(instance.pid);
  const [first] = (await untilShells(instance.pid, 1, 3_000)).map(startMicros).sort((x, y) => x - y);
  return first === undefined ? undefined : (first - appStart) / 1000;
}

async function stockRun(index: number): Promise<Run> {
  let run: Run | undefined;
  Object.assign(toolEnv, { ABERRANT_DISABLE: "1" });
  try {
    await withInstance({ configuration }, async instance => {
      const launchMs = await measureLaunch(instance);
      const tabs = Bun.spawnSync(["/usr/bin/swift", "-e", newTabsSource, String(instance.pid), String(surfaces - 1)],
        { env: toolEnv, timeout: 60_000 });
      assert.equal(tabs.exitCode, 0, `stock tabs: ${tabs.stderr.toString()}`);
      const found = await untilShells(instance.pid, surfaces);
      assert.equal(found.length, surfaces, `the stock instance has ${surfaces} shells`);
      pane ??= window(instance.pid).pane;
      await Bun.sleep(settleMs);
      run = { launchMs, launchDetail: "", ...footprint(instance.pid), ...await regions(instance.pid, `stock-${index}`) };
    });
  } finally {
    delete (toolEnv as Record<string, string | undefined>).ABERRANT_DISABLE;
  }
  return run!;
}

async function aberrantRun(index: number, measureSwitches: boolean): Promise<Run> {
  let run: Run | undefined;
  // A returning user's projects exist before launch, so the app opens on the first project's empty-project screen.
  const prepare = async (home: string) => {
    for (const name of ["alpha", "beta"]) await mkdir(join(home, "projects", name), { recursive: true });
    await writeFile(join(home, "config/aberrant.json"),
      JSON.stringify({ projects: ["alpha", "beta"].map(name => ({ name, cwd: join(home, "projects", name), color: "blue" })) }));
  };
  await withInstance({ configuration, prepare }, async instance => {
    const appStart = startMicros(instance.pid);
    const socketReadyMs = (statSync(instance.socketPath).birthtimeMs * 1000 - appStart) / 1000;
    await instance.withControl(async ({ call }) => {
      const snapshot = async () => await call("debug.snapshot") as { selectedProject: string | null; projects: { id: string }[] };
      // The empty-project screen's Shell option sends the same command as workspace.tab.new.
      const fresh = await snapshot();
      const shown = fresh.selectedProject ?? fresh.projects[0]?.id;
      assert.ok(shown === "alpha" && fresh.projects.length === 2, `a fresh launch shows alpha of alpha and beta: ${JSON.stringify(fresh.projects)}`);
      const tabs: Record<string, string[]> = { alpha: [], beta: [] };
      const requested = nowMicros();
      tabs.alpha.push((await call("workspace.tab.new", { project_id: shown }, op()) as { tab_id: string }).tab_id.toUpperCase());
      const [first] = await untilShells(instance.pid, 1, 3_000);
      const shellMs = first === undefined ? undefined : (startMicros(first) - requested) / 1000;
      const launchMs = shellMs === undefined ? undefined : socketReadyMs + shellMs;
      const launchDetail = `${socketReadyMs.toFixed(0)} ms to the control socket + ${shellMs?.toFixed(0) ?? "no"} ms from the Shell request`;

      assert.ok(pane, "the stock run measured its pane first");
      const before = window(instance.pid);
      const target = { width: before.window.width + pane.width - before.pane.width, height: before.window.height + pane.height - before.pane.height };
      const after = window(instance.pid, target);
      assert.deepEqual(after.pane, pane, `the aberrant terminal pane matches stock's after resizing the window to ${target.width}x${target.height}`);

      for (let created = 1; created < surfaces; created++) {
        const project = created % 2 === 0 ? "alpha" : "beta";
        await call("workspace.project.select", { project_id: project }, op());
        tabs[project].push((await call("workspace.tab.new", { project_id: project }, op()) as { tab_id: string }).tab_id.toUpperCase());
      }
      const found = await untilShells(instance.pid, surfaces);
      assert.equal(found.length, surfaces, `the aberrant instance has ${surfaces} shells`);
      await Bun.sleep(settleMs);
      run = { launchMs, launchDetail, ...footprint(instance.pid), ...await regions(instance.pid, `aberrant-${index}`) };

      if (measureSwitches) {
        // Other agents share this machine; the switch budget is for an idle one, so wait for the load to drop.
        const idle = cpus().length / 2;
        for (const deadline = Date.now() + 180_000; Number(loadAverage().split(" ")[0]) > idle && Date.now() < deadline;) await Bun.sleep(5_000);
        const load = loadAverage();
        await call("workspace.project.select", { project_id: "alpha" }, op());
        const tabMs: number[] = [];
        for (let switched = 0; switched < switches; switched++) {
          const reply = await call("debug.perform", { action: "show", target: tabs.alpha[switched % 2] }, op()) as { showMs: number };
          tabMs.push(reply.showMs);
        }
        // A person switches projects a few times a second at most, so each switch starts on an idle main thread.
        const projectMs: number[] = [];
        for (let switched = 0; switched < switches; switched++) {
          await Bun.sleep(100);
          const reply = await call("debug.perform", { action: "select-project", target: switched % 2 === 0 ? "beta" : "alpha" }, op()) as { selectMs: number };
          projectMs.push(reply.selectMs);
        }
        const [tabP95, projectP95] = [percentile(tabMs, 0.95), percentile(projectMs, 0.95)];
        switchLines.push(`idle tab switch, main-thread show time, ${switches} switches, load ${load}: median ${median(tabMs).toFixed(2)} ms, p95 ${tabP95.toFixed(2)} ms`,
          `idle project switch, main-thread time through layout and display, ${switches} switches, load ${load}: ` +
          `median ${median(projectMs).toFixed(2)} ms, p95 ${projectP95.toFixed(2)} ms, max ${Math.max(...projectMs).toFixed(2)} ms`);
        check(tabP95 <= 16, "idle tab switch", `p95 ${tabP95.toFixed(2)} ms (budget 16 ms, Release, load ${load})`);
        check(projectP95 <= 16, "idle project switch", `p95 ${projectP95.toFixed(2)} ms (budget 16 ms, Release, load ${load})`);

        const counters = Object.keys(await call("debug.counters") as Record<string, number>);
        for (const [budget, pattern] of [["zero frames drawn by a hidden tab", /frame/i], ["no sidebar or tab strip body while a terminal prints", /body|sidebar|tabstrip/i]] as const) {
          if (!counters.some(key => pattern.test(key))) process.stdout.write(`UNMEASURED ${budget}: debug.counters has no such counter (${counters.join(", ")})\n`);
        }
      }
    });
  });
  return run!;
}

// Stock goes first so the aberrant runs know the pane to match; the order then alternates within each pair.
const aberrant: Run[] = [];
const stock: Run[] = [];
for (let index = 0; index < runs; index++) {
  if (index % 2 === 0) { stock.push(await stockRun(index)); aberrant.push(await aberrantRun(index, index === 0)); }
  else { aberrant.push(await aberrantRun(index, false)); stock.push(await stockRun(index)); }
}

process.stdout.write(`${switchLines.join("\n")}\n`);
const describe = (name: string, rows: Run[]) => `${name}: ${rows.map(row => mib(row.bytes)).join(", ")} (${rows[0].status}); ` +
  `terminal buffers ${[...new Set(rows.map(row => `${row.bufferCount}x ${row.buffers}`))].join(", ")}; ` +
  `launch to first shell ${rows.map(row => row.launchMs === undefined ? "none" : `${row.launchMs.toFixed(0)} ms`).join(", ")}`;
process.stdout.write(`pane ${pane!.width}x${pane!.height} pt on both sides\n${describe("aberrant", aberrant)}\n${describe("stock", stock)}\n`);

// The delta by owner: each category's median across runs, app process only.
const categoryMedian = (rows: Run[], category: string) => median(rows.map(row => row.categories.get(category) ?? 0));
const owners = [...new Set([...aberrant, ...stock].flatMap(row => [...row.categories.keys()]))].filter(category => category !== "TOTAL")
  .map(category => ({ category, aberrant: categoryMedian(aberrant, category), stock: categoryMedian(stock, category) }))
  .sort((x, y) => Math.abs(y.aberrant - y.stock) - Math.abs(x.aberrant - x.stock)).slice(0, 6);
process.stdout.write(`overhead by footprint category, app process, median of ${runs}: ` +
  `${owners.map(row => `${row.category} ${mib(row.stock)} -> ${mib(row.aberrant)} (${row.aberrant >= row.stock ? "+" : ""}${mib(row.aberrant - row.stock)})`).join("; ")}\n`);

const overhead = median(aberrant.map(row => row.bytes)) - median(stock.map(row => row.bytes));
const noise = Math.max(spread(stock.map(row => row.bytes)), spread(aberrant.map(row => row.bytes)));
const overheadDetail = `${mib(overhead)} at ${surfaces} surfaces, median of ${runs} per side, noise floor ${mib(noise)} (widest spread of either side), ` +
  `budget ${mib(overheadBudget)} (a guess, Release, lower bound)`;
if (noise > overheadBudget) check(false, "chrome overhead", `inconclusive, the noise floor is wider than the budget: ${overheadDetail}`);
else check(overhead <= overheadBudget, "chrome overhead", overheadDetail);

const aberrantLaunch = aberrant.map(row => row.launchMs).filter(ms => ms !== undefined);
const stockLaunch = stock.map(row => row.launchMs).filter(ms => ms !== undefined);
assert.equal(stockLaunch.length, runs, "every stock launch opened a shell");
assert.equal(aberrantLaunch.length, runs, "every Shell request from the empty-project screen opened a shell");
process.stdout.write(`aberrant launch to first shell: ${aberrant.map(row => row.launchDetail).join("; ")}\n`);
const launchDelta = median(aberrantLaunch) - median(stockLaunch);
check(launchDelta <= 100, "launch", `${launchDelta.toFixed(0)} ms over stock (${median(aberrantLaunch).toFixed(0)} against ${median(stockLaunch).toFixed(0)} ms), ` +
  `median of ${runs} pairs; aberrant counts the control socket's creation as the empty-project screen being ready ` +
  `(budget 100 ms, a guess, Release, warm disk cache)`);
process.stdout.write(`load at end ${loadAverage()}\n`);
assert.deepEqual(misses, [], "every measured P1 budget holds");

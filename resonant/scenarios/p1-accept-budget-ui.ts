import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { existsSync } from "node:fs";
import { mkdir, rename, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { dlopen, ptr } from "bun:ffi";
import { repoRoot, toolEnv } from "../scripts/env";
import { builtApp } from "../scripts/launch";
import { withInstance, type HarnessInstance } from "../scripts/harness";

// P1 budgets that need no output load: idle tab and project switches, chrome overhead at 10 surfaces and launch to
// the first shell, each against a stock instance of the same Release build (RESONANT_DISABLE=1). PLAN §4.3 rules.

const surfaces = 10;
const runs = 3;
const switches = 40;
const mib = (bytes: number) => `${(bytes / 2 ** 20).toFixed(1)} MiB`;
const percentile = (values: number[], p: number) => [...values].sort((x, y) => x - y)[Math.ceil(values.length * p) - 1];
const median = (values: number[]) => percentile(values, 0.5);
// The budgets hold for the binary that ships, so this runs only against the Release app.
const configuration = "Release";
assert.ok(existsSync(builtApp(repoRoot, configuration)), "build the Release app first: mise exec -- zig build -Doptimize=ReleaseFast " +
  "-Demit-macos-app=false -Dxcframework-target=native, then xcodebuild -configuration Release ENABLE_HARDENED_RUNTIME=NO CODE_SIGN_IDENTITY=- (P0-09b)");
// Each budget reports before any fails, so one run measures all of them.
const misses: string[] = [];
function check(ok: boolean, name: string, detail: string) {
  process.stdout.write(`${ok ? "PASS" : "FAIL"} ${name}: ${detail}\n`);
  if (!ok) misses.push(name);
}
const op = () => ({ client: "p1-accept-budget", key: randomUUID() });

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
  const report = Bun.spawnSync([process.execPath, join(repoRoot, "resonant/scripts/footprint.ts"), "--pid", String(pid), "--samples", "3"]);
  const line = report.stdout.toString().match(/^Footprint ([\d.]+) MiB median of 3 \(spread ([\d.]+) MiB\), (\S+)/m);
  assert.ok(line, `footprint.ts --pid ${pid}: ${report.stderr.toString()}`);
  return { bytes: Number(line[1]) * 2 ** 20, spread: Number(line[2]) * 2 ** 20, status: line[3] };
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

type Run = { launchMs: number | undefined; bytes: number; spread: number; status: string };

async function measureLaunch(instance: HarnessInstance) {
  const appStart = startMicros(instance.pid);
  const [first] = (await untilShells(instance.pid, 1, 3_000)).map(startMicros).sort((x, y) => x - y);
  return first === undefined ? undefined : (first - appStart) / 1000;
}

async function stockRun(): Promise<Run> {
  let run: Run | undefined;
  Object.assign(toolEnv, { RESONANT_DISABLE: "1" });
  try {
    await withInstance({ configuration }, async instance => {
      const launchMs = await measureLaunch(instance);
      const tabs = Bun.spawnSync(["/usr/bin/swift", "-e", newTabsSource, String(instance.pid), String(surfaces - 1)],
        { env: toolEnv, timeout: 60_000 });
      assert.equal(tabs.exitCode, 0, `stock tabs: ${tabs.stderr.toString()}`);
      const found = await untilShells(instance.pid, surfaces);
      assert.equal(found.length, surfaces, `the stock instance has ${surfaces} shells`);
      await Bun.sleep(5_000);
      run = { launchMs, ...footprint(instance.pid) };
    });
  } finally {
    delete (toolEnv as Record<string, string | undefined>).RESONANT_DISABLE;
  }
  return run!;
}

async function resonantRun(measureSwitches: boolean): Promise<Run> {
  let run: Run | undefined;
  await withInstance({ configuration }, async instance => {
    const launchMs = await measureLaunch(instance);
    const projects = join(instance.home, "projects");
    for (const name of ["alpha", "beta"]) await mkdir(join(projects, name), { recursive: true });
    const config = join(instance.home, "config/resonant.json");
    await writeFile(`${config}.tmp`, JSON.stringify({ projects: ["alpha", "beta"].map(name => ({ name, cwd: join(projects, name), color: "blue" })) }));
    await rename(`${config}.tmp`, config);
    await instance.withControl(async ({ call }) => {
      const snapshot = async () => await call("debug.snapshot") as { projects: { id: string }[] };
      for (const deadline = Date.now() + 10_000; (await snapshot()).projects.length < 2; await Bun.sleep(100)) {
        assert.ok(Date.now() < deadline, "alpha and beta load from resonant.json");
      }
      const tabs: Record<string, string[]> = { alpha: [], beta: [] };
      for (let index = 0; index < surfaces; index++) {
        const project = index % 2 === 0 ? "alpha" : "beta";
        await call("workspace.project.select", { project_id: project }, op());
        tabs[project].push((await call("workspace.tab.new", { project_id: project }, op()) as { tab_id: string }).tab_id.toUpperCase());
      }
      const found = await untilShells(instance.pid, surfaces);
      assert.equal(found.length, surfaces, `the resonant instance has ${surfaces} shells`);

      if (measureSwitches) {
        await call("workspace.project.select", { project_id: "alpha" }, op());
        const tabMs: number[] = [];
        for (let index = 0; index < switches; index++) {
          const reply = await call("debug.perform", { action: "show", target: tabs.alpha[index % 2] }, op()) as { showMs: number };
          tabMs.push(reply.showMs);
        }
        const floorMs: number[] = [];
        for (let index = 0; index < switches; index++) {
          const started = performance.now();
          await call("debug.counters");
          floorMs.push(performance.now() - started);
        }
        const projectMs: number[] = [];
        for (let index = 0; index < switches; index++) {
          const started = performance.now();
          await call("workspace.project.select", { project_id: index % 2 === 0 ? "beta" : "alpha" }, op());
          projectMs.push(performance.now() - started);
        }
        const [tabP95, projectP95] = [percentile(tabMs, 0.95), percentile(projectMs, 0.95)];
        process.stdout.write(`idle tab switch, main-thread show time, Release, ${switches} switches: median ${median(tabMs).toFixed(2)} ms, p95 ${tabP95.toFixed(2)} ms\n`);
        process.stdout.write(`idle project switch, control round trip (an upper bound on main-thread work), Release, ${switches} switches: ` +
          `median ${median(projectMs).toFixed(2)} ms, p95 ${projectP95.toFixed(2)} ms; a debug.counters round trip p95 ${percentile(floorMs, 0.95).toFixed(2)} ms\n`);
        check(tabP95 <= 16, "idle tab switch", `p95 ${tabP95.toFixed(2)} ms (budget 16 ms, Release)`);
        check(projectP95 <= 16, "idle project switch", `p95 ${projectP95.toFixed(2)} ms (budget 16 ms, Release)`);

        const counters = Object.keys(await call("debug.counters") as Record<string, number>);
        for (const [budget, pattern] of [["zero frames drawn by a hidden tab", /frame/i], ["no sidebar or tab strip body while a terminal prints", /body|sidebar|tabstrip/i]] as const) {
          if (!counters.some(key => pattern.test(key))) process.stdout.write(`UNMEASURED ${budget}: debug.counters has no such counter (${counters.join(", ")})\n`);
        }
      }
      await Bun.sleep(5_000);
      run = { launchMs, ...footprint(instance.pid) };
    });
  });
  return run!;
}

const resonant: Run[] = [];
const stock: Run[] = [];
for (let index = 0; index < runs; index++) {
  if (index % 2 === 0) { resonant.push(await resonantRun(index === 0)); stock.push(await stockRun()); }
  else { stock.push(await stockRun()); resonant.push(await resonantRun(false)); }
}

const describe = (name: string, rows: Run[]) => `${name}: ${rows.map(row => mib(row.bytes)).join(", ")} (${rows[0].status}); ` +
  `launch to first shell ${rows.map(row => row.launchMs === undefined ? "none" : `${row.launchMs.toFixed(0)} ms`).join(", ")}`;
process.stdout.write(`${describe("resonant", resonant)}\n${describe("stock", stock)}\n`);
const overhead = median(resonant.map(row => row.bytes)) - median(stock.map(row => row.bytes));
const noise = Math.max(...stock.map(row => row.bytes)) - Math.min(...stock.map(row => row.bytes));
check(overhead <= 20 * 2 ** 20 + noise, "chrome overhead", `${mib(overhead)} at ${surfaces} surfaces, median of ${runs} pairs, stock noise floor ${mib(noise)} (budget 20 MiB, a guess, Release, lower bound)`);

const resonantLaunch = resonant.map(row => row.launchMs).filter(ms => ms !== undefined);
const stockLaunch = stock.map(row => row.launchMs).filter(ms => ms !== undefined);
assert.equal(stockLaunch.length, runs, "every stock launch opened a shell");
if (resonantLaunch.length < runs) {
  process.stdout.write("UNMEASURED launch to first prompt: a fresh resonant launch opens no terminal, so there is no first prompt to time\n");
} else {
  const delta = median(resonantLaunch) - median(stockLaunch);
  check(delta <= 100, "launch", `${delta.toFixed(0)} ms over stock, median of ${runs} pairs (budget 100 ms, a guess, Release, warm disk cache)`);
}
assert.deepEqual(misses, [], "every measured P1 budget holds");

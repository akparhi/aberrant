// ui: focus
// gate: release
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { rename } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { repoRoot, toolEnv } from "../scripts/env";
import { builtApp } from "../scripts/launch";
import { backgroundLaunchSource } from "../scripts/ui-lock";
import { withInstance, type HarnessInstance } from "../scripts/harness";

// P3 budgets in one Release instance per run, on a 50,000-file repository: nothing loads before the panel opens,
// Files open, the tree's first paint, git off the main thread, the status debounce, the first and further editors,
// the D18 cap on clean tabs, a 5,000-line diff tab, and the return to the closed state. Memory budgets are deltas
// inside one process (PLAN §2 P3 sets them over an empty panel), median of three fresh processes, lower bounds.

const runs = 3;
const repoFiles = 50_000;
const editorLines = 2_000;
const diffLines = 5_000;
const miB = 2 ** 20;
const mb = 1e6;
const mib = (bytes: number) => `${(bytes / miB).toFixed(1)} MiB`;
const median = (values: number[]) => [...values].sort((x, y) => x - y)[Math.floor(values.length / 2)];
const configuration = "Release";
assert.ok(existsSync(builtApp(repoRoot, configuration)), "build the Release app first, with a ReleaseFast GhosttyKit: mise exec -- zig " +
  "build -Doptimize=ReleaseFast -Demit-macos-app=false -Dxcframework-target=native, then xcodebuild -configuration Release " +
  "ENABLE_HARDENED_RUNTIME=NO CODE_SIGN_IDENTITY=- (a Debug core starves the main thread)");
// The app must not activate: handing focus back to a fullscreen app switches Spaces, and the accessibility tree lists
// no window on another Space, so the first-paint probe would never find the row. The exclusive lock still holds.
Object.assign(toolEnv, { GHOSTTY_MAC_LAUNCH_SOURCE: backgroundLaunchSource });
const misses: string[] = [];
function check(ok: boolean, name: string, detail: string) {
  process.stdout.write(`${ok ? "PASS" : "FAIL"} ${name}: ${detail}\n`);
  if (!ok) misses.push(name);
}
const op = () => ({ client: "p3-accept-budget", key: randomUUID() });

const probeSource = String.raw`
import AppKit
import ApplicationServices

func attribute<T>(_ element: AXUIElement, _ key: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
    return value as? T
}

func find(_ root: AXUIElement, _ text: String) -> Bool {
    if [kAXDescriptionAttribute, kAXTitleAttribute].contains(where: { (attribute(root, $0) as String?) == text }) { return true }
    return ((attribute(root, kAXChildrenAttribute) as [AXUIElement]?) ?? []).contains { find($0, text) }
}

let args = CommandLine.arguments
let pid = pid_t(args[2])!
switch args[1] {
case "nudge":
    // AppKit drains its autorelease pool only after an event, so each footprint read follows one.
    let event = CGEvent(keyboardEventSource: nil, virtualKey: 56, keyDown: false)!
    event.type = .flagsChanged
    event.flags = []
    event.postToPid(pid)
case "hide":
    // WindowServer keeps a sliver on screen; the rest of the window stays out of the user's way.
    var origin = CGPoint(x: -20_000, y: -20_000)
    for _ in 0..<50 {
        let windows: [AXUIElement] = attribute(AXUIElementCreateApplication(pid), kAXWindowsAttribute) ?? []
        if windows.contains(where: {
            AXUIElementSetAttributeValue($0, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &origin)!) == .success
        }) { exit(0) }
        Thread.sleep(forTimeInterval: 0.1)
    }
    exit(1)
case "wait-row":
    let app = AXUIElementCreateApplication(pid)
    let deadline = Date().addingTimeInterval(Double(args[4])! / 1000)
    print("ready")
    fflush(stdout)
    while Date() < deadline {
        let windows: [AXUIElement] = attribute(app, kAXWindowsAttribute) ?? []
        if windows.contains(where: { find($0, args[3]) }) {
            print(Int64(Date().timeIntervalSince1970 * 1000))
            exit(0)
        }
        Thread.sleep(forTimeInterval: 0.01)
    }
    exit(1)
default:
    exit(2)
}
`;

type Tab = { id: string; kind: string; path?: string };
type Snapshot = { projects: { id: string; tabs: Tab[]; panel: { open: boolean } }[] };
type Documents = { live: string[]; alive: number; mounted: { tab: string; kind: string; loaded: boolean } | null };
type Call = (method: string, params?: unknown) => Promise<unknown>;
type GitRun = { command: string; start: number; end?: number };

function git(cwd: string, ...args: string[]) {
  const result = Bun.spawnSync(["/usr/bin/git", "-C", cwd, "-c", "user.name=p3", "-c", "user.email=p3@example.invalid",
    "-c", "commit.gpgsign=false", ...args], { env: toolEnv });
  assert.ok(result.success, `git ${args.join(" ")}: ${result.stderr}`);
}

function swiftSource(name: string, lines: number) {
  const body = [`import Foundation`, ``, `struct ${name} {`];
  for (let index = 0; body.length < lines - 1; index++) {
    body.push(`    // ${name} row ${index}`, `    static let label${index} = "${name.toLowerCase()} ${index}"`,
      `    func value${index}(_ input: Int) -> Int { return input * ${index} + ${name.length} }`);
  }
  return [...body.slice(0, lines - 1), `}`, ``].join("\n");
}

/** 50,000 committed files, seven distinct 2,000-line Swift files and a text file whose rewrite is a 5,000-line diff. */
function writeRepo(root: string) {
  const perDir = 200;
  for (let dir = 0; dir < repoFiles / perDir; dir++) {
    const path = join(root, "tree", `d${String(dir).padStart(3, "0")}`);
    mkdirSync(path, { recursive: true });
    for (let file = 0; file < perDir; file++) writeFileSync(join(path, `f${String(file).padStart(3, "0")}.txt`), `${dir}/${file}\n`);
  }
  mkdirSync(join(root, "Sources"));
  for (let index = 0; index < 7; index++) writeFileSync(join(root, `Sources/Editor${index}.swift`), swiftSource(`Editor${index}`, editorLines));
  const half = diffLines / 2;
  writeFileSync(join(root, "Diff.txt"), Array.from({ length: half }, (_, line) => `before ${line}\n`).join(""));
  git(root, "init", "-q", "-b", "main");
  git(root, "add", ".");
  git(root, "commit", "-qm", "fixture");
  writeFileSync(join(root, "Diff.txt"), Array.from({ length: half }, (_, line) => `after ${line}\n`).join(""));
}

/** Trace2 times carry microseconds, which Date.parse may refuse. */
const time = (iso: string) => Date.parse(iso.replace(/(\.\d{3})\d*/, "$1"));

/** Git processes from GIT_TRACE2_EVENT, one file per process, with their subcommand and wall-clock span in ms. */
function gitRuns(dir: string): GitRun[] {
  return readdirSync(dir).flatMap(name => {
    const events = readFileSync(join(dir, name), "utf8").trim().split("\n").filter(Boolean).map(line => JSON.parse(line));
    const start = events.find(event => event.event === "start");
    if (!start) return [];
    const exit = events.find(event => event.event === "exit");
    const command = (start.argv as string[]).slice(1).find(arg => !arg.startsWith("-") && !arg.includes("=")) ?? "";
    return [{ command, start: time(start.time), end: exit ? time(exit.time) : undefined }];
  }).sort((x, y) => x.start - y.start);
}

function descendants(pid: number) {
  const rows = Bun.spawnSync(["/bin/ps", "-A", "-o", "pid=,ppid=,comm="]).stdout.toString().trim().split("\n")
    .map(row => row.trim().match(/^(\d+)\s+(\d+)\s+(.*)$/)!).map(([, child, parent, comm]) => ({ pid: Number(child), ppid: Number(parent), comm }));
  const under = new Set([pid]);
  for (let grew = true; grew;) {
    grew = false;
    for (const row of rows) if (under.has(row.ppid) && !under.has(row.pid)) { under.add(row.pid); grew = true; }
  }
  return rows.filter(row => row.pid !== pid && under.has(row.pid)).map(row => row.comm);
}

/** footprint.ts refuses a reading when a child process starts or exits mid-sample; that churn is not the cost being measured. */
function footprint(pid: number) {
  const read = () => Bun.spawnSync([process.execPath, join(repoRoot, "aberrant/scripts/footprint.ts"), "--pid", String(pid), "--samples", "3"]);
  let report = read();
  for (let retry = 0; retry < 3 && report.stderr.toString().includes("process membership changed"); retry++) report = read();
  const line = report.stdout.toString().match(/^Footprint ([\d.]+) MiB median of 3 \(spread ([\d.]+) MiB\), (\S+)/m);
  assert.ok(line, `footprint.ts --pid ${pid}: ${report.stderr.toString()}`);
  return { bytes: Number(line[1]) * miB, spread: Number(line[2]) * miB };
}

async function until<T>(what: string, read: () => Promise<T> | T, done: (value: T) => boolean, timeoutMs = 30_000) {
  const deadline = Date.now() + timeoutMs;
  for (;;) {
    const value = await read();
    if (done(value)) return value;
    assert.ok(Date.now() < deadline, `timed out waiting for ${what}: ${JSON.stringify(value)}`);
    await Bun.sleep(50);
  }
}

type Run = {
  idleProcesses: number; idleGit: number; idleAlive: number; panelLoaded: boolean;
  firstPaintMs: number; timeline: string; maxRoundTripMs: number; roundTripsInStatus: number; burstStatusMs: number; firstStatusMs: number; statusGapMs: number; burstStatuses: number;
  files: number; firstEditor: number; secondEditor: number; thirdEditor: number; cappedTabs: number; cappedLive: number; diff: number;
  closedResidual: number; afterCloseProcesses: number; spread: number;
};

async function measure(instance: HarnessInstance, repo: string, trace: string, probe: string): Promise<Run> {
  assert.ok(Bun.spawnSync([probe, "hide", String(instance.pid)]).success, "the window moved off screen");
  const nudge = () => Bun.spawnSync([probe, "nudge", String(instance.pid)]);
  const settled = async (ms: number) => {
    nudge();
    await Bun.sleep(ms);
    nudge();
    await Bun.sleep(100);
    return footprint(instance.pid);
  };
  const config = join(instance.home, "config/aberrant.json");
  writeFileSync(`${config}.tmp`, JSON.stringify({ projects: [{ name: "big", cwd: repo, color: "blue" }] }));
  await rename(`${config}.tmp`, config);
  let run!: Run;
  await instance.withControl(async ({ call: raw }) => {
    const call: Call = (method, params) => raw(method, params, op());
    const snapshot = async () => await raw("debug.snapshot") as Snapshot;
    const documents = async () => await call("debug.perform", { action: "documents", target: "" }) as Documents;
    await until("the project loads", snapshot, next => next.projects.some(project => project.id === "big"));
    await call("workspace.project.select", { project_id: "big" });

    const base = await settled(5_000);
    const idle = await snapshot();
    const idleDocuments = await documents();
    const idleProcesses = descendants(instance.pid).length;
    const idleGit = gitRuns(trace).length;
    const panelLoaded = idle.projects.some(project => project.panel.open);

    const watcher = Bun.spawn([probe, "wait-row", String(instance.pid), "Sources", "20000"], { stdout: "pipe" });
    const lines = watcher.stdout.pipeThrough(new TextDecoderStream()).getReader();
    assert.equal((await lines.read()).value?.trim(), "ready", "the first-paint probe started");
    const opened = Date.now();
    await call("workspace.panel.set", { project_id: "big", open: true, upper: "files" });
    if (await watcher.exited !== 0) {
      const git = gitRuns(trace).map(run => `${run.command}${run.end ? "" : " (running)"}`).join(", ");
      assert.fail(`the tree drew no Sources row within 20 s; panel ${JSON.stringify((await snapshot()).projects[0].panel)}, git ${git}`);
    }
    const painted = Number((await lines.read()).value?.trim());
    const firstStatus = await until("the first git status exits", () => gitRuns(trace), found => found.some(git => git.command === "status" && git.end));
    const status = firstStatus.find(git => git.command === "status")!;
    const timeline = `git ${firstStatus.filter(git => git.start <= painted).map(git =>
      `${git.command} +${git.start - opened}..+${(git.end ?? NaN) - opened}`).join(", ")}, row +${painted - opened} ms`;
    const files = await settled(5_000);

    // Main-thread round trips run through the burst, so they span the status run it causes.
    const burstStart = Date.now();
    let sampling = true;
    const roundTrips: { start: number; end: number }[] = [];
    const sampler = (async () => {
      while (sampling) {
        const start = Date.now();
        await raw("debug.counters");
        roundTrips.push({ start, end: Date.now() });
        await Bun.sleep(5);
      }
    })();
    for (let write = 0; write < 20; write++) {
      writeFileSync(join(repo, "burst.txt"), `${write}\n`);
      await Bun.sleep(50);
    }
    await Bun.sleep(3_000);
    sampling = false;
    await sampler;
    const burst = gitRuns(trace).filter(git => git.command === "status" && git.start >= burstStart);
    assert.ok(burst.length > 0 && burst.every(git => git.end), "the burst ran a git status that exited");
    const statusGap = Math.min(...gitRuns(trace).filter(git => git.command === "status")
      .flatMap((git, index, all) => index === 0 ? [] : [git.start - all[index - 1].start]));
    rmSync(join(repo, "burst.txt"));

    const open = async (name: string) => {
      await call("debug.perform", { action: "document-open", target: `file:Sources/${name}` });
      const entry = await until(`${name} opens`, snapshot, next => next.projects[0].tabs.some(tab => tab.path === `Sources/${name}`));
      const tab = entry.projects[0].tabs.find(item => item.path === `Sources/${name}`)!;
      await until(`${name} loads`, documents, next => next.mounted?.tab === tab.id && next.mounted.loaded);
    };
    await open("Editor0.swift");
    const one = await settled(3_000);
    await open("Editor1.swift");
    const two = await settled(3_000);
    await open("Editor2.swift");
    assert.equal((await documents()).live.length, 3, "three editors are live for the further-editor reading");
    const three = await settled(3_000);
    for (const index of [3, 4, 5, 6]) await open(`Editor${index}.swift`);
    const capped = await settled(3_000);
    const cappedLive = (await documents()).live.length;

    for (const tab of (await snapshot()).projects[0].tabs) await call("workspace.tab.close", { tab_id: tab.id });
    const closedFiles = await settled(10_000);
    await call("debug.perform", { action: "document-open", target: "diff:Diff.txt" });
    await until("the diff loads", documents, next => next.mounted?.kind === "diff" && next.mounted.loaded);
    const diff = await settled(3_000);

    for (const tab of (await snapshot()).projects[0].tabs) await call("workspace.tab.close", { tab_id: tab.id });
    await call("workspace.panel.set", { project_id: "big", open: false });
    const closed = await settled(10_000);

    run = {
      idleProcesses, idleGit, idleAlive: idleDocuments.alive, panelLoaded,
      firstPaintMs: painted - opened, timeline, maxRoundTripMs: Math.max(...roundTrips.map(trip => trip.end - trip.start)),
      roundTripsInStatus: roundTrips.filter(trip => burst.some(git => trip.start >= git.start && trip.end <= git.end!)).length,
      burstStatusMs: Math.max(...burst.map(git => git.end! - git.start)), firstStatusMs: status.end! - status.start,
      statusGapMs: statusGap, burstStatuses: burst.length,
      files: files.bytes - base.bytes, firstEditor: one.bytes - files.bytes, secondEditor: two.bytes - one.bytes, thirdEditor: three.bytes - two.bytes,
      cappedTabs: capped.bytes - files.bytes, cappedLive, diff: diff.bytes - closedFiles.bytes,
      closedResidual: closed.bytes - base.bytes, afterCloseProcesses: descendants(instance.pid).length,
      spread: Math.max(base.spread, files.spread, one.spread, two.spread, three.spread, capped.spread, diff.spread, closed.spread),
    };
  });
  return run;
}

async function scenario(scratch: string) {
  const probe = join(scratch, "probe");
  writeFileSync(`${probe}.swift`, probeSource);
  const build = Bun.spawnSync(["/usr/bin/xcrun", "swiftc", "-O", `${probe}.swift`, "-o", probe], { env: toolEnv });
  assert.ok(build.success, `Probe build failed\n${build.stderr}`);
  const repo = join(scratch, "repo");
  const started = performance.now();
  writeRepo(repo);
  process.stdout.write(`fixture: ${repoFiles} committed files in ${((performance.now() - started) / 1000).toFixed(1)} s\n`);

  const results: Run[] = [];
  for (let index = 0; index < runs; index++) {
    const trace = join(scratch, `trace-${index}`);
    mkdirSync(trace);
    Object.assign(toolEnv, { GIT_TRACE2_EVENT: trace });
    try {
      await withInstance({ configuration }, async instance => { results.push(await measure(instance, repo, trace, probe)); });
    } finally {
      delete (toolEnv as Record<string, string | undefined>).GIT_TRACE2_EVENT;
    }
    process.stdout.write(`run ${index + 1}: ${JSON.stringify(results[index], (key, value) =>
      typeof value === "number" && !Number.isInteger(value) ? Number(value.toFixed(1)) : value)}\n`);
  }

  const all = <K extends keyof Run>(key: K) => results.map(run => run[key] as number);
  const med = (key: keyof Run) => median(all(key));
  const noise = med("spread");
  const memory = (key: keyof Run) => `${mib(med(key))} (runs ${all(key).map(mib).join(", ")})`;
  const label = `median of ${runs} fresh processes, Release, lower bound, sample spread ${mib(noise)}`;

  check(results.every(run => !run.panelLoaded && run.idleProcesses === 0 && run.idleGit === 0 && run.idleAlive === 0),
    "nothing before the panel opens", `no panel open, ${all("idleProcesses")} child processes, ${all("idleGit")} git runs and ` +
    `${all("idleAlive")} live documents before the panel opened`);
  process.stdout.write("UNMEASURED idle footprint equal to P2: no P2 build exists to pair with, and the snapshot has no panel.loaded " +
    "field, so the check above uses panel.open, the child processes, the git trace and the live documents instead\n");
  check(med("files") <= 25 * mb + noise, "Files open on 50,000 files", `${memory("files")} (budget 25 MB, a guess; ${label})`);
  check(med("firstPaintMs") <= 100, "first paint of the tree", `${med("firstPaintMs").toFixed(0)} ms (runs ${all("firstPaintMs").join(", ")} ms) ` +
    `from workspace.panel.set to the Sources row in the accessibility tree, on ${repoFiles} files, Release, an upper bound ` +
    `(budget 100 ms); ${results.map(run => run.timeline).join("; ")}`);
  const slowest = Math.max(...all("maxRoundTripMs"));
  check(results.every(run => run.roundTripsInStatus > 0 && run.maxRoundTripMs < run.burstStatusMs), "git off the main thread",
    `${all("roundTripsInStatus").join(", ")} main-thread round trips completed inside the burst's git status; the slowest round trip ` +
    `through the burst took ${slowest.toFixed(1)} ms, against a status of ` +
    `${all("burstStatusMs").join(", ")} ms (inferred: git on the main thread would stall a round trip for the whole status)`);
  check(Math.min(...all("statusGapMs")) >= 300, "git status debounce", `closest status starts ${all("statusGapMs").join(", ")} ms apart; ` +
    `20 writes over 1 s ran ${all("burstStatuses").join(", ")} status runs (budget at most one per 300 ms)`);
  check(med("firstEditor") <= 80 * miB + noise, "first live editor", `${memory("firstEditor")} over the open panel, ${editorLines}-line Swift (budget 80 MiB; ${label})`);
  for (const [key, name] of [["secondEditor", "second"], ["thirdEditor", "third"]] as const)
    check(med(key) <= 15 * miB + noise, `${name} live editor`, `${memory(key)} (budget 15 MiB; ${label})`);
  check(results.every(run => run.cappedLive <= 3) && med("cappedTabs") <= 110 * miB + noise, "clean tabs cost at most three editors",
    `seven clean file tabs keep ${all("cappedLive").join(", ")} live editors and cost ${memory("cappedTabs")} over the open panel ` +
    `(budget: three live editors, 80 + 2 × 15 MiB; ${label})`);
  check(med("diff") <= 15 * mb + noise, "5,000-line diff tab", `${memory("diff")} (budget 15 MB, a guess; ${label})`);
  check(results.every(run => run.afterCloseProcesses === 0), "no processes after close", `${all("afterCloseProcesses")} child processes after the panel and tabs closed`);
  check(med("closedResidual") <= 30 * miB + noise, "return to the closed state", `${memory("closedResidual")} above the ` +
    `footprint before the panel opened, 10 s after the panel and every tab closed (budget 30 MiB: no leak, libmalloc keeps ` +
    `22–29 MiB of freed pages, GAPS Q40; ${label})`);
  process.stdout.write("UNMEASURED warm keystroke to glyph: P3-15c measures it by real input\n");
  assert.deepEqual(misses, [], "every measured P3 budget holds");
}

const scratch = mkdtempSync(join(tmpdir(), "aberrant-p3-budget-"));
try {
  await scenario(scratch);
} finally {
  rmSync(scratch, { recursive: true, force: true });
}

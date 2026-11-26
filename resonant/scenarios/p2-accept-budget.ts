import assert from "node:assert/strict";
import { mkdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { repoRoot } from "../scripts/env";
import { withInstance } from "../scripts/harness";
import {
  Agent, agentRun, asTab, buildFakeAgents, configure, findTab, mcpSession, pass, tabEnv, tabStatus, underUiLock, workspace,
} from "./p2-accept-fixture";

const project = "accept";
const runs = 200;
const cli = join(repoRoot, "macos/build/Debug/Ghostty.app/Contents/MacOS/resonant");
const MiB = 2 ** 20;

const percentile = (values: number[], p: number) => {
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.min(sorted.length - 1, Math.ceil(p / 100 * sorted.length) - 1)]!;
};
const ms = (value: number) => `${value.toFixed(2)} ms`;
const spread = (values: number[]) => `p50 ${ms(percentile(values, 50))}, p95 ${ms(percentile(values, 95))}, ` +
  `max ${ms(Math.max(...values))}, n ${values.length}`;

const overBudget: string[] = [];

/** Prints every budget before failing, so one miss does not hide the other numbers. */
function within(budget: string, value: number, bound: number, detail: string) {
  if (value <= bound) return pass(budget, detail);
  process.stdout.write(`FAIL ${budget}: ${detail}\n`);
  overBudget.push(budget);
}

const unmeasured = (budget: string, reason: string) => process.stdout.write(`UNMEASURED ${budget}: ${reason}\n`);

/** Wall time of each of `count` runs of `command`, checking every run succeeded. */
function timeSpawns(command: (index: number) => string[], env: Record<string, string>, count: number, check: (stdout: string) => void) {
  const times = [];
  for (let index = 0; index < count; index++) {
    const start = performance.now();
    const result = Bun.spawnSync(command(index), { env });
    times.push(performance.now() - start);
    assert.equal(result.exitCode, 0, `${command(index).join(" ")} exits 0: ${result.stderr}`);
    check(result.stdout.toString());
  }
  return times;
}

/** phys_footprint and RSS of one process, in bytes. */
function memory(pid: number) {
  const footprint = Bun.spawnSync(["/usr/bin/footprint", "--noCategories", "-f", "bytes", String(pid)]).stdout.toString();
  const phys = Number(footprint.match(/phys_footprint: (\d+) B/)?.[1]);
  const rss = Number(Bun.spawnSync(["/bin/ps", "-o", "rss=", "-p", String(pid)]).stdout.toString().trim()) * 1024;
  assert.ok(phys > 0 && rss > 0, `footprint and ps report PID ${pid}: ${footprint}`);
  return { phys, rss };
}

async function main() {
  process.stdout.write(`load average at start: ${Bun.spawnSync(["/usr/sbin/sysctl", "-n", "vm.loadavg"]).stdout.toString().trim()}, ` +
    `${navigator.hardwareConcurrency} cores\n`);
  await withInstance({}, async instance => {
    const footprint = Bun.spawnSync([process.execPath, join(repoRoot, "resonant/scripts/footprint.ts"),
      "--pid", String(instance.pid), "--samples", "3"]).stdout.toString();
    const appBytes = footprint.match(/^Footprint (.+?) median of 3 \(spread (.+?)\), (\S+)$/m);
    const baseline = JSON.parse(readFileSync(join(repoRoot, "resonant/budgets.json"), "utf8")).pairs.Debug.results["surfaces-1"];
    unmeasured("5 MB over P1", `no P1 footprint is recorded; budgets.json holds only P0-07b's Debug pair (surfaces-1 warm ` +
      `${(baseline.warmMedianBytes / MiB).toFixed(1)} MiB, noise floor ${(baseline.noiseFloorBytes / MiB).toFixed(1)} MiB, wider ` +
      `than the 5 MB budget). This instance at one surface: ${appBytes ? `${appBytes[1]} (spread ${appBytes[2]}, ${appBytes[3]})` : footprint}`);

    const projectDir = join(instance.home, "project");
    mkdirSync(projectDir);
    const bin = buildFakeAgents(join(instance.home, "bin"));
    const agent = new Agent(join(instance.home, "mail/claude"));

    await instance.withControl(async ({ call }) => {
      const ws = workspace(call, "p2-accept-budget");
      await configure(instance.home, {
        projects: [{ name: project, cwd: projectDir, color: "green" }],
        launchers: [{ name: "Fake Claude", run: agentRun(bin.dir, "claude", agent.mailbox), computerUse: false }],
      }, ws, project);
      const tab = await ws.newTab(project, "fake-claude");
      const ready = await agent.ready();
      const env = tabEnv(ready);

      const statuses = ["working", "idle"] as const;
      const floor = timeSpawns(() => ["/usr/bin/true"], env, runs, () => {});
      const launch = timeSpawns(() => [cli, "--version"], env, runs, stdout => assert.match(stdout, /^resonant /));
      const roundTrip = timeSpawns(index => [cli, "status", "set", statuses[index % 2]!], env, runs,
        stdout => assert.equal(stdout, "null\n"));
      await ws.until("the last status set landed", snapshot => tabStatus(findTab(snapshot, tab)) === statuses[(runs - 1) % 2]);
      process.stdout.write(`spawn floor /usr/bin/true: ${spread(floor)}\n`);
      process.stdout.write(`resonant --version (exec, no socket): ${spread(launch)}\n`);
      const p50 = percentile(roundTrip, 50);
      const p95 = percentile(roundTrip, 95);
      within("status set round trip", Math.max(p50 / 15, p95 / 40), 1,
        `resonant status set from bun spawnSync: ${spread(roundTrip)} (budget p50 15 ms, p95 40 ms); ` +
        `process launch alone takes p50 ${ms(percentile(launch, 50))}, so socket connect, hello and the call cost ` +
        `about ${ms(p50 - percentile(launch, 50))} of the median`);

      const client = await asTab(instance.socketPath, ready.env.RESONANT_TAB_TOKEN!, "p2-accept-budget");
      try {
        const handling = [];
        for (let index = 0; index < runs; index++) {
          const start = performance.now();
          await client.call("status.set", { status: statuses[index % 2] });
          handling.push(performance.now() - start);
        }
        const reads = [];
        for (let index = 0; index < runs; index++) {
          const start = performance.now();
          await client.call("pr.list", {}, false);
          reads.push(performance.now() - start);
        }
        within("control request handling", percentile(handling, 50), 5,
          `status.set round trip on an open tab connection: ${spread(handling)} (budget p50 5 ms); read-only pr.list on ` +
          `the same connection: ${spread(reads)}. Both include the socket and JSON both ways, so they bound handling from above`);
      } finally {
        client.close();
      }

      const bridge = Bun.spawn([cli, "mcp"], { env, stdin: "pipe", stdout: "pipe", stderr: "pipe" });
      try {
        const lines = bridge.stdout.pipeThrough(new TextDecoderStream()).getReader();
        for (const message of mcpSession()) bridge.stdin.write(JSON.stringify(message) + "\n");
        bridge.stdin.flush();
        let received = "";
        while (received.split("\n").filter(Boolean).length < 2) {
          const { value, done } = await lines.read();
          assert.ok(!done, "the bridge answers initialize and tools/list");
          received += value;
        }
        assert.match(received, /"rename_tab"/, "the bridge listed its tools");
        await Bun.sleep(2_000);
        const { phys, rss } = memory(bridge.pid);
        within("idle mcp bridge", phys, 8 * MiB, `one idle resonant mcp after initialize and tools/list: phys_footprint ` +
          `${(phys / MiB).toFixed(2)} MiB (budget 8 MiB, bound on phys_footprint), RSS ${(rss / MiB).toFixed(2)} MiB ` +
          `(RSS counts shared system libraries)`);
      } finally {
        bridge.kill();
        await bridge.exited;
      }

      type Tokens = { chrome: Record<string, string> };
      const chrome = async () => ((await call("debug.snapshot")) as { tokens: Tokens }).tokens.chrome;
      const cycles = [];
      for (let index = 0; index < 8; index++) {
        const before = await chrome();
        const start = performance.now();
        await call("workspace.theme.cycle", {}, { client: "p2-accept-budget", key: `cycle-${index}-${Date.now()}` });
        while (Bun.deepEquals(await chrome(), before)) {
          assert.ok(performance.now() - start < 2_000, `theme cycle ${index + 1} changed the chrome tokens`);
        }
        cycles.push(performance.now() - start);
      }
      within("theme cycle tokens", Math.max(...cycles), 150, `workspace.theme.cycle to new chrome tokens in debug.snapshot: ` +
        `${spread(cycles)} over the 8 themes (budget 150 ms)`);
      unmeasured("theme cycle to repainted chrome", "the harness cannot time pixels: CGWindowListCreateImage is obsolete " +
        "since macOS 15 and screencapture takes longer to start than the budget, so only the token time above is measured");
      unmeasured("icon cache 2 MB", "neither debug.snapshot nor debug.counters exposes ProjectIconStore.totalBytes; " +
        "the store caps its source bytes at 2 MiB by construction (ProjectIconStore.defaultByteLimit)");

      await agent.send({ exit: true });
    });
  });
  assert.deepEqual(overBudget, [], "every measured budget holds");
}

await underUiLock(import.meta.path, main);

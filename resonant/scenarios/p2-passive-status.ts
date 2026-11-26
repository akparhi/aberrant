// ui: background
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { writeFileSync } from "node:fs";
import { withInstance } from "../scripts/harness";

type Surface = { id: string; pid: number };
type State = { active: string | null; tabs: Record<string, { surfaces: Surface[] }> };
type Activity = { status: "idle" | "working" | "needsInput"; unread: boolean };
type Snapshot = { projects: { tabs: { id: string; passive?: Activity }[] }[] };

const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail}\n`);
const osc = (body: string) => `\x1b]${body}\x07`;
const progress = { set: osc("9;4;1;40"), indeterminate: osc("9;4;3"), remove: osc("9;4;0") };
const bell = "\x07";

/** The pty behind a surface; text written to it reaches the terminal as program output. */
function ttyOf(pid: number) {
  const tty = Bun.spawnSync(["/bin/ps", "-o", "tty=", "-p", String(pid)]).stdout.toString().trim();
  return tty && tty !== "??" ? `/dev/${tty}` : null;
}

await withInstance({}, async instance => {
  await instance.withControl(async ({ call }) => {
    const perform = async (action: string, target = "") =>
      await call("debug.perform", { action, target }, { client: "p2-passive-status", key: randomUUID() }) as State;
    const passive = async (tab: string) => {
      const snapshot = await call("debug.snapshot") as Snapshot;
      const entry = snapshot.projects.flatMap(project => project.tabs).find(candidate => candidate.id === tab);
      assert.ok(entry?.passive, `snapshot lists terminal tab ${tab} with a passive activity`);
      return entry.passive;
    };
    async function until(what: string, tab: string, expected: Activity, timeoutMs = 3_000) {
      const deadline = Date.now() + timeoutMs;
      for (;;) {
        const current = await passive(tab);
        if (Bun.deepEquals(current, expected)) return current;
        if (Date.now() > deadline) throw new Error(`Timed out waiting for ${what}: ${JSON.stringify(current)}`);
        await Bun.sleep(25);
      }
    }
    async function ttys(tab: string, count: number) {
      const deadline = Date.now() + 10_000;
      for (;;) {
        const paths = (await perform("state")).tabs[tab]!.surfaces.map(surface => ttyOf(surface.pid));
        if (paths.length === count && paths.every(Boolean)) return paths as string[];
        if (Date.now() > deadline) throw new Error(`Timed out waiting for ${count} shells in ${tab}`);
        await Bun.sleep(50);
      }
    }
    const print = (tty: string, text: string) => writeFileSync(tty, text);

    const [a, b] = [randomUUID(), randomUUID()].map(id => id.toUpperCase());
    await perform("create-terminal", a);
    await perform("create-terminal", b);
    await perform("show", a);
    const [ttyA] = await ttys(a, 1);
    const [ttyB] = await ttys(b, 1);
    assert.deepEqual(await passive(a), { status: "idle", unread: false });
    pass("0 baseline", `A on ${ttyA} (shown) and B on ${ttyB} (hidden, never shown) start idle and read`);

    print(ttyA!, progress.set);
    await until("A working", a, { status: "working", unread: false });
    print(ttyA!, progress.remove);
    await until("A idle", a, { status: "idle", unread: false });
    pass("1 progress", "OSC 9;4;1;40 in shown tab A gives working, OSC 9;4;0 gives idle");

    print(ttyA!, bell);
    await Bun.sleep(300);
    assert.deepEqual(await passive(a), { status: "idle", unread: false });
    pass("2 bell shown", "a bell in shown tab A leaves it read");

    print(ttyB!, bell);
    await until("B unread", b, { status: "idle", unread: true });
    pass("3 bell hidden", "a bell in hidden tab B sets unread");

    print(ttyB!, progress.indeterminate);
    await until("B working", b, { status: "working", unread: true });
    print(ttyB!, progress.remove);
    await until("B idle", b, { status: "idle", unread: true });
    pass("4 hidden progress", "indeterminate OSC 9;4;3 in never-shown tab B gives working, removal gives idle, unread kept");

    await perform("split-right");
    const [first, second] = await ttys(a, 2);
    print(second!, progress.set);
    await until("A working from its split", a, { status: "working", unread: false });
    print(first!, progress.set);
    print(second!, progress.remove);
    await Bun.sleep(300);
    assert.deepEqual(await passive(a), { status: "working", unread: false });
    print(first!, progress.remove);
    await until("A idle once both splits clear", a, { status: "idle", unread: false });
    pass("5 splits", "progress in A's new split gives working; A stays working while either split reports, idle once both clear");

    await perform("show", b);
    print(second!, progress.set);
    await until("hidden A working", a, { status: "working", unread: false });
    print(second!, bell);
    await until("hidden A unread", a, { status: "working", unread: true });
    pass("6 hidden split", "after switching to B, A's parked split still reports progress and its bell sets unread");
  });
});

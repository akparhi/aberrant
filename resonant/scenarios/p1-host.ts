import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { withInstance } from "../scripts/harness";

type Surface = { id: string; visible: boolean; pid: number };
type TabState = { kind: "terminal" | "content"; focus: string | null; surfaces: Surface[] };
type State = {
  active: string | null;
  tabs: Record<string, TabState>;
  tree: string[];
  firstResponder: string | null;
  focusedSurface: string | null;
  windowVisible: boolean;
  canUndo: boolean;
  canRedo: boolean;
  undoTimeoutMs: number;
  showMs: number | null;
};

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

    process.stdout.write(`counters ${JSON.stringify(await call("debug.counters"))}\n`);
  });
});

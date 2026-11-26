import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { withInstance } from "../scripts/harness";

// The stock window, the Quick Terminal and fullscreen all take the screen, so the run holds the UI lock.
const uiLock = `/tmp/resonant-ui-${process.getuid?.()}.lock`;
if (process.env.RESONANT_UI_LOCK_HELD !== "1") {
  const run = Bun.spawnSync(["/usr/bin/lockf", "-k", uiLock, process.execPath, import.meta.path], {
    env: { ...process.env, RESONANT_UI_LOCK_HELD: "1" }, stdout: "inherit", stderr: "inherit",
  });
  process.exit(run.exitCode ?? 1);
}

const actions = ["newTab", "closeSurface", "closeTab", "closeOtherTabs", "closeTabsToRight", "closeWindow",
  "gotoTab", "moveTab", "toggleFullscreen", "presentTerminal"] as const;
type Action = typeof actions[number];
type Other = { kind: "stock" | "quick"; visible: boolean; tabs: number; sheet: boolean; surfaces: string[] };
type State = {
  taken: Record<Action, number>;
  tabs: { id: string; surfaces: string[] }[];
  selected: string | null;
  active: string | null;
  sheet: boolean;
  fullscreen: boolean;
  windowVisible: boolean;
  others: Other[];
};

const GOTO_NEXT = -2;
const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail}\n`);

await withInstance({}, async instance => {
  await instance.withControl(async ({ call }) => {
    const perform = async (action: string, target = "") =>
      await call("debug.perform", { action, target }, { client: "p1-tab-actions", key: randomUUID() }) as State;
    const state = () => perform("route-state");
    async function until(what: string, predicate: (state: State) => boolean, timeoutMs = 3_000) {
      const deadline = Date.now() + timeoutMs;
      for (;;) {
        const current = await state();
        if (predicate(current)) return current;
        if (Date.now() > deadline) throw new Error(`Timed out waiting for ${what}: ${JSON.stringify(current)}`);
        await Bun.sleep(25);
      }
    }
    const stock = (current: State) => current.others.find(other => other.kind === "stock");
    const quick = (current: State) => current.others.find(other => other.kind === "quick");
    const tabIds = (current: State) => current.tabs.map(tab => tab.id);
    const surfaceOf = (current: State, tab: string) => current.tabs.find(entry => entry.id === tab)!.surfaces[0];

    /** Posts the action for one surface and returns how many recipients took it: the router, or upstream as `upstream` judges. */
    async function post(action: Action, surface: string, arg?: string) {
      const before = await state();
      const after = await perform("route-post", [action, surface, arg].filter(Boolean).join(":"));
      return { before, after, router: after.taken[action] - before.taken[action] };
    }
    async function noRoute(action: Action, from: "stock" | "quick", arg?: string) {
      const surface = (from === "stock" ? stock : quick)(await state())!.surfaces[0];
      const { router } = await post(action, surface, arg);
      assert.equal(router, 0, `${action} from the ${from} surface reached the router`);
    }

    await perform("route-attach");
    const [a, b, c] = [randomUUID(), randomUUID(), randomUUID()].map(id => id.toUpperCase());
    for (const tab of [a, b, c]) await perform("route-new-terminal", tab);
    let current = await until("three workspace tabs with surfaces", s => s.tabs.length === 3 && s.tabs.every(tab => tab.surfaces.length === 1));
    await perform("route-open-stock");
    await perform("route-open-quick");
    current = await until("a stock window and a Quick Terminal", s =>
      (stock(s)?.surfaces.length ?? 0) === 1 && (quick(s)?.surfaces.length ?? 0) === 1 && quick(s)!.visible);
    pass("1 setup", `workspace tabs ${tabIds(current).map(id => id.slice(0, 8)).join(" ")}, one stock window, one Quick Terminal`);

    // New tab.
    let result = await post("newTab", surfaceOf(current, c));
    assert.equal(result.router, 1);
    assert.equal(result.after.tabs.length, 4, "the router opened a workspace tab");
    assert.equal(stock(result.after)!.tabs, 1, "no stock tab opened for a workspace surface");
    const d = result.after.tabs[3].id;
    assert.equal(result.after.selected, d);
    result = await post("newTab", stock(current)!.surfaces[0]);
    assert.equal(result.router, 0);
    current = await until("a second stock tab", s => s.others.filter(other => other.kind === "stock").length === 2);
    assert.equal(current.tabs.length, 4, "the stock new tab did not touch the workspace");
    result = await post("newTab", quick(current)!.surfaces[0]);
    assert.equal(result.router, 0);
    current = await until("the Quick Terminal's no-tabs sheet", s => quick(s)!.sheet);
    await perform("route-answer-sheets", "cancel");
    assert.equal(current.tabs.length, 4);
    pass("2 new tab", "workspace surface: router 1, a workspace tab, no stock tab; stock surface: router 0, AppDelegate opened a stock tab; Quick Terminal: router 0, its own sheet");

    // Close tab, from the second stock tab first so the stock side ends with one window.
    current = await state();
    const stockTabs = current.others.filter(other => other.kind === "stock");
    result = await post("closeTab", stockTabs[stockTabs.length - 1].surfaces[0]);
    assert.equal(result.router, 0);
    current = await until("the second stock tab closed", s => s.others.filter(other => other.kind === "stock").length === 1);
    result = await post("closeTab", surfaceOf(current, d));
    assert.equal(result.router, 1);
    assert.deepEqual(tabIds(result.after), [a, b, c]);
    await noRoute("closeTab", "quick");
    pass("3 close tab", "workspace: router 1 closed D; stock: router 0, upstream closed its tab; Quick Terminal: router 0");

    // Go to tab, move tab.
    await perform("route-select", a);
    result = await post("gotoTab", surfaceOf(current, a), String(GOTO_NEXT));
    assert.equal(result.router, 1);
    assert.equal(result.after.selected, b);
    assert.equal(result.after.active, b);
    result = await post("moveTab", surfaceOf(current, a), "1");
    assert.equal(result.router, 1);
    assert.deepEqual(tabIds(result.after), [b, a, c]);
    for (const from of ["stock", "quick"] as const) {
      await noRoute("gotoTab", from, String(GOTO_NEXT));
      await noRoute("moveTab", from, "1");
    }
    assert.deepEqual(tabIds(await state()), [b, a, c]);
    pass("4 goto and move", "workspace: router 1 each, B selected, A moved right; stock and Quick Terminal: router 0");

    // Present: a hidden surface goes to the router, the active one stays with upstream.
    result = await post("presentTerminal", surfaceOf(current, c));
    assert.equal(result.router, 1);
    current = await until("C selected by present", s => s.selected === c && s.active === c);
    result = await post("presentTerminal", surfaceOf(current, c));
    assert.equal(result.router, 0, "the active tree's present is upstream's");
    await noRoute("presentTerminal", "stock");
    pass("5 present", "hidden C: router 1 and selected; active C: router 0 (upstream); stock: router 0");

    // Fullscreen, twice per source so every window ends where it began.
    result = await post("toggleFullscreen", surfaceOf(current, c));
    assert.equal(result.router, 1);
    current = await until("workspace fullscreen", s => s.fullscreen);
    await post("toggleFullscreen", surfaceOf(current, c));
    current = await until("workspace out of fullscreen", s => !s.fullscreen);
    for (const from of ["stock", "quick"] as const) {
      await noRoute("toggleFullscreen", from);
      await Bun.sleep(300);
      await noRoute("toggleFullscreen", from);
    }
    assert.equal((await state()).fullscreen, false);
    pass("6 fullscreen", "workspace: router 1, in and out; stock and Quick Terminal: router 0, workspace untouched");

    // A hidden live process keeps upstream's confirmation, and a hidden child that exits closes its tab unasked.
    await perform("route-select", c);
    result = await post("closeSurface", surfaceOf(current, a), "alive");
    assert.equal(result.router, 1);
    current = await until("the close-terminal sheet", s => s.sheet);
    await perform("route-answer-sheets", "cancel");
    current = await until("the sheet gone", s => !s.sheet);
    assert.deepEqual(tabIds(current), [b, a, c], "cancel kept A");
    const before = current.taken.closeSurface;
    await perform("route-type", `${surfaceOf(current, a)}:exit`);
    current = await until("A closed after its shell exited", s => !tabIds(s).includes(a), 10_000);
    assert.equal(current.taken.closeSurface, before + 1);
    assert.equal(current.sheet, false, "a child exit never asks");
    assert.equal(current.selected, c, "the visible tab stayed");
    pass("7 hidden close", "live process: sheet, cancel kept the tab; shell exit in hidden A: router 1, tab closed, no prompt, C still shown");

    // The active tree's last surface closes through upstream and the empty tree closes the tab.
    result = await post("closeSurface", surfaceOf(current, c));
    assert.equal(result.router, 0);
    current = await until("C closed", s => !tabIds(s).includes(c));
    assert.deepEqual(tabIds(current), [b]);
    assert.equal(current.selected, b);
    pass("8 active close", "router 0 (upstream closed the node), the emptied tab closed, B selected");

    // Close others and to the right.
    for (const tab of [randomUUID(), randomUUID()].map(id => id.toUpperCase())) await perform("route-new-terminal", tab);
    current = await until("three tabs", s => s.tabs.length === 3 && s.tabs.every(tab => tab.surfaces.length === 1));
    const [first, second] = tabIds(current);
    result = await post("closeTabsToRight", surfaceOf(current, second));
    assert.equal(result.router, 1);
    assert.deepEqual(tabIds(result.after), [first, second]);
    result = await post("closeOtherTabs", surfaceOf(current, second));
    assert.equal(result.router, 1);
    assert.deepEqual(tabIds(result.after), [second]);
    for (const from of ["stock", "quick"] as const) {
      await noRoute("closeTabsToRight", from);
      await noRoute("closeOtherTabs", from);
    }
    assert.equal(stock(await state())!.visible, true);
    pass("9 close others and right", "workspace: router 1 each; stock and Quick Terminal: router 0, stock window still open");

    const counters = await call("debug.counters") as Record<string, number>;
    process.stdout.write(`counters ${JSON.stringify(Object.fromEntries(Object.entries(counters).filter(([key]) => key.startsWith("route."))))}\n`);

    // Close window, last: the stock window through upstream, then the workspace window through the router.
    current = await state();
    result = await post("closeWindow", stock(current)!.surfaces[0]);
    assert.equal(result.router, 0);
    await until("the stock window closed", s => !stock(s)?.visible);
    await noRoute("closeWindow", "quick");
    result = await post("closeWindow", surfaceOf(current, second));
    assert.equal(result.router, 1);
    assert.equal(result.after.windowVisible, false, "the workspace window closed");
    pass("10 close window", "stock: router 0, upstream closed it; Quick Terminal: router 0; workspace: router 1, window closed");
  });
});

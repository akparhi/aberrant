// ui: background
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { readdirSync, readFileSync } from "node:fs";
import { appendFile, mkdir, writeFile } from "node:fs/promises";
import { createConnection } from "node:net";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { withInstance } from "../scripts/harness";

type Snapshot = { selectedProject: string | null; projects: { id: string; selectedTab: string | null; tabs: { id: string }[] }[] };
type Notification = { tab: string; title: string; subtitle: string; body: string; onScreen: boolean };

const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail}\n`);

/** Each shell's tab token, keyed by tab id, from the env dumps the surface input writes. */
function tabTokens(reports: string) {
  const tokens = new Map<string, string>();
  for (const name of readdirSync(reports)) {
    const text = readFileSync(join(reports, name), "utf8");
    if (!text.endsWith("PROBE_END=1\n")) continue;
    const env = new Map(text.split("\n").map(line => line.match(/^(ABERRANT_TAB_ID|ABERRANT_TAB_TOKEN)=(.*)$/))
      .filter(match => match !== null).map(([, key, value]) => [key, value]));
    const [id, token] = [env.get("ABERRANT_TAB_ID"), env.get("ABERRANT_TAB_TOKEN")];
    if (id && token) tokens.set(id.toUpperCase(), token);
  }
  return tokens;
}

/** A control connection that says hello with a tab's token, the way the `aberrant` CLI does from inside the tab. */
async function asTab(socketPath: string, token: string) {
  const socket = createConnection(socketPath);
  const lines = createInterface({ input: socket })[Symbol.asyncIterator]();
  let id = 0;
  async function call(method: string, params: unknown, op?: { client: string; key: string }) {
    socket.write(JSON.stringify({ jsonrpc: "2.0", id: ++id, method, params, op }) + "\n");
    const { done, value } = await lines.next();
    assert.ok(!done, `${method} answered`);
    const reply = JSON.parse(value);
    assert.equal(reply.id, id, `${method} reply matches its request`);
    if (reply.error) throw new Error(`${method} failed with ${reply.error.code}`);
    return reply.result;
  }
  const hello = await call("hello", { protocol: 1, client: "p2-notify-present", token });
  assert.deepEqual(hello.capabilities, ["tab"], "the tab token gets the tab capability");
  return { call, close: () => socket.destroy() };
}

await withInstance({}, async instance => {
  const reports = join(instance.home, "reports");
  await mkdir(reports, { mode: 0o700 });
  const input = join(instance.home, "surface-input");
  await writeFile(input, ` unset HISTFILE; (umask 077; { /usr/bin/env; echo PROBE_END=1; } > ${reports}/shell-$$.env)\n`);
  await appendFile(join(instance.home, "config/config"), `input = path:${input}\n`);
  process.kill(instance.pid, "SIGUSR2");
  await Bun.sleep(1_000);

  await instance.withControl(async ({ call }) => {
    const perform = async (action: string, target = "") =>
      await call("debug.perform", { action, target }, { client: "p2-notify-present", key: randomUUID() });
    const notifications = async () => await perform("notifications") as Notification[];
    const shown = async () => {
      const snapshot = await call("debug.snapshot") as Snapshot;
      return snapshot.projects.find(project => project.id === snapshot.selectedProject)?.selectedTab ?? null;
    };

    const [a, b] = [randomUUID(), randomUUID()].map(id => id.toUpperCase());
    await perform("create-terminal", a);
    await perform("create-terminal", b);
    await perform("show", a);
    assert.equal(await shown(), a, "A is the shown tab");
    const deadline = Date.now() + 20_000;
    while (!tabTokens(reports).has(b)) {
      assert.ok(Date.now() < deadline, "timed out waiting for hidden tab B's shell to report its token");
      await Bun.sleep(100);
    }
    pass("0 setup", `A shown, B hidden, and B's shell holds its own tab token`);

    const tab = await asTab(instance.socketPath, tabTokens(reports).get(b)!);
    try {
      const op = { client: "aberrant-cli", key: randomUUID() };
      const params = { title: "Build finished", body: "All 12 tests passed" };
      assert.equal(await tab.call("notify", params, op), null);
      assert.equal(await tab.call("notify", params, op), null, "the retry with the same key answers like the first call");
      await Bun.sleep(300);
      const once = await notifications();
      assert.deepEqual(once.map(({ tab, title, body, onScreen }) => ({ tab, title, body, onScreen })),
        [{ tab: b, ...params, onScreen: true }], `one notification for B: ${JSON.stringify(once)}`);
      assert.equal(await shown(), a, "a notification does not change the shown tab");
      pass("1 one per key", "notify sent twice from hidden tab B with one key posts exactly one notification, A stays shown");
    } finally {
      tab.close();
    }

    assert.equal(await perform("click-notification", b), true, "B's notification is on screen to click");
    assert.equal(await shown(), b, "clicking B's notification shows B");
    assert.deepEqual((await notifications()).map(notification => notification.onScreen), [false],
      "presenting B withdraws its notification");
    assert.equal(await perform("click-notification", b), false, "a withdrawn notification cannot be clicked again");
    pass("2 present", "clicking B's notification selects B and withdraws the notification");
  });
});

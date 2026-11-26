// ui: background
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { readdirSync, readFileSync } from "node:fs";
import { appendFile, mkdir, writeFile } from "node:fs/promises";
import { createConnection } from "node:net";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { toolEnv } from "../scripts/env";
import { withInstance } from "../scripts/harness";

type State = { tabs: Record<string, { surfaces: unknown[] }> };
type TabVariables = { socket: string; id: string; token: string; todoTools: string; taskList: string | undefined };

const tabVariables = ["RESONANT_SOCKET", "RESONANT_TAB_ID", "RESONANT_TAB_TOKEN", "CLAUDE_CODE_ENABLE_TODO_TOOLS"];
const taskList = `p1-tab-env-${randomUUID()}`;
// The app inherits this environment, so the user's shell value must survive and the scenario's own runner must not leak in.
Object.assign(toolEnv, { CLAUDE_CODE_TASK_LIST_ID: taskList });
for (const name of tabVariables) delete (toolEnv as Record<string, string | undefined>)[name];

const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail}\n`);

/** The argv of every process under the app. macOS 27 hides other processes' environments, even from `ps -E`. */
function descendantArgv(appPid: number) {
  const all = Bun.spawnSync(["/bin/ps", "-A", "-ww", "-o", "pid=,ppid=,command="]).stdout.toString().split("\n")
    .map(line => line.trim().match(/^(\d+)\s+(\d+)\s+(.*)$/)).filter(row => row !== null);
  const under = new Set([appPid]);
  for (let grew = true; grew;) {
    grew = false;
    for (const [, pid, ppid] of all) if (under.has(Number(ppid)) && !under.has(Number(pid))) { under.add(Number(pid)); grew = true; }
  }
  return all.filter(([, pid]) => Number(pid) !== appPid && under.has(Number(pid))).map(([, , , argv]) => argv);
}

function variables(env: Map<string, string>): TabVariables | undefined {
  const [socket, id, token, todoTools] = tabVariables.map(name => env.get(name));
  if (!socket || !id || !token || !todoTools) return undefined;
  return { socket, id, token, todoTools, taskList: env.get("CLAUDE_CODE_TASK_LIST_ID") };
}

/** What each terminal's shell, keyed by tty, and each detached hook child reported about its own environment. */
function observe(reports: string) {
  const terminals = new Map<string, TabVariables>();
  const hooks: { ctty: string | undefined; variables: TabVariables | undefined }[] = [];
  for (const name of readdirSync(reports)) {
    const text = readFileSync(join(reports, name), "utf8");
    if (!text.endsWith("PROBE_END=1\n")) continue;
    const env = new Map(text.split("\n").map(line => line.match(/^([A-Za-z_][A-Za-z0-9_]*)=(.*)$/)).filter(m => m !== null)
      .map(([, key, value]) => [key, value]));
    if (name.startsWith("hook-")) hooks.push({ ctty: env.get("PROBE_CTTY"), variables: variables(env) });
    else { const found = variables(env); if (found) terminals.set(env.get("PROBE_TTY") ?? name, found); }
  }
  return { terminals, hooks };
}

async function until<T>(read: () => T, done: (value: T) => boolean, what: string, timeoutMs = 20_000) {
  const deadline = Date.now() + timeoutMs;
  for (;;) {
    const value = read();
    if (done(value)) return value;
    assert.ok(Date.now() < deadline, `timed out waiting for ${what}`);
    await Bun.sleep(100);
  }
}

/** The capabilities a fresh connection gets when it says hello with this token. */
async function helloAs(socketPath: string, token: string) {
  const socket = createConnection(socketPath);
  const lines = createInterface({ input: socket })[Symbol.asyncIterator]();
  const abort = setTimeout(() => socket.destroy(), 5_000);
  try {
    socket.write(JSON.stringify({ jsonrpc: "2.0", id: 1, method: "hello", params: { protocol: 1, client: "p1-tab-env", token } }) + "\n");
    const { done, value } = await lines.next();
    assert.ok(!done, "hello answered");
    return (JSON.parse(value).result?.capabilities ?? []) as string[];
  } finally {
    clearTimeout(abort);
    socket.destroy();
  }
}

await withInstance({}, async instance => {
  const log = Bun.spawn(["/usr/bin/log", "stream", "--level", "debug", "--style", "compact",
    "--predicate", `processID == ${instance.pid}`], { stdout: "pipe", stderr: "ignore" });
  const logText = new Response(log.stdout).text();

  // Every new surface types this into its shell. The shell reports its environment, then starts a child the way a
  // Claude hook runs, in a session of its own with no controlling terminal, which reports its environment too.
  const reports = join(instance.home, "reports");
  await mkdir(reports, { mode: 0o700 });
  const report = (extra: string) => `{ /usr/bin/env; echo ${extra}; echo PROBE_END=1; }`;
  const hook = `${report("PROBE_CTTY=$(/bin/ps -o tty= -p $$)")} > ${reports}/hook-$$.env`;
  const input = join(instance.home, "surface-input");
  await writeFile(input, ` unset HISTFILE; (umask 077; ${report("PROBE_TTY=$(tty)")} > ${reports}/shell-$$.env; ` +
    `/usr/bin/perl -MPOSIX -e 'if (fork) { wait; exit } setsid; exec @ARGV' /bin/sh -c '${hook}' </dev/null >/dev/null 2>&1 &)\n`);
  await appendFile(join(instance.home, "config/config"), `input = path:${input}\n`);
  process.kill(instance.pid, "SIGUSR2");
  await Bun.sleep(1_000);

  const replies: unknown[] = [];
  await instance.withControl(async ({ call }) => {
    const perform = async (action: string, target = "") => {
      const state = await call("debug.perform", { action, target }, { client: "p1-tab-env", key: randomUUID() }) as State;
      replies.push(state);
      return state;
    };
    const seen = () => observe(reports);
    const [first, second] = [randomUUID().toUpperCase(), randomUUID().toUpperCase()];
    await perform("create-terminal", first);
    await perform("show", first);
    const tab = await until(seen, now => [...now.terminals.values()].some(v => v.id === first), "the first terminal's shell");
    const own = [...tab.terminals.values()].find(v => v.id === first)!;
    assert.equal(own.socket, instance.socketPath, "RESONANT_SOCKET names the control socket");
    assert.equal(own.todoTools, "1", "CLAUDE_CODE_ENABLE_TODO_TOOLS is 1");
    assert.equal(own.taskList, taskList, "CLAUDE_CODE_TASK_LIST_ID from the user's shell reaches the tab unchanged");
    assert.deepEqual(await helloAs(instance.socketPath, own.token), ["tab"], "the tab token gets the tab capability");
    pass("tab", `shell of ${first.slice(0, 8)} has the socket, its id, a live token, todo tools on and the user's task list`);

    const split = await perform("split-right");
    assert.equal(split.tabs[first]?.surfaces.length, 2, "the split joined the first tab");
    const both = await until(seen, now => [...now.terminals.values()].filter(v => v.id === first).length === 2, "the split's shell");
    const inTab = [...both.terminals.values()].filter(v => v.id === first);
    assert.ok(inTab.every(v => v.token === own.token && v.socket === own.socket && v.todoTools === "1" && v.taskList === taskList),
      "the split carries the tab's variables and the same token");
    assert.deepEqual(await helloAs(instance.socketPath, own.token), ["tab"], "the split did not revoke the tab's token");
    pass("split", "the split's shell has the tab's id, the same live token, todo tools on and the user's task list");

    const hooks = await until(() => seen().hooks, found => found.length >= 2, "a hook child in each terminal");
    assert.ok(hooks.every(child => child.ctty === "??"), `hook children have no controlling terminal (${hooks.map(child => child.ctty)})`);
    assert.ok(hooks.every(child => child.variables?.id === first && child.variables.token === own.token &&
      child.variables.todoTools === "1" && child.variables.taskList === taskList), "every hook child inherits the tab variables");
    pass("hook child", `${hooks.length} children with no controlling terminal carry the tab's variables`);

    await perform("create-terminal", second);
    await perform("show", second);
    const other = await until(seen, now => [...now.terminals.values()].some(v => v.id === second), "the second terminal's shell");
    const theirs = [...other.terminals.values()].find(v => v.id === second)!;
    assert.notEqual(theirs.token, own.token, "each tab has its own token");
    assert.deepEqual(await helloAs(instance.socketPath, theirs.token), ["tab"]);
    assert.deepEqual(await helloAs(instance.socketPath, own.token), ["tab"], "a new tab leaves the first tab's token live");
    pass("second tab", "a second tab gets its own id and token");

    replies.push(await call("debug.snapshot"));
    const tokens = [own.token, theirs.token];
    const argv = descendantArgv(instance.pid).join("\n");
    assert.ok(tokens.every(token => !argv.includes(token)), "no token in any process's argv");
    const replyText = JSON.stringify(replies);
    assert.ok(tokens.every(token => !replyText.includes(token)), "no token in the snapshot or the debug state");
    await Bun.sleep(500);
    log.kill();
    const logged = await logText;
    assert.ok(logged.length > 0, "the log stream captured the app");
    assert.ok(tokens.every(token => !logged.includes(token)), "no token in the app's log");
    pass("no leak", `no token in argv, ${replies.length} debug replies or ${logged.split("\n").length} log lines`);
  });
});

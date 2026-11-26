// ui: background
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { appendFile, mkdir, rename, writeFile } from "node:fs/promises";
import { dirname, join } from "node:path";
import { repoRoot } from "../scripts/env";
import { withInstance } from "../scripts/harness";

type Prompt = { message: string; detail: string } | null;
type HostState = { active: string | null; windowVisible: boolean; windowNumber: number; tabs: Record<string, { surfaces: { pid: number }[] }> };
type Snapshot = { projects: { id: string; tabs: { id: string; kind: string }[] }[] };

const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail.replaceAll("\n", " | ")}\n`);
const op = () => ({ client: "p1-close-quit", key: randomUUID() });

async function until<T>(read: () => Promise<T>, done: (value: T) => boolean, what: string, timeoutMs = 10_000) {
  const deadline = Date.now() + timeoutMs;
  for (;;) {
    const value = await read();
    if (done(value)) return value;
    if (Date.now() > deadline) throw new Error(`Timed out waiting for ${what}: ${JSON.stringify(value)}`);
    await Bun.sleep(100);
  }
}

await withInstance({}, async instance => {
  // The fixture turns close confirmation off; Ghostty's own liveness check only reports a running process with it on.
  await appendFile(join(instance.home, "config/config"), "confirm-close-surface = true\n");
  process.kill(instance.pid, "SIGUSR2");

  const projectsDir = join(instance.home, "projects");
  for (const name of ["alpha", "beta", "gamma"]) await mkdir(join(projectsDir, name), { recursive: true });
  await writeFile(join(projectsDir, "alpha/notes.md"), "# notes\n");
  const project = (name: string) => ({ name, cwd: join(projectsDir, name), color: "blue" });
  const configFile = join(instance.home, "config/resonant.json");
  // Written by rename, as editors save, so the watcher never reads a half-written file.
  const writeConfig = async (names: string[]) => {
    await writeFile(`${configFile}.tmp`, JSON.stringify({ projects: names.map(project) }));
    await rename(`${configFile}.tmp`, configFile);
  };
  await writeConfig(["alpha", "beta"]);

  await instance.withControl(async ({ call }) => {
    const perform = async (action: string, target = "") => await call("debug.perform", { action, target }, op());
    const snapshot = async () => (await call("debug.snapshot")) as Snapshot;
    const prompt = async () => (await perform("close-prompt")) as Prompt;
    const answer = async (choice: "confirm" | "cancel") => {
      await perform("answer-close-prompt", choice);
      await until(prompt, value => value === null, "the prompt to close");
    };
    const tabsOf = (state: Snapshot, id: string) => state.projects.find(entry => entry.id === id)?.tabs.map(tab => tab.id);

    await until(snapshot, state => state.projects.length === 2, "alpha and beta to load from resonant.json");
    const newTerminal = async () => ((await call("workspace.tab.new", { project_id: "alpha" }, op())) as { tab_id: string }).tab_id;
    const agent = await newTerminal();
    const shell = await newTerminal();
    const host = await perform("state") as HostState;
    assert.equal(host.active?.toUpperCase(), shell.toUpperCase(), "the second terminal is active, so the first is hidden");

    const liveTabs = async () => ((await perform("live-tabs")) as string[]).map(id => id.toUpperCase());
    await until(liveTabs, live => live.length === 0, "both shells to reach their prompt (shell integration marks it)", 20_000);
    await until(() => perform("type", `${agent}:sleep 600\\r`), typed => typed === true, "text to reach the hidden tab");
    const sleeping = await until(async () => {
      const state = await perform("state") as HostState;
      const pid = Object.entries(state.tabs).find(([id]) => id.toUpperCase() === agent.toUpperCase())?.[1].surfaces[0]?.pid ?? 0;
      const command = pid ? Bun.spawnSync(["/bin/ps", "-o", "comm=", "-p", String(pid)]).stdout.toString().trim() : "";
      return { pid, command };
    }, value => value.command.endsWith("sleep"), "sleep to run in the hidden tab");
    assert.deepEqual(await until(liveTabs, live => live.length > 0, "the hidden tab to count as live"), [agent.toUpperCase()],
      "only the hidden tab running sleep is live");

    let shown = (await perform("click-close")) as Prompt;
    assert.equal(shown?.message, "Close Resonant?", "closing the window asks about the hidden process");
    assert.match(shown!.detail, /^alpha: 1 running process\n/);
    pass("close, hidden live process", shown!.detail);
    const shot = join(repoRoot, ".tmp/verify/p1-09c/close-prompt.png");
    await mkdir(dirname(shot), { recursive: true });
    await Bun.sleep(500);
    const windowNumber = String(((await perform("state")) as HostState).windowNumber);
    assert.equal(Bun.spawnSync(["/usr/sbin/screencapture", "-x", "-o", "-l", windowNumber, shot]).exitCode, 0);
    process.stdout.write(`Capture: ${shot}\n`);
    await answer("cancel");
    assert.equal(((await perform("state")) as HostState).windowVisible, true, "cancel keeps the window open");

    await perform("quit");
    shown = await until(prompt, value => value !== null, "the quit prompt");
    assert.equal(shown?.message, "Quit Resonant?", "quitting asks about the hidden process");
    assert.match(shown!.detail, /^alpha: 1 running process\n/);
    pass("terminate, hidden live process", shown!.detail);
    await answer("cancel");
    assert.ok(await instance.windowCount() >= 1, "cancel keeps the app running with its window");

    process.kill(sleeping.pid, "SIGKILL");
    const document = await perform("open-unsaved-document", "alpha");
    assert.equal(typeof document, "string", "an unsaved document opens in alpha");

    await until(liveTabs, live => live.length === 0, "the killed process to leave the plan");
    shown = (await perform("click-close")) as Prompt;
    assert.equal(shown?.message, "Close Resonant?", "closing the window asks about the unsaved document");
    assert.match(shown!.detail, /^alpha: 1 unsaved document\n/);
    pass("close, unsaved document", shown!.detail);
    await answer("cancel");

    await perform("quit");
    shown = await until(prompt, value => value !== null, "the quit prompt");
    assert.equal(shown?.message, "Quit Resonant?");
    assert.match(shown!.detail, /^alpha: 1 unsaved document\n/);
    pass("terminate, unsaved document", shown!.detail);
    await answer("cancel");

    const before = tabsOf(await snapshot(), "alpha");
    await writeConfig(["beta"]);
    shown = await until(prompt, value => value !== null, "the reload prompt");
    assert.equal(shown?.message, "Remove projects from Resonant?", "a reload that drops alpha asks first");
    assert.match(shown!.detail, /^alpha: 1 unsaved document\n/);
    assert.deepEqual(tabsOf(await snapshot(), "alpha"), before, "the reload waits for the answer");
    await answer("cancel");
    const kept = await snapshot();
    assert.deepEqual(tabsOf(kept, "alpha"), before, "cancel keeps alpha and its tabs");
    assert.ok(kept.projects.some(entry => entry.id === "beta"), `beta stays loaded: ${JSON.stringify(kept.projects.map(entry => entry.id))}`);
    pass("reload, cancel", `alpha kept with ${before?.length} tabs`);

    await writeConfig(["beta", "gamma"]);
    shown = await until(prompt, value => value !== null, "the second reload prompt");
    await answer("confirm");
    const applied = await until(snapshot, state => !state.projects.some(entry => entry.id === "alpha"), "alpha to go");
    assert.deepEqual(applied.projects.map(entry => entry.id), ["beta", "gamma"], "confirm applies the reload");
    pass("reload, confirm", "alpha removed, beta and gamma loaded");
  });
});

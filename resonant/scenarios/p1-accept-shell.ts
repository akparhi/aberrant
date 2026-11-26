// ui: background
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { readdirSync, readFileSync, realpathSync } from "node:fs";
import { appendFile, chmod, mkdir, rename, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { repoRoot } from "../scripts/env";
import { withInstance } from "../scripts/harness";

// The P1 exit criterion with the user's fixture: five projects load in order, each project shows its own tab set,
// and a plain tab and a launcher tab start in the selected project's directory. Launchers point at a stub, so a
// wired launcher never starts a real agent here.

type Snapshot = { selectedProject: string | null;
  projects: { id: string; name: string; selectedTab: string | null; tabs: { id: string; kind: string; launcher?: string | null }[] }[] };
type State = { active: string | null; tabs: Record<string, { surfaces: { visible: boolean }[] }> };

const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail}\n`);
const op = () => ({ client: "p1-accept-shell", key: randomUUID() });
const fixtureDir = join(repoRoot, "resonant/fixtures/user");
const fixture = {
  ...JSON.parse(readFileSync(join(fixtureDir, "resonant.json"), "utf8")) as { projects: { name: string; cwd: string }[] },
  launchers: [...readFileSync(join(fixtureDir, "config"), "utf8").matchAll(/^resonant-launcher = name:(\w+),/gm)]
    .map(([, name]) => ({ name })),
};

async function until<T>(read: () => Promise<T> | T, done: (value: T) => boolean, what: string, timeoutMs = 15_000) {
  const deadline = Date.now() + timeoutMs;
  for (;;) {
    const value = await read();
    if (done(value)) return value;
    assert.ok(Date.now() < deadline, `timed out waiting for ${what}: ${JSON.stringify(value)}`);
    await Bun.sleep(100);
  }
}

await withInstance({}, async instance => {
  const reports = join(instance.home, "reports");
  await mkdir(reports, { mode: 0o700 });
  // Every new shell reports its tab and directory. The stub launcher reports the same if a launcher ever runs it.
  const input = join(instance.home, "surface-input");
  await writeFile(input, ` unset HISTFILE; printf '%s\\n' "$PWD" > ${reports}/shell-$RESONANT_TAB_ID-$$\n`);
  const stub = join(instance.home, "stub-agent");
  await writeFile(stub, `#!/bin/sh\nprintf '%s\\n' "$PWD" > ${reports}/agent-$RESONANT_TAB_ID\nexec /bin/sleep 86400\n`);
  await chmod(stub, 0o755);
  const launchers = fixture.launchers.map(({ name }) => `resonant-launcher = name:${name},run:"${stub}"\n`).join("");
  await appendFile(join(instance.home, "config/config"), `input = path:${input}\n${launchers}`);
  process.kill(instance.pid, "SIGUSR2");

  const projects = join(instance.home, "config/resonant.json");
  // Project folders live inside the isolated home, so the scenario never needs the user's real folders.
  const roots = fixture.projects.map(project => join(instance.home, "projects", project.name));
  for (const root of roots) await mkdir(root, { recursive: true });
  const placed = fixture.projects.map((project, index) => ({ ...project, cwd: roots[index] }));
  await writeFile(`${projects}.tmp`, JSON.stringify({ projects: placed }));
  await rename(`${projects}.tmp`, projects);
  const report = (prefix: string, tab: string) => readdirSync(reports).filter(name => name.startsWith(`${prefix}-${tab}`))
    .map(name => readFileSync(join(reports, name), "utf8").trim()).find(Boolean);

  await instance.withControl(async ({ call }) => {
    const snapshot = async () => await call("debug.snapshot") as Snapshot;
    const state = async () => await call("debug.perform", { action: "state", target: "" }, op()) as State;
    const loaded = await until(snapshot, value => value.projects.length === fixture.projects.length, "the fixture's projects");
    assert.deepEqual(loaded.projects.map(project => project.name), fixture.projects.map(project => project.name));
    assert.ok(loaded.selectedProject, "a project is selected at launch");
    pass("projects", `${loaded.projects.map(project => project.name).join(", ")} load in order, ${loaded.selectedProject} selected`);

    const [first, second] = loaded.projects;
    const newTab = async (project: string, launcher?: string) =>
      ((await call("workspace.tab.new", { project_id: project, ...(launcher ? { launcher } : {}) }, op())) as { tab_id: string }).tab_id.toUpperCase();
    await call("workspace.project.select", { project_id: first.id }, op());
    const firstTabs = [await newTab(first.id), await newTab(first.id)];
    await call("workspace.project.select", { project_id: second.id }, op());
    const secondTabs = [await newTab(second.id)];

    await call("workspace.project.select", { project_id: first.id }, op());
    let host = await state();
    let shown = await snapshot();
    assert.equal(shown.selectedProject, first.id);
    assert.deepEqual(shown.projects.find(project => project.id === first.id)!.tabs.map(tab => tab.id.toUpperCase()), firstTabs);
    assert.ok(firstTabs.includes(host.active?.toUpperCase() ?? ""), `selecting ${first.name} shows one of its tabs`);
    await call("workspace.project.select", { project_id: second.id }, op());
    host = await state();
    shown = await snapshot();
    assert.equal(host.active?.toUpperCase(), secondTabs[0], `selecting ${second.name} shows its tab`);
    assert.ok(firstTabs.every(tab => host.tabs[tab]?.surfaces.every(surface => !surface.visible)), `${first.name}'s tabs are hidden`);
    await call("workspace.project.select", { project_id: first.id }, op());
    host = await state();
    assert.equal(host.active?.toUpperCase(), firstTabs[1], `${first.name} comes back on the tab it had selected`);
    pass("project tab sets", `${first.name} shows its 2 tabs, ${second.name} its 1, and switching back restores ${first.name}'s selection`);

    // The directory and launcher checks report every miss before failing, so one run names each gap.
    const misses: string[] = [];
    const check = (ok: boolean, name: string, detail: string) => {
      process.stdout.write(`${ok ? "PASS" : "FAIL"} ${name}: ${detail}\n`);
      if (!ok) misses.push(name);
    };
    const cwd = realpathSync(roots[0]);
    const plain = realpathSync((await until(() => report("shell", firstTabs[0]), Boolean, "the first tab's shell report"))!);
    check(plain === cwd, "tab directory", `a new tab in ${first.name} starts in ${plain}, expected ${cwd}`);

    for (const launcher of fixture.launchers) {
      const tab = await newTab(first.id, launcher.name.toLowerCase());
      const saved = (await snapshot()).projects.find(project => project.id === first.id)!.tabs.some(entry => entry.id.toUpperCase() === tab);
      assert.ok(saved, `${launcher.name} opened a tab in ${first.name}`);
      const ran = await until(() => report("agent", tab), Boolean, `${launcher.name}'s command`, 10_000).catch(() => undefined);
      check(ran !== undefined && realpathSync(ran) === cwd, `launcher ${launcher.name}`,
        ran === undefined ? "the tab opened but its launcher command never ran" : `its command ran in ${realpathSync(ran)}, expected ${cwd}`);
    }
    assert.deepEqual(misses, [], "every tab starts in the project's directory and every launcher runs its command");
  });
});

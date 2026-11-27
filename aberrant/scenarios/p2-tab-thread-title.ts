// ui: background
import assert from "node:assert/strict";
import { existsSync, mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { repoRoot, toolEnv } from "../scripts/env";
import { withInstance } from "../scripts/harness";
import { configure, findTab, pass, workspace } from "./p2-accept-fixture";

type State = { tabs: Record<string, { surfaces: { pid: number }[] }> };

const project = "titles";
const evidence = join(repoRoot, ".tmp/verify/tab-thread-title");
const shot = join(evidence, "strip.png");
/** OSC 2 from a shell `printf`, so the config line stays ASCII; `\342\234\263` is UTF-8 for `✳`. */
const setTitle = (title: string) => `printf '\\033]2;${title}\\007'`;

function ttyOf(pid: number) {
  const tty = Bun.spawnSync(["/bin/ps", "-o", "tty=", "-p", String(pid)]).stdout.toString().trim();
  return tty && tty !== "??" ? `/dev/${tty}` : null;
}

function captureWindow(pid: number) {
  mkdirSync(evidence, { recursive: true });
  const largest = `import CoreGraphics
let all = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as! [[String: Any]]
let area = { (w: [String: Any]) -> Double in let b = w["kCGWindowBounds"] as! [String: Double]; return b["Width"]! * b["Height"]! }
let mine = all.filter { ($0["kCGWindowOwnerPID"] as? Int) == ${pid} && ($0["kCGWindowLayer"] as? Int) == 0 }
print(mine.max { area($0) < area($1) }!["kCGWindowNumber"]!)`;
  const window = Bun.spawnSync(["/usr/bin/swift", "-e", largest], { env: toolEnv }).stdout.toString().trim();
  assert.match(window, /^\d+$/, "found the workspace window");
  const capture = Bun.spawnSync(["/usr/sbin/screencapture", "-x", "-o", "-l", window, shot]);
  assert.ok(capture.exitCode === 0 && existsSync(shot), `screencapture wrote ${shot}`);
}

await withInstance({}, async instance => {
  const projectDir = join(instance.home, "project");
  mkdirSync(projectDir);
  await instance.withControl(async ({ call }) => {
    const ws = workspace(call, "p2-tab-thread-title");
    await configure(instance.home, {
      projects: [{ name: project, cwd: projectDir, color: "green" }],
      launchers: [
        { name: "Claude", run: `${setTitle("\\342\\234\\263 Plan the tab titles")}; exec sleep 600`, mode: "exec" },
        { name: "Codex", run: `${setTitle("review")}; exec sleep 600`, mode: "exec" },
      ],
    }, ws, project);
    const until = (what: string, tab: string, expected: string) =>
      ws.until(what, snapshot => (findTab(snapshot, tab) as { title?: string }).title === expected, 10_000);

    const claude = await ws.newTab(project, "claude");
    const codex = await ws.newTab(project, "codex");
    const shell = await ws.newTab(project);
    await until("Claude's label", claude, "Claude · Plan the tab titles");
    await until("Codex's label", codex, "Codex · review");
    pass("1 launcher title", "an exec launcher's OSC 2 title shows as `Claude · Plan the tab titles`, the `✳` dropped");

    const deadline = Date.now() + 10_000;
    let tty: string | null = null;
    while (!tty && Date.now() < deadline) {
      const state = await ws.perform("state") as State;
      const pid = state.tabs[shell]?.surfaces[0]?.pid;
      tty = pid ? ttyOf(pid) : null;
      if (!tty) await Bun.sleep(50);
    }
    assert.ok(tty, "the plain tab's shell has a tty");
    await Bun.sleep(1_500);
    writeFileSync(tty, "\x1b]2;⠂ notes\x07");
    await until("the shell tab's title", shell, "notes");
    pass("2 shell title", `a plain tab on ${tty} shows its OSC 2 title bare, spinner glyph dropped`);

    await ws.selectTab(claude);
    await Bun.sleep(1_000);
    captureWindow(instance.pid);
    pass("3 capture", `tab strip saved to ${shot}`);
  });
});

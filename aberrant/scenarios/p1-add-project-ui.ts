import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { repoRoot, toolEnv } from "../scripts/env";
import { withInstance } from "../scripts/harness";

// The sidebar's + opens the add-project popover over folders beside the configured project, in an isolated home.
// Choosing a folder adds it to aberrant.json and selects it; choosing a listed project only selects it.
// Driven through accessibility. The field's focus needs the app frontmost: the scenario activates it for that one step
// and hands focus back. Esc is not checked: synthetic key events did not reach the fixture, even posted to its pid.

const uiLock = `/tmp/aberrant-ui-${process.getuid?.()}.lock`;
const evidence = join(repoRoot, ".tmp/verify/add-project");

const axProbe = String.raw`
import AppKit
import ApplicationServices

let args = CommandLine.arguments
let pid = Int32(args[2])!
let app = AXUIElementCreateApplication(pid)

func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
}
func string(_ element: AXUIElement, _ key: String) -> String { attribute(element, key) as? String ?? "" }
func children(_ element: AXUIElement) -> [AXUIElement] { attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
func all(_ element: AXUIElement, _ match: (AXUIElement) -> Bool) -> [AXUIElement] {
    (match(element) ? [element] : []) + children(element).flatMap { all($0, match) }
}
let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
func find(_ match: (AXUIElement) -> Bool) -> [AXUIElement] { windows.flatMap { all($0, match) } }
func role(_ element: AXUIElement, _ name: String) -> Bool { string(element, kAXRoleAttribute) == name }
let search = find { role($0, kAXTextFieldRole) && string($0, kAXDescriptionAttribute) == "Search projects" }.first
/// The popover's rows: buttons whose description carries a path, as each row's label does.
func rows() -> [AXUIElement] {
    find { element in
        let label = string(element, kAXDescriptionAttribute)
        return role(element, kAXButtonRole) && (label.contains(", /") || label.contains(", ~/"))
    }
}
func press(_ element: AXUIElement?) {
    guard let element, AXUIElementPerformAction(element, kAXPressAction as CFString) == .success else { exit(4) }
}

switch args[1] {
case "state":
    let state: [String: Any] = [
        "open": search != nil,
        "focused": search.map { (attribute($0, kAXFocusedAttribute) as? Bool) ?? false } ?? false,
        "rows": rows().map { string($0, kAXDescriptionAttribute) },
    ]
    print(String(decoding: try! JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]), as: UTF8.self))
case "add":
    press(find { role($0, kAXButtonRole) && string($0, kAXDescriptionAttribute) == "Add Project" }.first)
case "row":
    press(rows().first { string($0, kAXDescriptionAttribute).hasPrefix(args[3] + ",") })
case "activate":
    print(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0)
    AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    for window in windows { AXUIElementPerformAction(window, kAXRaiseAction as CFString) }
case "restore":
    AXUIElementSetAttributeValue(AXUIElementCreateApplication(Int32(args[3])!), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
default:
    exit(3)
}
`;

type Popover = { open: boolean; focused: boolean; rows: string[] };
type Snapshot = { projects: { id: string; name: string }[]; selectedProject: string | null };

const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail}\n`);

async function until<T>(what: string, read: () => T | Promise<T>, ok: (value: T) => boolean, timeoutMs = 5_000) {
  const deadline = Date.now() + timeoutMs;
  for (;;) {
    const value = await read();
    if (ok(value)) return value;
    if (Date.now() > deadline) throw new Error(`Timed out waiting for ${what}: ${JSON.stringify(value)}`);
    await Bun.sleep(50);
  }
}

async function main(probe: string) {
  mkdirSync(evidence, { recursive: true });
  await withInstance({}, async instance => {
    const config = join(instance.home, "config");
    const parent = join(instance.home, "projects");
    for (const name of ["alpha", "beta", "gamma"]) mkdirSync(join(parent, name), { recursive: true });
    const listFile = join(config, "aberrant.json");
    writeFileSync(listFile, JSON.stringify({ projects: [{ name: "alpha", cwd: join(parent, "alpha") }] }));

    const ax = (...args: string[]) => {
      const run = Bun.spawnSync([probe, args[0], String(instance.pid), ...args.slice(1)], { env: toolEnv });
      assert.equal(run.exitCode, 0, `ax ${args.join(" ")} exited ${run.exitCode}: ${run.stderr}`);
      return run.stdout.toString();
    };
    const popover = () => JSON.parse(ax("state")) as Popover;

    await instance.withControl(async ({ call }) => {
      const perform = async (action: string, target = "") =>
        await call("debug.perform", { action, target }, { client: "p1-add-project", key: randomUUID() });
      const snapshot = async () => await call("debug.snapshot") as Snapshot;
      const capture = async (name: string) => {
        const { windowNumber } = await perform("state") as { windowNumber: number };
        const shot = join(evidence, `${name}.png`);
        const run = Bun.spawnSync(["/usr/sbin/screencapture", "-x", "-o", "-l", String(windowNumber), shot]);
        assert.equal(run.exitCode, 0, run.stderr.toString());
        return shot;
      };

      await until("alpha to load", snapshot, state => state.projects.length === 1);
      await perform("create-terminal", randomUUID().toUpperCase());

      ax("add");
      const shown = await until("the popover", popover, state => state.open && state.rows.length === 3);
      assert.deepEqual(shown.rows.map(row => row.split(",")[0]), ["alpha", "beta", "gamma"]);
      assert.ok(shown.rows[0].endsWith(", open") && !shown.rows[1].endsWith(", open"), `rows ${JSON.stringify(shown.rows)}`);
      pass("open", `+ shows alpha (open) and the candidate folders beta and gamma; field focused: ${shown.focused}`);
      const openShot = await capture("popover-open");

      const before = readFileSync(listFile, "utf8");
      ax("row", "alpha");
      await until("the popover to close on alpha", popover, state => !state.open);
      assert.equal(readFileSync(listFile, "utf8"), before, "choosing a listed project leaves aberrant.json alone");
      pass("listed project", "choosing alpha selects it and writes nothing");

      const previous = ax("activate").trim();
      try {
        await Bun.sleep(300);
        ax("add");
        const focused = await until("the search field to take focus", popover, state => state.open && state.focused);
        pass("focus", `opened while frontmost, the search field has focus: ${focused.focused}`);
        ax("add");
        await until("+ to close the popover", popover, state => !state.open);
      } finally {
        if (previous !== "0") ax("restore", previous);
      }
      pass("toggle", "a second press on + closes the popover");

      // Straight after focus moves back to the previous app, AX can briefly miss the + button.
      await until("+ to accept a press", () => Bun.spawnSync([probe, "add", String(instance.pid)]).exitCode, code => code === 0);
      await until("the popover for gamma", popover, state => state.open);
      ax("row", "gamma");
      const added = await until("gamma to be added and selected", snapshot,
        state => state.selectedProject === "gamma" && state.projects.some(project => project.id === "gamma"));
      const listed = JSON.parse(readFileSync(listFile, "utf8")) as { projects: { name: string; cwd: string }[] };
      assert.deepEqual(listed.projects.map(project => project.name), ["alpha", "gamma"]);
      assert.equal(listed.projects[1].cwd, join(parent, "gamma"));
      assert.equal((await popover()).open, false, "the popover closes after adding");
      pass("add", `gamma appended to aberrant.json and selected; projects ${added.projects.map(p => p.id).join(", ")}`);
      const addedShot = await capture("added");

      writeFileSync(join(evidence, "p1-add-project.json"), JSON.stringify({ shown, listed, openShot, addedShot }, null, 2));
    });
  });
  process.stdout.write(`p1-add-project-ui: evidence in ${evidence}\n`);
}

if (process.env.ABERRANT_UI_LOCKED !== "1") {
  const locked = Bun.spawn(["/usr/bin/lockf", "-k", uiLock, process.execPath, import.meta.path], {
    env: { ...process.env, ABERRANT_UI_LOCKED: "1" }, stdout: "inherit", stderr: "inherit",
  });
  process.exitCode = await locked.exited;
} else {
  const scratch = mkdtempSync("/tmp/rsn-add-project-");
  try {
    const source = join(scratch, "ax.swift");
    writeFileSync(source, axProbe);
    const probe = join(scratch, "ax");
    const build = Bun.spawnSync(["/usr/bin/swiftc", "-O", "-o", probe, source], { env: toolEnv });
    if (!build.success) throw new Error(`ax probe did not compile:\n${build.stderr}`);
    await main(probe);
  } catch (error) {
    console.error(error instanceof Error ? error.message : "Scenario failed");
    process.exitCode = 1;
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
}

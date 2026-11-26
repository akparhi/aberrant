import { appendFileSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { repoRoot, toolEnv } from "../scripts/env";
import { withInstance } from "../scripts/harness";
import { builtApp } from "../scripts/launch";

// Reads the menu bar through accessibility, then appends resonant keys and a Ghostty keybind on ⌥⌘K to the resonant
// config and reloads with SIGUSR2, because the harness places only the base fixture before launch.
// The same reload plants keybinds on the launchers' shortcuts in the files Ghostty's own lookup reads, inside the
// isolated home. The app must not read them, so a collision on ⇧⌘C, ⇧⌘X or ⌘9 would mean the user's config leaks in.

const uiLock = `/tmp/resonant-ui-${process.getuid?.()}.lock`;

// Bun escapes non-ASCII inside String.raw, so the glyphs use Swift's \u{} form.
const menuProbe = String.raw`
import ApplicationServices
import Foundation

let pid = Int32(CommandLine.arguments[1])!

func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
}

func children(_ element: AXUIElement) -> [AXUIElement] {
    attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
}

func shortcut(_ item: AXUIElement) -> String {
    guard let key = attribute(item, "AXMenuItemCmdChar") as? String, !key.isEmpty else { return "" }
    let mods = attribute(item, "AXMenuItemCmdModifiers") as? Int ?? 0
    return (mods & 4 != 0 ? "\u{2303}" : "") + (mods & 2 != 0 ? "\u{2325}" : "") + (mods & 1 != 0 ? "\u{21E7}" : "") +
        (mods & 8 == 0 ? "\u{2318}" : "") + key.uppercased()
}

func collect(_ element: AXUIElement, into items: inout [String: String]) {
    for child in children(element) {
        if attribute(child, kAXRoleAttribute) as? String == kAXMenuItemRole, children(child).isEmpty,
           let title = attribute(child, kAXTitleAttribute) as? String, !title.isEmpty {
            items[title] = shortcut(child)
        }
        collect(child, into: &items)
    }
}

guard let menuBar = attribute(AXUIElementCreateApplication(pid), kAXMenuBarAttribute) else { exit(2) }
var menus: [String: [String: String]] = [:]
for top in children(menuBar as! AXUIElement) {
    guard let title = attribute(top, kAXTitleAttribute) as? String, !title.isEmpty else { continue }
    var items: [String: String] = [:]
    collect(top, into: &items)
    menus[title] = items
}
let data = try! JSONSerialization.data(withJSONObject: menus, options: [.sortedKeys])
print(String(decoding: data, as: UTF8.self))
`;

/** Menu item title to its key equivalent in glyphs, or "" when it has none. */
type Menu = Record<string, string>;
type MenuBar = Record<string, Menu>;

const builtInTitles = [
  "New Terminal", "Close Tab", "Close Other Tabs", "Close Tabs to the Right", "Next Tab", "Previous Tab",
  "Next Project", "Previous Project", "Toggle Sidebar", "Toggle Panel", "Show Files", "Show Changes",
  "Cycle Theme", "Toggle Command Palette",
];
const positions = [1, 2, 3, 4, 5, 6, 7, 8, 9];
const defaultKeys: Menu = {
  "Launch Claude": "⇧⌘C",
  "Launch Codex": "⇧⌘X",
  "Show Files": "⇧⌘E",
  "Show Changes": "⇧⌘D",
  "Cycle Theme": "⌥⌘K",
  ...Object.fromEntries(positions.map(n => [`Project ${n}`, `⌘${n}`])),
  ...Object.fromEntries(positions.map(n => [`Tab ${n}`, `⌥⌘${n}`])),
};

function expectedMenu(launchers: string[], overrides: Menu): Menu {
  const titles = [...builtInTitles, ...launchers.map(name => `Launch ${name}`),
    ...positions.map(n => `Project ${n}`), ...positions.map(n => `Tab ${n}`)];
  const keys = { ...defaultKeys, ...overrides };
  return Object.fromEntries(titles.sort().map(title => [title, keys[title] ?? ""]));
}

function compileProbe(scratch: string) {
  const source = join(scratch, "menu-probe.swift");
  const binary = join(scratch, "menu-probe");
  writeFileSync(source, menuProbe);
  const result = Bun.spawnSync(["/usr/bin/swiftc", "-O", "-o", binary, source], { env: toolEnv });
  if (!result.success) throw new Error(`Menu probe did not compile:\n${result.stderr}`);
  return binary;
}

function readMenuBar(probe: string, pid: number): MenuBar {
  const result = Bun.spawnSync([probe, String(pid)], { timeout: 10_000 });
  if (!result.success) return {};
  return JSON.parse(result.stdout.toString());
}

async function waitForMenuBar(probe: string, pid: number, ready: (bar: MenuBar) => boolean) {
  let bar: MenuBar = {};
  for (let attempt = 0; attempt < 100 && !ready(bar); attempt++) {
    if (attempt > 0) await Bun.sleep(100);
    bar = readMenuBar(probe, pid);
  }
  return bar;
}

function check(ok: boolean, label: string) {
  process.stdout.write(`${ok ? "ok  " : "FAIL"} ${label}\n`);
  return ok;
}

function checkKeys(label: string, menu: Menu = {}, expected: Menu) {
  const actual = Object.fromEntries(Object.keys(menu).sort().map(title => [title, menu[title]]));
  const ok = check(Bun.deepEquals(actual, expected),
    `${label}: ${Object.keys(actual).length} Workspace items, ${Object.values(actual).filter(Boolean).length} with keys`);
  for (const title of new Set([...Object.keys(actual), ...Object.keys(expected)])) {
    if (actual[title] !== expected[title]) {
      process.stdout.write(`     ${title}: menu "${actual[title] ?? "(missing)"}", expected "${expected[title] ?? "(none)"}"\n`);
    }
  }
  return ok;
}

async function menuLog(pid: number, wanted: string[]) {
  let messages: string[] = [];
  for (let attempt = 0; attempt < 20; attempt++) {
    const result = Bun.spawnSync(["/usr/bin/log", "show", "--last", "5m", "--style", "ndjson", "--predicate",
      `subsystem == "resonant" AND category == "menu" AND processID == ${pid}`]);
    messages = result.stdout.toString().split("\n").flatMap(line => {
      try {
        const entry: { eventMessage?: string } = JSON.parse(line);
        return entry.eventMessage ? [entry.eventMessage] : [];
      } catch { return []; }
    });
    if (wanted.every(text => messages.some(message => message.includes(text)))) break;
    await Bun.sleep(500);
  }
  return messages;
}

/** Files Ghostty's default lookup reads on macOS, relative to the harness's isolated home. */
const userConfigMarkers = [
  { file: "user/Library/Application Support/com.mitchellh.ghostty/config.ghostty", line: "keybind = shift+super+c=text:app-support-marker" },
  { file: "config/ghostty/config", line: "keybind = super+9=text:legacy-xdg-marker" },
  { file: "config/ghostty/config.ghostty", line: "keybind = shift+super+x=text:xdg-marker" },
];

/** Headless control: Ghostty's CLI does read the planted files with the harness's environment. */
function defaultLookupReads(home: string) {
  const result = Bun.spawnSync([join(builtApp(repoRoot, "Debug"), "Contents/MacOS/ghostty"), "+show-config"], {
    env: { ...toolEnv, XDG_CONFIG_HOME: join(home, "config"), CFFIXED_USER_HOME: join(home, "user"),
      LLVM_PROFILE_FILE: join(home, "%p.profraw") },
  });
  const shown = result.stdout.toString();
  return userConfigMarkers.every(({ line }) => shown.includes(line.split("=").at(-1)!));
}

const collision = (id: string, binding: string, glyphs: string) =>
  `${id}: ${binding} (${glyphs}) is also a Ghostty keybind`;

async function main() {
  const scratch = mkdtempSync("/tmp/rsn-menu-probe-");
  try {
    const probe = compileProbe(scratch);
    await withInstance({}, async instance => {
      const results: boolean[] = [];

      const initial = await waitForMenuBar(probe, instance.pid, bar => Object.keys(bar.Workspace ?? {}).length > 0);
      results.push(checkKeys("defaults, no resonant keys", initial.Workspace, expectedMenu([], {})));
      results.push(check(initial.File?.["Split Down"] !== "⇧⌘D", "defaults.ghostty frees ⇧⌘D from Ghostty's Split Down"));

      appendFileSync(join(instance.home, "config/config"), [
        "resonant-launcher = name:Claude,run:claude",
        "resonant-launcher = name:Codex,run:codex",
        "resonant-shortcut = showFiles=shift+super+y",
        "resonant-shortcut = showChanges=",
        "resonant-shortcut = nextTab=alt+super+n",
        "resonant-shortcut = noSuchCommand=shift+super+q",
        // An action with no Ghostty menu item: AX credits a shared key equivalent to only one menu item.
        "keybind = alt+super+k=text:cycle-marker",
        "",
      ].join("\n"));
      for (const { file, line } of userConfigMarkers) {
        mkdirSync(join(instance.home, file, ".."), { recursive: true });
        writeFileSync(join(instance.home, file), `${line}\n`);
      }
      results.push(check(defaultLookupReads(instance.home), "Ghostty's default lookup reads all three planted user config files"));
      process.kill(instance.pid, "SIGUSR2");

      let reloaded = await waitForMenuBar(probe, instance.pid, bar => "Launch Codex" in (bar.Workspace ?? {}));
      // One edit reloads more than once (the file watcher and SIGUSR2), so read until the menu stops changing.
      for (let previous = ""; previous !== JSON.stringify(reloaded); await Bun.sleep(300)) {
        previous = JSON.stringify(reloaded);
        reloaded = readMenuBar(probe, instance.pid);
      }
      results.push(checkKeys("resonant keys over defaults, after reload", reloaded.Workspace,
        expectedMenu(["Claude", "Codex"], { "Show Files": "⇧⌘Y", "Show Changes": "", "Next Tab": "⌥⌘N" })));

      const wanted = [
        collision("cycleTheme", "alt+super+k", "⌥⌘K"),
        "unknown command \"noSuchCommand\"",
      ];
      const messages = await menuLog(instance.pid, wanted);
      for (const text of wanted) results.push(check(messages.some(message => message.includes(text)), `log resonant/menu: ${text}`));
      const reload = messages.findIndex(message => message.includes("noSuchCommand"));
      const collisions = messages.filter(message => message.includes("is also a Ghostty keybind"));
      results.push(check(!messages.slice(0, reload).some(message => message.includes("is also a Ghostty keybind")),
        "no Ghostty collision at launch, ⌥⌘K reported only after the keybind is added"));
      results.push(check(collisions.every(message => message.includes("cycleTheme:")),
        `no other collision after reload, so no planted user config was read (${collisions.length} reported, all cycleTheme)`));

      const captures = join(repoRoot, ".tmp/verify/p1-12");
      mkdirSync(captures, { recursive: true });
      writeFileSync(join(captures, "p1-menu.json"), JSON.stringify({ initial, reloaded, log: messages }, null, 2));
      process.stdout.write(`menu capture: ${join(captures, "p1-menu.json")}\n`);
      if (results.includes(false)) throw new Error("Workspace menu does not match");
      process.stdout.write("p1-menu: every command is in the Workspace menu with its key, and Ghostty collisions are reported\n");
    });
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
}

if (process.env.RESONANT_UI_LOCKED !== "1") {
  const locked = Bun.spawn(["/usr/bin/lockf", "-k", uiLock, process.execPath, import.meta.path], {
    env: { ...process.env, RESONANT_UI_LOCKED: "1" }, stdout: "inherit", stderr: "inherit",
  });
  process.exitCode = await locked.exited;
} else {
  try {
    await main();
  } catch (error) {
    console.error(error instanceof Error ? error.message : "p1-menu failed");
    process.exitCode = 1;
  }
}

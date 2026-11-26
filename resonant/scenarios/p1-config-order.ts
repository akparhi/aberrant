import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { repoRoot, toolEnv } from "../scripts/env";
import { builtApp } from "../scripts/launch";

// Seam S2 load order (defaults.ghostty, resonant's config, its includes, theme.ghostty), read back through menu key equivalents, which Ghostty sets from the final config.
// Each fixture theme binds the command palette to its own key, so the palette's shortcut names the winning theme.

const uiLock = `/tmp/resonant-ui-${process.getuid?.()}.lock`;
const fromInclude = "shift+cmd+K";
const fromThemeFile = "shift+cmd+J";

const menuProbe = String.raw`
import AppKit
import ApplicationServices

let pid = Int32(CommandLine.arguments[1])!
let previousPid = Int32(CommandLine.arguments[2])
let titles = Set(CommandLine.arguments.dropFirst(3))

func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
}

func shortcut(_ item: AXUIElement) -> String {
    guard let key = attribute(item, "AXMenuItemCmdChar") as? String, !key.isEmpty else { return "" }
    let mods = attribute(item, "AXMenuItemCmdModifiers") as? Int ?? 0
    var parts: [String] = []
    if mods & 4 != 0 { parts.append("ctrl") }
    if mods & 2 != 0 { parts.append("opt") }
    if mods & 1 != 0 { parts.append("shift") }
    if mods & 8 == 0 { parts.append("cmd") }
    return (parts + [key.uppercased()]).joined(separator: "+")
}

func collect(_ element: AXUIElement, into found: inout [String: String]) {
    if attribute(element, kAXRoleAttribute) as? String == kAXMenuItemRole,
       let title = attribute(element, kAXTitleAttribute) as? String, titles.contains(title) {
        found[title] = shortcut(element)
    }
    for child in attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
        collect(child, into: &found)
    }
}

let workspace = NSWorkspace.shared
var windowCount = 0
var found: [String: String] = [:]
for _ in 0..<1200 {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
    let owned = windows.filter { $0[kCGWindowOwnerPID as String] as? Int32 == pid && $0[kCGWindowLayer as String] as? Int == 0 }
    windowCount = owned.count
    guard !owned.isEmpty else {
        Thread.sleep(forTimeInterval: 0.025)
        continue
    }
    if let previousPid, workspace.frontmostApplication?.processIdentifier == pid {
        _ = NSRunningApplication(processIdentifier: previousPid)?.activate(options: [])
    }
    if owned.contains(where: { $0[kCGWindowName as String] as? String == "Configuration Errors" }) {
        print("Configuration Errors window")
        exit(3)
    }
    found = [:]
    if let menuBar = attribute(AXUIElementCreateApplication(pid), kAXMenuBarAttribute) {
        collect(menuBar as! AXUIElement, into: &found)
    }
    if found.count == titles.count {
        let data = try! JSONSerialization.data(withJSONObject: found, options: [.sortedKeys])
        print(String(decoding: data, as: UTF8.self))
        exit(0)
    }
    Thread.sleep(forTimeInterval: 0.025)
}
print("No window or menu items within 30 s: \(windowCount) windows, found \(found)")
exit(1)
`;

type Shortcuts = Record<string, string>;
const menuTitles = ["Command Palette", "Return To Default Size", "Split Down", "Split Right"];

function frontmostPid() {
  const front = Bun.spawnSync(["/usr/bin/lsappinfo", "front"]);
  const info = Bun.spawnSync(["/usr/bin/lsappinfo", "info", "-only", "pid", front.stdout.toString().trim()]);
  return info.stdout.toString().match(/\bpid\s*=\s*(\d+)/)?.[1] ?? "";
}

function writeFixture(home: string) {
  const config = join(home, "config");
  const themes = join(home, "themes");
  const windowRules = ["window-save-state = never", "confirm-close-surface = false", "quit-after-last-window-closed = true"];
  mkdirSync(join(config, "ghostty"), { recursive: true });
  mkdirSync(themes, { recursive: true });
  mkdirSync(join(home, "state"), { recursive: true });
  writeFileSync(join(themes, "from-include"), "keybind = super+shift+k=toggle_command_palette\n");
  writeFileSync(join(themes, "from-theme-file"), "keybind = super+shift+j=toggle_command_palette\n");
  writeFileSync(join(config, "config"), [
    ...windowRules,
    // defaults.ghostty unbinds super+1, so this line shows only if the resonant config loads after it.
    // Project 1 owns ⌘1 in the Workspace menu until this file's resonant-shortcut frees it.
    "keybind = super+1=reset_window_size",
    "resonant-shortcut = selectProject.1=",
    // Relative to this file's directory, as Ghostty resolves includes.
    "config-file = included.ghostty",
    // The core skips resonant keys; a Configuration Errors window here fails the probe.
    "resonant-launcher = name:Echo,run:echo",
    "",
  ].join("\n"));
  writeFileSync(join(config, "included.ghostty"), `theme = ${join(themes, "from-include")}\n`);
  // Ghostty's own config: resonant must not read it; RESONANT_DISABLE=1 must.
  writeFileSync(join(config, "ghostty/config.ghostty"), [
    ...windowRules, "keybind = super+d=unbind", "keybind = super+shift+u=new_split:right", "config-file = ../included.ghostty", "",
  ].join("\n"));
  writeFileSync(join(home, "state/theme.ghostty"), `theme = ${join(themes, "from-theme-file")}\n`);
  // The Workspace menu claims the keys defaults.ghostty frees, and the menu bar shows a duplicate key equivalent on only
  // one item, so these two Workspace items go unbound to leave the Ghostty items readable.
  writeFileSync(join(home, "config/resonant.json"), JSON.stringify({ shortcuts: { "selectProject.1": "", showChanges: "" } }));
}

async function readShortcuts(disabled: boolean): Promise<Shortcuts> {
  const executable = join(builtApp(repoRoot, "Debug"), "Contents/MacOS/ghostty");
  const home = mkdtempSync("/tmp/rsn-order-");
  let child: ReturnType<typeof Bun.spawn> | undefined;
  try {
    writeFixture(home);
    const env: Record<string, string | undefined> = {
      ...toolEnv,
      RESONANT_HOME: home,
      XDG_CONFIG_HOME: join(home, "config"),
      XDG_DATA_HOME: join(home, "data"),
      XDG_STATE_HOME: join(home, "state"),
      XDG_CACHE_HOME: join(home, "cache"),
      CFFIXED_USER_HOME: join(home, "user"),
      LLVM_PROFILE_FILE: join(home, "%p.profraw"),
      RESONANT_DISABLE: disabled ? "1" : undefined,
      RESONANT_HARNESS_TOKEN: undefined,
      GHOSTTY_CONFIG_PATH: undefined,
    };
    const previous = frontmostPid();
    child = Bun.spawn([executable], { cwd: home, env, stdout: "ignore", stderr: "ignore" });
    const probe = Bun.spawn(["/usr/bin/swift", "-e", menuProbe, String(child.pid), previous, ...menuTitles],
      { env: toolEnv, timeout: 60_000, killSignal: "SIGKILL" });
    const [output, code] = await Promise.all([new Response(probe.stdout).text(), probe.exited]);
    if (code !== 0) throw new Error(`Menu probe failed (${code}): ${output.trim()}`);
    return JSON.parse(output) as Shortcuts;
  } finally {
    if (child && child.exitCode === null) {
      const escalation = setTimeout(() => child?.kill("SIGKILL"), 3000);
      child.kill("SIGTERM");
      await child.exited;
      clearTimeout(escalation);
    }
    rmSync(home, { recursive: true, force: true });
  }
}

function expect(label: string, shortcuts: Shortcuts, title: string, wanted: (value: string) => boolean, rule: string) {
  const value = shortcuts[title] ?? "";
  const ok = wanted(value);
  process.stdout.write(`${ok ? "ok  " : "FAIL"} ${label}: ${title} = "${value}" (${rule})\n`);
  return ok;
}

async function main() {
  const enabled = await readShortcuts(false);
  const disabled = await readShortcuts(true);
  const results = [
    expect("resonant", enabled, "Command Palette", v => v === fromThemeFile,
      "theme.ghostty wins over a theme line in an included user file"),
    expect("resonant", enabled, "Return To Default Size", v => v === "cmd+1",
      "a user key wins over defaults.ghostty"),
    expect("resonant", enabled, "Split Down", v => v !== "shift+cmd+D", "defaults.ghostty loaded"),
    expect("resonant", enabled, "Split Right", v => v === "cmd+D", "Ghostty's config.ghostty not loaded"),
    expect("RESONANT_DISABLE=1", disabled, "Split Right", v => v === "shift+cmd+U", "Ghostty's config.ghostty loaded"),
    expect("RESONANT_DISABLE=1", disabled, "Command Palette", v => v === fromInclude, "theme.ghostty not loaded"),
    expect("RESONANT_DISABLE=1", disabled, "Split Down", v => v === "shift+cmd+D", "defaults.ghostty not loaded"),
  ];
  if (results.includes(false)) throw new Error("Config load order is wrong");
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
    console.error(error instanceof Error ? error.message : "Scenario failed");
    process.exitCode = 1;
  }
}

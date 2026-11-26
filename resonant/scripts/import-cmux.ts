import { existsSync, mkdirSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { parseArgs } from "node:util";

// Reads cmux's user config and theme script for their meaning only, and writes resonant.json (D11).
// Only the user's own files are read. No cmux source is involved.

type Project = { name: string; cwd: string; color: string };
type Launcher = { name: string; run: string };
type ThemePair = { ghostty: string; claude: string };
export type ResonantImport = { projects: Project[]; launchers: Launcher[]; themes: ThemePair[] };

type CmuxAction = { type?: string; title?: string; command?: string; target?: string; newWorkspaceMenu?: boolean };
type CmuxConfig = {
  actions?: Record<string, CmuxAction>;
  workspaceCommands?: { name: string; workspace?: { cwd?: string; color?: string } }[];
  commands?: { name: string; workspace?: { cwd?: string; color?: string } }[];
};

const PALETTE = new Set([
  "amber", "aqua", "blue", "brown", "charcoal", "crimson", "green", "indigo",
  "magenta", "navy", "olive", "orange", "purple", "red", "rose", "teal",
]);

export function convertColor(color: string | undefined): string {
  const name = color?.toLowerCase() ?? "";
  if (PALETTE.has(name)) return name;
  return /^#[0-9a-f]{6}$/i.test(color ?? "") ? color! : "charcoal";
}

// A launcher is a plain agent action: "agent.*" that opens a new tab, not one of the "*.here" variants.
export function importLaunchers(actions: Record<string, CmuxAction> = {}): Launcher[] {
  return Object.entries(actions)
    .filter(([id, a]) => id.startsWith("agent.") && !id.endsWith(".here") && a.type === "command" && a.command)
    .map(([, a]) => ({ name: (a.title ?? a.command!).replace(/\s*\(.*\)$/, ""), run: a.command! }));
}

export function importProjects(config: CmuxConfig): Project[] {
  const entries = config.workspaceCommands ?? config.commands ?? [];
  return entries
    .filter((c) => c.workspace?.cwd)
    .map((c) => ({ name: c.name, cwd: c.workspace!.cwd!.replace(homedir(), "~"), color: convertColor(c.workspace!.color) }));
}

// The theme list lives in the user's cycle-theme.ts as `["Ghostty name", "claude-preset"]` pairs.
export function importThemes(script: string): ThemePair[] {
  return [...script.matchAll(/\[\s*"([^"]+)"\s*,\s*"([^"]+)"\s*\]/g)].map((m) => ({ ghostty: m[1]!, claude: m[2]! }));
}

export async function importCmux(dir: string): Promise<ResonantImport> {
  const config = Bun.JSON5.parse(await Bun.file(join(dir, "cmux.json")).text()) as CmuxConfig;
  const themeFile = Bun.file(join(dir, "cycle-theme.ts"));
  return {
    projects: importProjects(config),
    launchers: importLaunchers(config.actions),
    themes: (await themeFile.exists()) ? importThemes(await themeFile.text()) : [],
  };
}

if (import.meta.main) {
  try {
    const { values } = parseArgs({
      options: {
        "dry-run": { type: "boolean" },
        force: { type: "boolean" },
        from: { type: "string", default: join(homedir(), ".config/cmux") },
        out: { type: "string", default: join(homedir(), ".config/resonant/resonant.json") },
      },
    });
    const result = await importCmux(values.from!);
    const json = JSON.stringify(result, null, 2) + "\n";
    console.log(`${result.projects.length} projects, ${result.launchers.length} launchers, ${result.themes.length} theme pairs`);
    if (values["dry-run"]) {
      console.log(json);
    } else {
      if (existsSync(values.out!) && !values.force) throw new Error(`${values.out} exists. Pass --force to overwrite.`);
      mkdirSync(dirname(values.out!), { recursive: true });
      await Bun.write(values.out!, json);
      console.log(`Wrote ${values.out}`);
    }
  } catch (error) {
    console.error(error instanceof Error ? error.message : error);
    process.exitCode = 1;
  }
}

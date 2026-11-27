import { existsSync, mkdirSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { parseArgs } from "node:util";

// Reads cmux's user config and theme script for their meaning only. Projects go to aberrant.json (D11);
// launchers and themes become aberrant-* lines in the aberrant config.
// Only the user's own files are read. No cmux source is involved.

type Project = { name: string; cwd: string; color: string };
type Launcher = { name: string; run: string };
type ThemePair = { ghostty: string; claude: string };
export type AberrantImport = { projects: Project[]; launchers: Launcher[]; themes: ThemePair[] };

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

const ESCAPES: Record<string, string> = { '"': '\\"', "\\": "\\\\", "\n": "\\n", "\r": "\\r", "\t": "\\t" };
const quote = (value: string) => `"${value.replace(/["\\\n\r\t]/g, (c) => ESCAPES[c]!)}"`;

export function configLines({ launchers, themes }: AberrantImport): string {
  return [
    ...launchers.map((l) => `aberrant-launcher = name:${quote(l.name)},run:${quote(l.run)}`),
    ...themes.map((t) => `aberrant-theme = ghostty:${quote(t.ghostty)},claude:${quote(t.claude)}`),
  ].map((line) => line + "\n").join("");
}

export async function importCmux(dir: string): Promise<AberrantImport> {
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
        out: { type: "string", default: join(homedir(), ".config/aberrant") },
      },
    });
    const result = await importCmux(values.from!);
    const files = {
      [join(values.out!, "aberrant.json")]: JSON.stringify({ projects: result.projects }, null, 2) + "\n",
      [join(values.out!, "config")]: configLines(result),
    };
    console.log(`${result.projects.length} projects, ${result.launchers.length} launchers, ${result.themes.length} theme pairs`);
    if (values["dry-run"]) {
      for (const [path, text] of Object.entries(files)) console.log(`# ${path}\n${text}`);
    } else {
      const existing = Object.keys(files).filter((path) => existsSync(path));
      if (existing.length && !values.force) throw new Error(`${existing.join(", ")} exists. Pass --force to overwrite.`);
      mkdirSync(values.out!, { recursive: true });
      for (const [path, text] of Object.entries(files)) await Bun.write(path, text);
      console.log(`Wrote ${Object.keys(files).join(", ")}`);
    }
  } catch (error) {
    console.error(error instanceof Error ? error.message : error);
    process.exitCode = 1;
  }
}

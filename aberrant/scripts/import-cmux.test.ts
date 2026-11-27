import { expect, test } from "bun:test";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";

test("projects go to aberrant.json, launchers and themes to the aberrant config", () => {
  const root = mkdtempSync("/tmp/rsn-import-");
  try {
    writeFileSync(join(root, "cmux.json"), JSON.stringify({
      actions: {
        "agent.claude": { type: "command", title: "Claude (new tab)", command: `claude --say "hi"` },
        "agent.claude.here": { type: "command", title: "Claude here", command: "claude" },
      },
      workspaceCommands: [{ name: "Site", workspace: { cwd: "/tmp/site", color: "Teal" } }],
    }));
    writeFileSync(join(root, "cycle-theme.ts"), `const pairs = [["Gruvbox Dark, Hard", "gruvbox"]];\n`);
    const out = join(root, "aberrant");
    const run = () => Bun.spawnSync(["bun", join(import.meta.dir, "import-cmux.ts"), `--from=${root}`, `--out=${out}`]);

    expect(run().exitCode).toBe(0);
    expect(JSON.parse(readFileSync(join(out, "aberrant.json"), "utf8"))).toEqual({
      projects: [{ name: "Site", cwd: "/tmp/site", color: "teal" }],
    });
    expect(readFileSync(join(out, "config"), "utf8")).toBe([
      `aberrant-launcher = name:"Claude",run:"claude --say \\"hi\\""`,
      `aberrant-theme = ghostty:"Gruvbox Dark, Hard",claude:"gruvbox"`,
      "",
    ].join("\n"));
    expect(run().exitCode).toBe(1);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

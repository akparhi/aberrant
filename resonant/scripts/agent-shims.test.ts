import { expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync, symlinkSync, unlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

/** Runs `change` against a fake ~/.local/bin while a child process guards it, and returns the child's exit and stderr. */
async function guarded(change: (bin: string) => void) {
  const root = mkdtempSync(join(tmpdir(), "shims-"));
  const bin = join(root, ".local/bin");
  try {
    mkdirSync(bin, { recursive: true });
    symlinkSync("/versions/claude/1", join(bin, "claude"));
    symlinkSync("/versions/codex/1", join(bin, "codex"));
    writeFileSync(join(bin, "agy"), "binary");
    const script = `import { guardAgentShims } from ${JSON.stringify(join(import.meta.dir, "agent-shims"))};
      guardAgentShims(process.argv[1]); console.log("guarded"); await Bun.stdin.text();`;
    const child = Bun.spawn([process.execPath, "-e", script, bin], { stdin: "pipe", stdout: "pipe", stderr: "pipe" });
    await child.stdout.getReader().read();
    change(bin);
    child.stdin.end();
    const [code, stderr] = await Promise.all([child.exited, new Response(child.stderr).text()]);
    return { code, stderr };
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

test("a run that leaves every agent shim alone passes", async () => {
  expect(await guarded(() => {})).toEqual({ code: 0, stderr: "" });
});

for (const [name, change, message] of [
  ["a re-pointed claude link", (bin: string) => { unlinkSync(join(bin, "claude")); symlinkSync("/tmp/gone", join(bin, "claude")); }, "claude changed"],
  ["a re-pointed codex link", (bin: string) => { unlinkSync(join(bin, "codex")); symlinkSync("/tmp/gone", join(bin, "codex")); }, "codex changed"],
  ["a rewritten agent binary", (bin: string) => writeFileSync(join(bin, "agy"), "replaced binary"), "agy changed"],
  ["a removed shim", (bin: string) => unlinkSync(join(bin, "codex")), "codex changed"],
] as const) {
  test(`${name} fails the run`, async () => {
    const { code, stderr } = await guarded(change);
    expect(code).toBe(1);
    expect(stderr).toContain(`~/.local/bin/${message}`);
  });
}

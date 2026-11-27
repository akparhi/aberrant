import { expect, test } from "bun:test";
import { chmodSync, copyFileSync, mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";

const scratch = resolve(import.meta.dir, "../../.tmp");
mkdirSync(scratch, { recursive: true });
if (!(await Bun.file(join(scratch, ".gitignore")).exists())) {
  writeFileSync(join(scratch, ".gitignore"), "*\n", { flag: "wx" });
}

function fixture(run: (cwd: string) => void) {
  const cwd = mkdtempSync(join(scratch, "checks-"));
  try {
    mkdirSync(join(cwd, "aberrant/scripts"), { recursive: true });
    mkdirSync(join(cwd, "src"));
    for (const path of ["scripts/check-fork-surface.ts", "scripts/check-chrome-rules.ts", "SEAMS.json"]) {
      copyFileSync(resolve(import.meta.dir, "..", path), join(cwd, "aberrant", path));
    }
    run(cwd);
  } finally {
    rmSync(cwd, { recursive: true, force: true });
  }
}

function git(cwd: string, ...args: string[]) {
  const command = ["git", "-c", "user.name=Check fixture", "-c", "user.email=fixture@example.invalid",
    "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null", "-c", "core.filemode=true", ...args];
  const result = Bun.spawnSync(command, { cwd });
  if (result.exitCode !== 0) throw new Error(`git ${args.join(" ")}: ${result.stderr.toString()}`);
  return result.stdout.toString();
}

function check(cwd: string, name: string, expected: { exitCode: number; message: RegExp }) {
  const result = Bun.spawnSync([process.execPath, `aberrant/scripts/check-${name}.ts`], { cwd });
  const output = result.stdout.toString() + result.stderr.toString();
  expect(result.exitCode, output.trim()).toBe(expected.exitCode);
  expect(output).toMatch(expected.message);
}

const original = "// upstream\n";
const changed = `${original}\n// fork surface probe\n`;
const forbidden = "src/main.zig";
const seam = "AGENTS.md";

const forkCases: { name: string; change: (cwd: string) => void; message: RegExp }[] = [
  {
    name: "unstaged upstream edit",
    change: (cwd) => writeFileSync(join(cwd, forbidden), changed),
    message: /src\/main\.zig: \[working tree\] .*not listed in aberrant\/SEAMS\.json/,
  },
  {
    name: "staged upstream edit hidden by a checkout revert",
    change: (cwd) => {
      writeFileSync(join(cwd, forbidden), changed);
      git(cwd, "add", forbidden);
      writeFileSync(join(cwd, forbidden), original);
      expect(git(cwd, "diff", "--cached", "--numstat", "--", forbidden)).toBe(`2\t0\t${forbidden}\n`);
    },
    message: /src\/main\.zig: \[index\] .*not listed in aberrant\/SEAMS\.json/,
  },
  {
    name: "committed upstream edit hidden by a staged revert",
    change: (cwd) => {
      writeFileSync(join(cwd, forbidden), changed);
      git(cwd, "add", forbidden);
      git(cwd, "commit", "-m", "Prohibited edit");
      writeFileSync(join(cwd, forbidden), original);
      git(cwd, "add", forbidden);
    },
    message: /src\/main\.zig: \[HEAD\] .*not listed in aberrant\/SEAMS\.json/,
  },
  {
    name: "executable bit on an upstream seam",
    change: (cwd) => {
      chmodSync(join(cwd, seam), 0o755);
      expect(git(cwd, "diff", "--summary")).toContain(`mode change 100644 => 100755 ${seam}`);
    },
    message: /AGENTS\.md: .*mode.*100644.*100755/i,
  },
  {
    name: "symlink replacing an upstream seam",
    change: (cwd) => {
      rmSync(join(cwd, seam));
      symlinkSync(forbidden, join(cwd, seam));
    },
    message: /AGENTS\.md: .*mode.*100644.*120000/i,
  },
];

for (const { name, change, message } of forkCases) {
  test(name, () => fixture((cwd) => {
    git(cwd, "init", "-q");
    writeFileSync(join(cwd, forbidden), original);
    writeFileSync(join(cwd, seam), "# Upstream\n", { mode: 0o644 });
    git(cwd, "add", ".");
    git(cwd, "commit", "-m", "Upstream base");
    git(cwd, "update-ref", "refs/remotes/upstream/main", "HEAD");
    check(cwd, "fork-surface", { exitCode: 0, message: /Fork surface check passed/ });
    change(cwd);
    check(cwd, "fork-surface", { exitCode: 1, message });
  }));
}

for (const prefix of ["", "/* outer /* inner */ .help( */"]) {
  test(`visible shortcut ${prefix ? "after nested comment" : "without comment"}`, () => fixture((cwd) => {
    const directory = join(cwd, "macos/Sources/Features/Aberrant");
    mkdirSync(directory, { recursive: true });
    const path = join(directory, "Probe.swift");
    writeFileSync(path, `${prefix}\nlet chrome = Text("New Tab").help("⌘T")\n`);
    check(cwd, "chrome-rules", { exitCode: 0, message: /Chrome shortcut check passed/ });
    writeFileSync(path, `${prefix}\nlet chrome = Text("⌘T")\n`);
    check(cwd, "chrome-rules", { exitCode: 1, message: /Probe\.swift:2: modifier glyph in chrome/ });
  }));
}

const systemFontCases = [
  { name: "symbol sizing", source: 'Image(systemName: "plus")\n    .font(.system(size: 12, weight: .bold))', exitCode: 0 },
  { name: "chrome icon sizing", source: "ChromeIcon(.file)\n    .font(.system(size: 12))", exitCode: 0 },
  { name: "text", source: 'Text("Hi")\n    .font(.system(size: 12))', exitCode: 1 },
  { name: "monospaced text", source: 'Text("Hi").font(.system(.caption, design: .monospaced))', exitCode: 1 },
  { name: "semantic font", source: 'Text("Hi").font(.caption)', exitCode: 1 },
  { name: "semantic font with weight", source: 'Text("Hi").font(.callout.weight(.semibold))', exitCode: 1 },
  { name: "semantic font on symbol", source: 'Image(systemName: "plus")\n    .font(.caption)', exitCode: 0 },
  { name: "container of text", source: 'HStack { Text("a") }\n    .font(.system(.callout))', exitCode: 1 },
];

for (const { name, source, exitCode } of systemFontCases) {
  test(`system font: ${name}`, () => fixture((cwd) => {
    const directory = join(cwd, "macos/AberrantKit/Sources/AberrantUI");
    mkdirSync(directory, { recursive: true });
    writeFileSync(join(directory, "Probe.swift"), `let view = ${source}\n`);
    check(cwd, "chrome-rules", exitCode === 0
      ? { exitCode, message: /Chrome shortcut check passed/ }
      : { exitCode, message: /Probe\.swift:\d+: system font on text/ });
  }));
}

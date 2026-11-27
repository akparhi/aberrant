// Renames the app from resonant to aberrant. Deterministic and idempotent: rerunning changes nothing.
//
// Tree mode, from inside the tree to rename: bun <path>/rename.ts
//   Rewrites file contents and moves tracked paths, staging every change.
// Patch mode: bun <path>/rename.ts --patch < in.patch > out.patch
//   Applies the same content rules to text on stdin. An in-flight branch moves onto the renamed dev by
//   renaming its own commits as patches, so their context lines already match the renamed tree:
//     git switch -c <branch>-renamed <renamed dev>
//     git format-patch --stdout <pre-rename dev>..<branch> | bun aberrant/scripts/rename.ts --patch | git am
//   Rebasing commits that still say resonant onto the renamed dev conflicts wherever a change touches a
//   line next to a renamed one.
import { existsSync, mkdirSync, readFileSync, renameSync, rmdirSync, readdirSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { $ } from "bun";

const rules: [string, string][] = [
  ["resonant", "aberrant"],
  ["Resonant", "Aberrant"],
  ["RESONANT", "ABERRANT"],
];

/** Substrings kept verbatim inside rewritten files. */
const keptTokens: { token: string; reason: string }[] = [
  { token: "akparhi/resonant", reason: "the GitHub repo rename is held, so its URLs and slug stay valid" },
  { token: "resonant-wt", reason: "on-disk worktree root beside the checkout, which keeps its name until the repo moves" },
  { token: "Home/resonant", reason: "path of the user's checkout, which keeps its name until the repo moves" },
  {
    token: "/tmp/resonant-ui-",
    reason: "UI lock shared with not-yet-renamed branches and the coordinator's rules; renaming it splits the mutex",
  },
];

/** Paths whose contents are never rewritten. Their own path is still renamed. */
const keptContents: { path: string; reason: string }[] = [
  { path: "resonant/scripts/rename.ts", reason: "this script; its rules must keep the old name" },
  { path: "aberrant/scripts/rename.ts", reason: "this script after it moved; its rules must keep the old name" },
  { path: "resonant/fixtures/user/resonant.json", reason: "the user's own data paths; the file is renamed, its values kept" },
  { path: "aberrant/fixtures/user/aberrant.json", reason: "the same user fixture after it moved" },
];

// Upstream Ghostty files are rewritten only when the fork already owns them (fork directories or a
// SEAMS.json seam), so upstream code never picks up the rename. Binary files (any NUL byte) keep
// their bytes. Git history is never rewritten.
const forkDirectories = ["resonant/", "aberrant/", "macos/ResonantKit/", "macos/AberrantKit/", "macos/Sources/Features/Resonant/",
  "macos/Sources/Features/Aberrant/", "macos/Tests/Resonant/", "macos/Tests/Aberrant/", "macos/GhosttyUITests/Resonant/",
  "macos/GhosttyUITests/Aberrant/"];
const forkFiles = [".github/workflows/resonant.yml", ".github/workflows/aberrant.yml", "mise.toml"];

const oldName = /resonant/i;

function rename(text: string): string {
  for (const [from, to] of rules) text = text.replaceAll(from, to);
  return text;
}

function renameContent(text: string): string {
  const placeholders = keptTokens.map((_, index) => `\0kept${index}\0`);
  keptTokens.forEach(({ token }, index) => (text = text.replaceAll(token, placeholders[index]!)));
  text = rename(text);
  keptTokens.forEach(({ token }, index) => (text = text.replaceAll(placeholders[index]!, token)));
  return text;
}

async function renameTree(): Promise<void> {
  const root = (await $`git rev-parse --show-toplevel`.text()).trim();
  const tracked = (await $`git -C ${root} ls-files -z`.text()).split("\0").filter(Boolean);
  const seamsFile = ["resonant/SEAMS.json", "aberrant/SEAMS.json"].map((path) => join(root, path)).find(existsSync);
  const seams = new Set(seamsFile ? Object.keys(JSON.parse(readFileSync(seamsFile, "utf8"))) : []);
  const keptPaths = new Set(keptContents.map(({ path }) => path));
  const forkOwned = (path: string) =>
    seams.has(path) || forkFiles.includes(path) || forkDirectories.some((directory) => path.startsWith(directory));

  const rewritten: string[] = [];
  for (const path of tracked) {
    if (keptPaths.has(path) || !forkOwned(path)) continue;
    const file = join(root, path);
    if (!existsSync(file)) continue;
    const bytes = readFileSync(file);
    if (bytes.includes(0)) continue;
    const text = bytes.toString("utf8");
    if (!oldName.test(text)) continue;
    const next = renameContent(text);
    if (next === text) continue;
    writeFileSync(file, next);
    rewritten.push(path);
  }

  const moves = tracked.map((path) => [path, rename(path)] as const).filter(([from, to]) => from !== to);
  for (const [from, to] of moves) {
    mkdirSync(dirname(join(root, to)), { recursive: true });
    renameSync(join(root, from), join(root, to));
    for (let directory = dirname(join(root, from)); directory !== root && readdirSync(directory).length === 0;
      directory = dirname(directory)) rmdirSync(directory);
  }
  const touched = [...rewritten, ...moves.flat()];
  if (touched.length > 0) {
    const add = Bun.spawnSync(["git", "-C", root, "add", "-A", "--pathspec-from-file=-", "--pathspec-file-nul"], {
      stdin: new TextEncoder().encode(touched.join("\0")),
    });
    if (add.exitCode !== 0) throw new Error(`git add: ${add.stderr.toString().trim()}`);
  }
  process.stdout.write(`rename: rewrote ${rewritten.length} files, moved ${moves.length} paths\n`);
}

if (Bun.argv[2] === "--patch") process.stdout.write(renameContent(await Bun.stdin.text()));
else await renameTree();

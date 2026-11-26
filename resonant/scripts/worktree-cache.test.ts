import { test } from "bun:test";
import assert from "node:assert/strict";
import { chmod, mkdir, mkdtemp, readFile, readdir, readlink, rm, writeFile } from "node:fs/promises";
import { dirname, join, resolve } from "node:path";
import { developerDir } from "./env";

test("shared GhosttyKit uses committed bytes and dirty checkouts stay local", async () => {
  const tmp = resolve(import.meta.dir, "../../.tmp");
  await mkdir(tmp, { recursive: true });
  const scratch = await mkdtemp(join(tmp, "worktree-cache-"));
  const repo = join(scratch, "repo");
  const scripts = join(repo, "resonant/scripts");
  const cli = join(scripts, "worktree.ts");
  const worktree = (id: string) => join(scratch, "resonant-wt", id);
  const artifact = (id: string) => join(worktree(id), "macos/GhosttyKit.xcframework/bytes");
  const clean = "committed Zig input";
  const edited = "edited Zig input";

  function run(command: string[]) {
    const result = Bun.spawnSync(command, {
      cwd: repo,
      env: { ...process.env, DEVELOPER_DIR: developerDir },
    });
    assert.equal(result.exitCode, 0, `${command.join(" ")}\n${result.stderr}`);
    return result.stdout.toString();
  }

  try {
    await mkdir(scripts, { recursive: true });
    await mkdir(join(repo, "src"));
    await writeFile(join(repo, "src/main.zig"), clean);
    run(["git", "init", "-b", "dev"]);
    run(["git", "add", "src/main.zig"]);
    run(["git", "-c", "user.name=Cache Probe", "-c", "user.email=cache@example.invalid", "commit", "-m", "Probe fixture"]);

    const source = await readFile(join(import.meta.dir, "worktree.ts"), "utf8");
    const homedirImport = 'import { homedir } from "node:os";';
    assert.ok(source.includes(homedirImport), "refusing to run without an isolated cache");
    await writeFile(cli, source.replace(homedirImport, `const homedir = () => ${JSON.stringify(scratch)};`));
    await writeFile(join(scripts, "env.ts"), `
  export const repoRoot = ${JSON.stringify(repo)};
  export const toolEnv = process.env;
  export const zigCommand = () => [process.execPath, ${JSON.stringify(join(scripts, "builder.ts"))}];
  `);
    await writeFile(join(scripts, "builder.ts"), `
  import { mkdir, readFile, writeFile } from "node:fs/promises";
  const liveInput = ${JSON.stringify(join(worktree("first"), "src/main.zig"))};
  const clean = ${JSON.stringify(clean)};
  const edited = ${JSON.stringify(edited)};
  const race = await readFile(liveInput, "utf8") === clean;
  if (race) await writeFile(liveInput, edited);
  try {
    await mkdir("macos/GhosttyKit.xcframework", { recursive: true });
    await mkdir("zig-out/share/ghostty", { recursive: true });
    await writeFile("macos/GhosttyKit.xcframework/bytes", await readFile("src/main.zig"));
  } finally {
    if (race) await writeFile(liveInput, clean);
  }
  `);

    run([process.execPath, cli, "new", "first"]);
    const first = await readFile(artifact("first"), "utf8");
    const start = performance.now();
    const secondOutput = run([process.execPath, cli, "new", "second"]);
    const elapsed = ((performance.now() - start) / 1000).toFixed(2);
    const second = await readFile(artifact("second"), "utf8");
    assert.match(secondOutput, /GhosttyKit cache hit/);
    assert.equal(first, second, "clean worktrees disagreed on cached bytes");
    if (first === edited) {
      throw new Error("dirty bytes published under clean HEAD key; clean second request reused poisoned artifact");
    }
    assert.equal(first, clean);
    process.stdout.write("Race probe: cache contains only committed bytes.\n");
    process.stdout.write(`${secondOutput.split("\n").find((line) => line.includes("GhosttyKit cache hit"))}\n`);
    process.stdout.write(`Clean second worktree wall time (stub builder): ${elapsed} s\n`);

    const cacheNamespace = dirname(dirname(await readlink(dirname(artifact("first")))));
    const before = (await readdir(cacheNamespace)).sort();
    await writeFile(join(repo, "src/main.zig"), "another committed Zig input");
    run(["git", "-c", "user.name=Cache Probe", "-c", "user.email=cache@example.invalid", "commit", "-am", "Uncached fixture"]);
    const hooks = join(scratch, "hooks");
    await mkdir(hooks);
    const checkout = join(hooks, "post-checkout");
    await writeFile(checkout, "#!/bin/sh\necho 'local checkout edit' > src/main.zig\n");
    await chmod(checkout, 0o700);
    run(["git", "config", "core.hooksPath", hooks]);
    run([process.execPath, cli, "new", "dirty"]);
    assert.equal(await readFile(artifact("dirty"), "utf8"), "local checkout edit\n");
    assert.deepEqual((await readdir(cacheNamespace)).sort(), before, "dirty checkout changed the shared cache");
    process.stdout.write("Dirty checkout probe: local bytes built; no shared entry published.\n");
  } finally {
    await rm(scratch, { recursive: true, force: true });
  }
}, 15_000);

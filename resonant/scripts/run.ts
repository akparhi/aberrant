import { copyFileSync, existsSync, mkdirSync, mkdtempSync } from "node:fs";
import { rm } from "node:fs/promises";
import { join } from "node:path";
import { repoRoot } from "./env";

async function launch() {
  const contents = join(repoRoot, "macos/build/Debug/Ghostty.app/Contents");
  const plist = join(contents, "Info.plist");
  if (!existsSync(plist)) throw new Error("Build the app first with bun resonant/scripts/dev.ts build.");
  const bundle = Bun.spawnSync(["/usr/bin/plutil", "-extract", "CFBundleExecutable", "raw", plist]);
  const name = bundle.stdout.toString().trim();
  if (!bundle.success || !name) throw new Error(`Cannot read CFBundleExecutable from ${plist}`);
  const executable = join(contents, "MacOS", name);

  const home = mkdtempSync("/tmp/rsn-");
  try {
    const configHome = join(home, "config");
    const config = join(configHome, "ghostty/config.ghostty");
    mkdirSync(join(configHome, "ghostty"), { recursive: true });
    copyFileSync(join(repoRoot, "resonant/fixtures/base/ghostty/config.ghostty"), config);
    const env = {
      ...process.env,
      RESONANT_HOME: home,
      XDG_CONFIG_HOME: configHome,
      XDG_DATA_HOME: join(home, "data"),
      XDG_STATE_HOME: join(home, "state"),
      XDG_CACHE_HOME: join(home, "cache"),
      LLVM_PROFILE_FILE: join(home, "%p.profraw"),
    };
    delete env.GHOSTTY_CONFIG_PATH;
    const configArg = `--config-file=${config}`;
    const validation = Bun.spawnSync([executable, "+validate-config", configArg], { cwd: repoRoot, env });
    if (!validation.success) {
      const diagnostics = validation.stdout.toString().trim() || validation.stderr.toString().trim();
      throw new Error(`Fixture config is invalid: ${diagnostics}`);
    }

    const child = Bun.spawn([executable, "--config-default-files=false", configArg], {
      cwd: repoRoot, env, stdout: "inherit", stderr: "inherit",
    });
    let stopping: ReturnType<typeof setTimeout> | undefined;
    const stop = () => {
      if (stopping) return;
      child.kill("SIGTERM");
      stopping = setTimeout(() => child.kill("SIGKILL"), 3000);
    };
    process.on("SIGINT", stop);
    process.on("SIGTERM", stop);
    try {
      process.stdout.write(`pid=${child.pid} home=${home}\n`);
      const code = await child.exited;
      if (!stopping && code !== 0 && child.signalCode !== "SIGTERM" && child.signalCode !== "SIGINT") {
        throw new Error(`Ghostty exited with ${child.signalCode ?? code}`);
      }
    } finally {
      clearTimeout(stopping);
      process.off("SIGINT", stop);
      process.off("SIGTERM", stop);
    }
  } finally {
    await rm(home, { recursive: true, force: true });
  }
}

try {
  const [flag, fixture, ...rest] = Bun.argv.slice(2);
  if (flag !== "--fixture" || fixture !== "base" || rest.length) {
    throw new Error("Usage: bun resonant/scripts/run.ts --fixture base");
  }
  await launch();
} catch (error) {
  console.error(error instanceof Error ? error.message : error);
  process.exitCode = 1;
}

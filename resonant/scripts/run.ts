import { join } from "node:path";
import { repoRoot } from "./env";
import { launchDebugApp } from "./launch";

try {
  const [flag, fixture, ...rest] = Bun.argv.slice(2);
  if (flag !== "--fixture" || fixture !== "base" || rest.length) {
    throw new Error("Usage: bun resonant/scripts/run.ts --fixture base");
  }
  await launchDebugApp({
    root: repoRoot,
    app: join(repoRoot, "macos/build/Debug/Ghostty.app"),
    homePrefix: "/tmp/rsn-",
  });
} catch (error) {
  console.error(error instanceof Error ? error.message : error);
  process.exitCode = 1;
}

import { randomBytes } from "node:crypto";
import { parseArgs } from "node:util";
import { repoRoot } from "./env";
import { builtApp, launchDebugApp } from "./launch";

try {
  const { values } = parseArgs({ options: {
    fixture: { type: "string" },
    configuration: { type: "string", default: "Debug" },
  }, allowPositionals: false });
  const { configuration } = values;
  if (values.fixture !== "base" || (configuration !== "Debug" && configuration !== "Release")) {
    throw new Error("Usage: bun resonant/scripts/run.ts --fixture base [--configuration Debug|Release]");
  }
  await launchDebugApp({
    root: repoRoot,
    app: builtApp(repoRoot, configuration),
    homePrefix: "/tmp/rsn-",
    harnessToken: process.env.RESONANT_HARNESS_TOKEN || randomBytes(32).toString("hex"),
  });
} catch (error) {
  console.error(error instanceof Error ? error.message : "Launch failed");
  process.exitCode = 1;
}

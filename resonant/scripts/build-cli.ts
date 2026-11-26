import { copyFileSync, mkdirSync } from "node:fs";
import { join } from "node:path";
import { repoRoot } from "./env";

const { ARCHS, CONFIGURATION, EXPANDED_CODE_SIGN_IDENTITY, TARGET_BUILD_DIR, TARGET_TEMP_DIR, EXECUTABLE_FOLDER_PATH } = process.env;
if (!ARCHS?.trim() || !CONFIGURATION || !TARGET_BUILD_DIR || !TARGET_TEMP_DIR || !EXECUTABLE_FOLDER_PATH) {
  throw new Error("Run build-cli.ts from the Ghostty Xcode build phase.");
}

const build = [
  "/usr/bin/swift", "build", "--package-path", join(repoRoot, "macos/ResonantKit"),
  "--scratch-path", join(TARGET_TEMP_DIR, "ResonantCLI"),
  "--configuration", CONFIGURATION === "Debug" ? "debug" : "release",
  ...ARCHS.trim().split(/\s+/).flatMap(arch => ["--arch", arch]),
];

function run(command: string[], stdout: "inherit" | "pipe" = "inherit") {
  const result = Bun.spawnSync(command, { cwd: repoRoot, stdout, stderr: "inherit" });
  if (!result.success) throw new Error(`${command.join(" ")} failed (${result.signalCode ?? result.exitCode})`);
  return result.stdout?.toString().trim() ?? "";
}

run([...build, "--product", "resonant"]);
const cli = join(run([...build, "--show-bin-path"], "pipe"), "resonant");
if (EXPANDED_CODE_SIGN_IDENTITY) {
  run(["/usr/bin/codesign", "--force", "--sign", EXPANDED_CODE_SIGN_IDENTITY, cli]);
}
const destination = join(TARGET_BUILD_DIR, EXECUTABLE_FOLDER_PATH);
mkdirSync(destination, { recursive: true });
copyFileSync(cli, join(destination, "resonant"));

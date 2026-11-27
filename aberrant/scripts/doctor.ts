import { developerDir, repoRoot, toolEnv, zigCommand } from "./env";

const checks = [
  { name: "Zig", command: zigCommand(repoRoot, "version"), version: /^0\.17\./,
    fix: "Install the pinned Zig with `mise install zig` from the worktree root." },
  { name: "Xcode", command: ["/usr/bin/xcodebuild", "-version"], version: /^Xcode 27\./,
    fix: `Install Xcode 27.x at ${developerDir}.` },
  { name: "swiftlint", command: ["swiftlint", "version"], version: /^\d+\./,
    fix: "Install SwiftLint with `brew install swiftlint`." },
  { name: "cargo", command: ["cargo", "--version"], version: /^cargo \d+\./,
    fix: "Install Cargo with `brew install rust`." },
];

for (const { name, command, version, fix } of checks) {
  try {
    const result = Bun.spawnSync(command, { cwd: repoRoot, env: toolEnv, stderr: "inherit" });
    const output = result.stdout.toString().trim();
    if (!result.success || !version.test(output)) {
      throw new Error(output || `Exit ${result.exitCode}`);
    }
    process.stdout.write(`${name}: ${output}\n`);
  } catch (error) {
    console.error(`${name}: ${error instanceof Error ? error.message : error}\n${fix}`);
    process.exitCode = 1;
  }
}

if (!Bun.spawnSync(["/usr/bin/xcodebuild", "-checkFirstLaunchStatus"], { env: toolEnv }).success) {
  console.error(`Xcode first launch is incomplete. Run:\nDEVELOPER_DIR=${developerDir} xcodebuild -runFirstLaunch\nIf Xcode requires administrator privileges, run:\nsudo env DEVELOPER_DIR=${developerDir} xcodebuild -runFirstLaunch`);
  process.exitCode = 1;
}

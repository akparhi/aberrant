import { resolve } from "node:path";

export const repoRoot = resolve(import.meta.dir, "../..");
export const developerDir = "/Applications/Xcode.app/Contents/Developer";
export const toolEnv = {
  ...process.env,
  PATH: `/opt/homebrew/bin:${process.env.PATH ?? "/usr/bin:/bin"}`,
  DEVELOPER_DIR: developerDir,
};

export function zigCommand(root: string, ...args: string[]) {
  return ["mise", "-C", root, "exec", "--", "zig", ...args];
}

import { expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { appEnv } from "./app-env";

const resonant = join(import.meta.dir, "..");
/** footprint.ts runs the stock Ghostty with a hand-listed minimal environment that carries no XDG_DATA_HOME. */
const exempt = new Set(["app-env.ts", "footprint.ts"]);
const sources = ["scenarios", "scripts"].flatMap(directory =>
  readdirSync(join(resonant, directory))
    .filter(name => name.endsWith(".ts") && !name.endsWith(".test.ts") && !exempt.has(name))
    .map(name => ({ path: `${directory}/${name}`, text: readFileSync(join(resonant, directory, name), "utf8") })));

const isolatedVariables = /\b(XDG_CONFIG_HOME|XDG_STATE_HOME|XDG_CACHE_HOME|CFFIXED_USER_HOME|RESONANT_HOME)\s*:/;

test("no scenario or script sets XDG_DATA_HOME", () => {
  expect(sources.filter(({ text }) => text.includes("XDG_DATA_HOME")).map(({ path }) => path)).toEqual([]);
});

test("every script that runs the built app builds its environment with appEnv", () => {
  const bypass = sources.filter(({ text }) =>
    isolatedVariables.test(text) || (/Contents\/MacOS\/ghostty|Contents\/MacOS", name/.test(text) && !/from "\.{1,2}\/(scripts\/)?(app-env|launch)"/.test(text)));
  expect(bypass.map(({ path }) => path)).toEqual([]);
});

test("appEnv isolates the app's own directories and leaves the agents' data directory the user's", () => {
  const home = "/tmp/rsn-test";
  const previous = process.env.XDG_DATA_HOME;
  const env = appEnv(home, { token: "t", extra: { EXTRA: "1" } });
  expect(env).toMatchObject({
    RESONANT_HOME: home, RESONANT_HARNESS_TOKEN: "t", XDG_CONFIG_HOME: `${home}/config`, XDG_STATE_HOME: `${home}/state`,
    XDG_CACHE_HOME: `${home}/cache`, CFFIXED_USER_HOME: `${home}/user`, EXTRA: "1",
  });
  expect(env.XDG_DATA_HOME).toBe(previous);
  expect(env.GHOSTTY_CONFIG_PATH).toBeUndefined();
  expect(appEnv(home, { resonantHome: false }).RESONANT_HOME).toBeUndefined();
});

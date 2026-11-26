import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { parseArgs } from "node:util";
import { compare, type Report } from "../parity/compare";
import type { Accepted, AppLayout, Mapping, Spec, Theme } from "../parity/model";
import { extractSpecs, frameIndex, mockPng, parityDir, readSpec } from "../parity/specs";
import { repoRoot, toolEnv } from "./env";

const usage = `Usage:
  bun resonant/scripts/parity.ts --frame <id> [--scene <name>] [--theme oldest-house|noctis] [--region <nodeId>]
  bun resonant/scripts/parity.ts --extract [--frame <id>]   (pen.dev must be open on design/resonant.pen)`;

const kitArgs = ["--package-path", "macos/ResonantKit", "--scratch-path", join(repoRoot, "macos/build/ResonantKit")];

function run(command: string[], cwd = repoRoot) {
  const result = Bun.spawnSync(command, { cwd, env: toolEnv, stderr: "pipe" });
  if (!result.success) throw new Error(`${command.join(" ")} failed:\n${result.stderr.toString().trim()}`);
  return result.stdout.toString();
}

function readJson<T>(path: string): T {
  return JSON.parse(readFileSync(path, "utf8"));
}

function readAccepted(): Accepted[] {
  const accepted = readJson<Accepted[]>(join(parityDir, "accepted.json"));
  const uncited = accepted.filter((entry) => !entry.reason.includes("design-decisions.md"));
  if (uncited.length) throw new Error(`accepted.json reasons must cite design-decisions.md: ${uncited.map((e) => e.node).join(", ")}`);
  return accepted;
}

/** Renders `scene` with resonant-gallery and returns its accessibility layout; the PNG lands at `png`. */
function renderScene(scene: string, theme: Theme, width: number, height: number, scale: number, png: string): AppLayout {
  run(["/usr/bin/swift", "build", ...kitArgs, "--product", "resonant-gallery"]);
  const gallery = join(repoRoot, "macos/build/ResonantKit/debug/resonant-gallery");
  return JSON.parse(run([gallery, "--dump-layout", scene, theme, String(width), String(height), String(scale), png]));
}

function table(rows: string[][]) {
  const widths = rows[0].map((_, column) => Math.max(...rows.map((row) => row[column].length)));
  return rows.map((row) => row.map((cell, column) => cell.padEnd(widths[column])).join("  ").trimEnd()).join("\n");
}

function format(report: Report, spec: Spec, regions: { name: string; percent?: number; diff: string }[]) {
  const open = report.findings.filter((finding) => !finding.accepted);
  const lines = [
    `Frame ${spec.frame.id} (${spec.frame.name})`,
    `${open.length} findings outside tolerance, ${report.findings.length - open.length} accepted`,
    "",
    table([
      ["element", "property", "mock", "app", "delta", "status"],
      ...report.findings.map((finding) => [
        `${finding.name} [${finding.node}]`, finding.property, finding.mock, finding.app,
        Number.isFinite(finding.delta) ? String(Math.round(finding.delta * 100) / 100) : "missing",
        finding.accepted ? `accepted: ${finding.accepted}` : "FAIL",
      ]),
    ]),
    "",
    "Pixel diff (pixelmatch, threshold 0.1)",
    table([["region", "mismatch", "diff"], ...regions.map((region) => [region.name, region.percent === undefined ? "outside render" : `${region.percent.toFixed(2)}%`, region.diff])]),
    "",
    `Unmapped painted nodes (${report.unmapped.length}), colour-checked by position only:`,
    ...report.unmapped.map((node) => `  ${node.name} [${node.id}] ${node.type}${node.text ? ` "${node.text.content}"` : ""}`),
    `Layout-only nodes: ${report.structural}. Ignored by mapping: ${report.ignored}.`,
    `Text nodes whose app font is not exposed (inside a button): ${report.fontUnmeasured.length}${report.fontUnmeasured.length ? ` (${report.fontUnmeasured.join(", ")})` : ""}`,
  ];
  return lines.join("\n") + "\n";
}

async function check(frame: string, options: { scene?: string; theme?: string; region?: string }) {
  if (!existsSync(join(parityDir, "node_modules"))) run(["bun", "install", "--frozen-lockfile"], parityDir);
  const { readPng, opaqueOrigin, pixel, ink, diffRegion } = await import("../parity/image");

  const mappingPath = join(parityDir, "mappings", `${frame}.json`);
  if (!existsSync(mappingPath)) throw new Error(`No mapping for frame ${frame}; add ${mappingPath} (see resonant/parity/README.md)`);
  const mapping = readJson<Mapping>(mappingPath);
  const spec = readSpec(frame);
  const scene = options.scene ?? mapping.scene;
  const theme = (options.theme ?? mapping.theme) as Theme;
  if (theme !== "oldest-house" && theme !== "noctis") throw new Error(`Unknown theme ${theme}`);
  const origin = spec.nodes.find((node) => node.id === (mapping.origin ?? frame))!;
  const scale = 2;

  const out = join(repoRoot, ".tmp/parity", `${frame}-${scene}-${theme}`);
  mkdirSync(out, { recursive: true });
  const appPng = join(out, "app.png");
  const layout = renderScene(scene, theme, origin.width, origin.height, scale, appPng);
  writeFileSync(join(out, "layout.json"), JSON.stringify(layout, null, 1));

  const app = readPng(appPng);
  const mock = readPng(await mockPng(frame));
  const frameOrigin = opaqueOrigin(mock);
  const root = spec.nodes[0];
  const offset = {
    x: frameOrigin.x + Math.round((origin.x - root.x) * scale),
    y: frameOrigin.y + Math.round((origin.y - root.y) * scale),
  };
  const at = (image: typeof app, shift: { x: number; y: number }, x: number, y: number) => {
    const px = Math.floor(x * scale) + shift.x, py = Math.floor(y * scale) + shift.y;
    return px >= 0 && py >= 0 && px < image.width && py < image.height ? pixel(image, px, py) : undefined;
  };
  const none = { x: 0, y: 0 };
  const report = compare(spec, mapping, layout, {
    mockPixel: (x, y) => at(mock, offset, x, y),
    appPixel: (x, y) => at(app, none, x, y),
    mockInk: (rect) => ink(mock, rect, scale, offset),
    appInk: (rect) => ink(app, rect, scale, none),
  }, readAccepted());

  const regionIds = options.region ? [options.region] : [...new Set([mapping.origin ?? frame, ...mapping.regions])];
  const regions = regionIds.map((id) => {
    const node = spec.nodes.find((candidate) => candidate.id === id);
    if (!node) throw new Error(`Region ${id} is not a node of frame ${frame}`);
    const rect = { x: node.x - origin.x, y: node.y - origin.y, width: node.width, height: node.height };
    const diff = join(out, `diff-${id.replaceAll("/", "_")}.png`);
    const percent = diffRegion(mock, offset, app, rect, scale, diff);
    return { name: `${node.name} [${id}]`, percent, diff: percent === undefined ? "-" : diff };
  });

  const text = format(report, spec, regions);
  writeFileSync(join(out, "findings.txt"), text);
  process.stdout.write(text + `\nOutput: ${out}\n`);
  return report.findings.some((finding) => !finding.accepted) ? 1 : 0;
}

try {
  const { values } = parseArgs({
    args: Bun.argv.slice(2),
    options: {
      frame: { type: "string" }, scene: { type: "string" }, theme: { type: "string" }, region: { type: "string" },
      extract: { type: "boolean" },
    },
  });
  if (values.extract) {
    const specs = await extractSpecs(values.frame ? [values.frame] : frameIndex().map((frame) => frame.id));
    for (const spec of specs) console.log(`${spec.frame.id}: ${spec.nodes.length} nodes`);
    process.exit(0);
  }
  if (!values.frame) throw new Error(usage);
  process.exit(await check(values.frame, values));
} catch (error) {
  console.error(error instanceof Error ? error.message : String(error));
  process.exit(2);
}

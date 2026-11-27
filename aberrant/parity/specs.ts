import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import type { Spec, SpecNode } from "./model";
import { penExecute } from "./pen";

export const parityDir = import.meta.dir;
const repoRoot = resolve(parityDir, "../..");
const penUri = `file://${join(repoRoot, "design/aberrant.pen")}`;
/** Mock PNGs are 1 MB each, so they stay out of git and are re-exported from pen.dev on demand. */
const mockDir = join(repoRoot, ".tmp/parity/mocks");

/** The frame index from `.tmp/design-decisions.md` ("Mocks: current frames"). */
export function frameIndex(): { id: string; title: string }[] {
  return JSON.parse(readFileSync(join(parityDir, "frames.json"), "utf8"));
}

function specPath(frame: string) {
  return join(parityDir, "specs", `${frame}.json`);
}

export function readSpec(frame: string): Spec {
  if (!existsSync(specPath(frame))) throw new Error(`No spec for frame ${frame}; run parity.ts --extract --frame ${frame}`);
  return JSON.parse(readFileSync(specPath(frame), "utf8"));
}

function prepareMockDir() {
  mkdirSync(mockDir, { recursive: true });
  const ignore = join(repoRoot, ".tmp/.gitignore");
  if (!existsSync(ignore)) writeFileSync(ignore, "*\n");
}

/** The 2x PNG of `frame` as pen.dev exports it, padded for the window's drop shadow. */
export async function mockPng(frame: string) {
  const path = join(mockDir, `${frame}.png`);
  if (!existsSync(path)) {
    prepareMockDir();
    await penExecute(penUri, `Export(${JSON.stringify([frame])}, "png", ${JSON.stringify(mockDir)}, { scale: 2 })`);
  }
  return path;
}

/** Regenerates `specs/<frame>.json` and the cached mock PNGs from the open pen.dev document. */
export async function extractSpecs(frames: string[]) {
  mkdirSync(join(parityDir, "specs"), { recursive: true });
  prepareMockDir();
  const snippet = readFileSync(join(parityDir, "snippet.js"), "utf8")
    .replace("__FRAMES__", JSON.stringify(frames))
    .replace("__EXPORT_DIR__", JSON.stringify(mockDir));
  const specs = new Map<string, Spec>();
  let current: Spec | undefined;
  for (const line of await penExecute(penUri, snippet)) {
    if (line.startsWith("FRAME ")) {
      current = { frame: JSON.parse(line.slice(6)), nodes: [] };
      specs.set(current.frame.id, current);
    } else if (line.startsWith("NODE ") && current) {
      current.nodes.push(round(JSON.parse(line.slice(5))));
    }
  }
  for (const frame of frames) {
    const spec = specs.get(frame);
    if (!spec) throw new Error(`pen.dev returned no nodes for frame ${frame}`);
    writeFileSync(specPath(frame), JSON.stringify(spec, null, 1) + "\n");
  }
  return [...specs.values()];
}

function round(node: SpecNode): SpecNode {
  const r = (value: number) => Math.round(value * 1000) / 1000;
  return { ...node, x: r(node.x), y: r(node.y), width: r(node.width), height: r(node.height) };
}

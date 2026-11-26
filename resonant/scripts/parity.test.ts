import { describe, expect, test } from "bun:test";
import { existsSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { clipToRender, compare, type RGBA, type Sampler } from "../parity/compare";
import type { Accepted, AppElement, Mapping, Spec, SpecNode } from "../parity/model";

const node = (fields: Partial<SpecNode> & Pick<SpecNode, "id">): SpecNode =>
  ({ name: fields.id, type: "frame", parent: "win", x: 0, y: 0, width: 10, height: 10, ...fields });

const spec: Spec = {
  frame: { id: "win", name: "Window" },
  nodes: [
    node({ id: "win", parent: null, width: 100, height: 100 }),
    node({ id: "button", x: 10, y: 20, width: 40, height: 20, fills: [{ color: "#112233" }] }),
    node({ id: "label", type: "text", parent: "button", x: 14, y: 24, width: 30, height: 12,
      text: { content: "Run", fontFamily: "SF Pro", fontSize: 12, fontWeight: "500" } }),
    node({ id: "badge", x: 60, y: 20, width: 8, height: 8, fills: [{ color: "#ff0000" }] }),
    node({ id: "group", x: 0, y: 60, width: 100, height: 40 }),
    node({ id: "lights", x: 4, y: 4, width: 20, height: 6, fills: [{ color: "#00ff00" }] }),
  ],
};

const mapping: Mapping = {
  frame: "win", scene: "s", theme: "noctis", regions: [],
  nodes: { button: { label: "Run", role: "AXButton" }, label: { label: "Run", role: "AXStaticText" } },
  ignore: { lights: "AppKit window buttons" },
};

const button: AppElement = { role: "AXButton", label: "Run", x: 10.4, y: 20, width: 40, height: 20 };
const label: AppElement = {
  role: "AXStaticText", label: "Run", x: 14, y: 24, width: 30, height: 12,
  font: { family: ".SF Pro", name: ".SFNS-Medium", size: 12.05, weight: 500 },
};

/** Mock and app paint every node the same colour unless `app` overrides a point's colour. */
function sampler(app: (x: number, y: number, mock: RGBA) => RGBA = (_x, _y, mock) => mock): Sampler {
  const at = (x: number, y: number): RGBA => {
    const hit = [...spec.nodes].reverse().find((candidate) => candidate.fills?.[0]?.color &&
      x >= candidate.x && x <= candidate.x + candidate.width && y >= candidate.y && y <= candidate.y + candidate.height);
    const hex = hit?.fills?.[0]?.color ?? "#000000";
    return [1, 3, 5].map((index) => parseInt(hex.slice(index, index + 2), 16)).concat(255) as RGBA;
  };
  return {
    mockPixel: at,
    appPixel: (x, y) => app(x, y, at(x, y)),
    mockInk: () => [255, 255, 255, 255],
    appInk: () => [255, 255, 255, 255],
  };
}

const run = (elements: AppElement[], options: { sample?: Sampler; accepted?: Accepted[]; mapping?: Mapping } = {}) =>
  compare(spec, options.mapping ?? mapping, { scene: "s", theme: "noctis", width: 100, height: 100, scale: 2, elements },
    options.sample ?? sampler(), options.accepted ?? []);

describe("compare", () => {
  test("geometry within 0.5 pt and font size within 0.1 pt pass", () => {
    expect(run([button, label]).findings).toEqual([]);
  });

  test("a 2 pt offset is a finding with delta 2", () => {
    const { findings } = run([{ ...button, y: 22 }, label]);
    expect(findings.map(({ node, property, delta }) => ({ node, property, delta }))).toEqual([
      { node: "button", property: "y", delta: 2 },
    ]);
  });

  test("a fill one step off in any channel is a finding; alpha may differ by 1", () => {
    const offByOne = sampler((x, y, [r, g, b]) => (y < 40 && x < 50 ? [r, g, b + 1, 254] : [r, g, b, 255]));
    const { findings } = run([button, label], { sample: offByOne });
    expect(findings.map(({ node, property, mock, app }) => ({ node, property, mock, app }))).toEqual([
      { node: "button", property: "fill", mock: "#112233", app: "#112234fe" },
    ]);
  });

  test("font family ignores AppKit's leading dot, but weight must match exactly", () => {
    const { findings } = run([button, { ...label, font: { ...label.font!, weight: 400 } }]);
    expect(findings.map(({ node, property }) => `${node}.${property}`)).toEqual(["label.font-weight"]);
  });

  test("an unmatched selector is reported as missing and sorts first", () => {
    const { findings } = run([{ ...button, y: 30 }]);
    expect(findings[0]).toMatchObject({ node: "label", delta: Infinity });
    expect(findings[1]).toMatchObject({ node: "button", property: "y", delta: 10 });
  });

  test("accepted entries mark their finding but keep it in the report", () => {
    const accepted = [{ frame: "win", node: "button", property: "y", reason: "design-decisions.md §2" }];
    const { findings } = run([{ ...button, y: 22 }, label], { accepted });
    expect(findings).toEqual([expect.objectContaining({ node: "button", accepted: "design-decisions.md §2" })]);
  });

  test("unmapped painted nodes are listed, layout-only ones counted, ignored subtrees skipped", () => {
    const report = run([button, label]);
    expect(report.unmapped.map((unmapped) => unmapped.id)).toEqual(["badge"]);
    expect(report.structural).toBe(2);
    expect(report.ignored).toBe(1);
  });

  test("a parent fill is sampled where its children do not cover it", () => {
    const wrongUnderLabel = sampler((x, y, mock) => (x >= 14 && x <= 44 && y >= 24 && y <= 36 ? [9, 9, 9, 255] : mock));
    expect(run([button, label], { sample: wrongUnderLabel }).findings).toEqual([]);
  });

  test("a mapping that names a node the spec lacks is rejected", () => {
    expect(() => run([], { mapping: { ...mapping, ignore: { gone: "renamed" } } })).toThrow("gone");
  });
});


/** One text node of 270 pt in a 100 pt-wide frame spec, mapped by `selector` to `element`. */
function textRun(
  nodeFields: Partial<SpecNode>, selector: Mapping["nodes"][string], element: AppElement,
) {
  const textSpec: Spec = {
    frame: { id: "win", name: "Window" },
    nodes: [
      node({ id: "win", parent: null, width: 400, height: 100 }),
      node({ id: "t", type: "text", x: 10, y: 20, width: 270, height: 17,
        text: { content: "+120", fontFamily: "SF Pro", fontSize: 12, fontWeight: "normal" }, ...nodeFields }),
    ],
  };
  const textMapping: Mapping = { frame: "win", scene: "s", theme: "noctis", regions: [], nodes: { t: selector }, ignore: {} };
  const sample: Sampler = { mockPixel: () => undefined, appPixel: () => undefined, mockInk: () => undefined, appInk: () => undefined };
  return compare(textSpec, textMapping,
    { scene: "s", theme: "noctis", width: 400, height: 100, scale: 2, elements: [element] }, sample, []);
}

const staticText = (fields: Partial<AppElement>): AppElement => ({
  role: "AXStaticText", label: "+120", x: 10, y: 20, width: 270, height: 17,
  font: { family: "SF Pro", name: "SFPro-Regular", size: 12, weight: 400 }, ...fields,
});

describe("text nodes", () => {
  test("a label the mapping pins is an accessibility alias, not a text mismatch", () => {
    const { findings } = textRun({}, { label: "120 lines added" }, staticText({ label: "120 lines added" }));
    expect(findings).toEqual([]);
  });

  test("a selector without a label still compares the visible text", () => {
    const { findings } = textRun({}, { role: "AXStaticText" }, staticText({ label: "+121" }));
    expect(findings.map(({ property, mock, app }) => ({ property, mock, app }))).toEqual([
      { property: "text", mock: "+120", app: "+121" },
    ]);
  });

  test("text inside a button is compared with the tap area it sits in, not equal to it", () => {
    const tap: AppElement = { role: "AXButton", label: "+120", x: 8, y: 14, width: 280, height: 26 };
    expect(textRun({}, { label: "+120" }, tap).findings).toEqual([]);
    const tooSmall = textRun({}, { label: "+120" }, { ...tap, height: 15 });
    expect(tooSmall.findings.map(({ property }) => property)).toEqual(["height"]);
  });

  test("a laid-out text frame narrower than the mock's wrapping box passes while it stays inside the box", () => {
    expect(textRun({}, { role: "AXStaticText" }, staticText({ x: 10, width: 188.5 })).findings).toEqual([]);
    expect(textRun({}, { role: "AXStaticText" }, staticText({ x: 100, width: 188.5 })).findings
      .map(({ property }) => property)).toEqual(["x", "width"]);
  });

  test("a laid-out frame wider than the mock box is a width finding", () => {
    const { findings } = textRun({}, { role: "AXStaticText" }, staticText({ width: 296 }));
    expect(findings.map(({ property, delta }) => ({ property, delta }))).toEqual([{ property: "width", delta: 26 }]);
  });
});

describe("scroll-view rows", () => {
  test("a 2 pt shift of a row inside a scroll area reads 2 pt", () => {
    const scroll: AppElement = { role: "AXScrollArea", x: 0, y: 0, width: 100, height: 100 };
    const planted = { ...button, y: button.y + 2 };
    const { findings } = run([scroll, planted, label]);
    expect(findings.map(({ node, property, delta }) => ({ node, property, delta }))).toEqual([
      { node: "button", property: "y", delta: 2 },
    ]);
  });
});

describe("clipToRender", () => {
  const render = { width: 320, height: 129 };

  test("a rect below or beside the render has nothing to diff", () => {
    expect(clipToRender({ x: 0, y: 129, width: 320, height: 300 }, render)).toBeUndefined();
    expect(clipToRender({ x: -50, y: 0, width: 40, height: 20 }, render)).toBeUndefined();
  });

  test("a rect that overhangs the render is cut to it", () => {
    expect(clipToRender({ x: 0, y: -41, width: 320, height: 855 }, render)).toEqual({ x: 0, y: 0, width: 320, height: 129 });
  });
});

describe.skipIf(!existsSync(join(import.meta.dir, "../parity/node_modules/pixelmatch")))("diffRegion", () => {
  test("a region outside the render reports no diff instead of crashing", async () => {
    const { diffRegion } = await import("../parity/image");
    const image = { width: 640, height: 258, data: new Uint8Array(640 * 258 * 4) };
    const output = join(tmpdir(), `parity-diff-${process.pid}.png`);
    expect(diffRegion(image, { x: 0, y: 0 }, image, { x: 0, y: 200, width: 320, height: 300 }, 2, output)).toBeUndefined();
  });
});

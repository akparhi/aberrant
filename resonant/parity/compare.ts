import type { Accepted, AppElement, AppLayout, Finding, Mapping, Property, Selector, Spec, SpecNode } from "./model";

export type Rect = { x: number; y: number; width: number; height: number };
export type RGBA = [number, number, number, number];

/** Reads colours from the mock and app renders. Rects and points are in points from the window's top-left. */
export type Sampler = {
  mockPixel(x: number, y: number): RGBA | undefined;
  appPixel(x: number, y: number): RGBA | undefined;
  mockInk(rect: Rect): RGBA | undefined;
  appInk(rect: Rect): RGBA | undefined;
};

const tolerance = { geometry: 0.5, colorChannel: 0, alpha: 1, fontSize: 0.1 } as const;

export type Report = {
  findings: Finding[];
  /** Mock nodes that paint something but have no mapping and are not ignored. */
  unmapped: SpecNode[];
  /** Layout-only nodes (no fill, stroke, text or glyph); checked through their painted descendants. */
  structural: number;
  ignored: number;
  /** Mapped text nodes whose app element exposes no font (text inside a button), so only geometry and ink are compared. */
  fontUnmeasured: string[];
};

const paintsTypes = new Set(["text", "icon", "path", "ellipse", "rectangle", "line", "polygon"]);

function paints(node: SpecNode) {
  return paintsTypes.has(node.type) || Boolean(node.fills?.length || node.strokes?.length);
}

/** The single solid colour a node fills with, or undefined for gradients, images and multi-paint fills. */
function solidFill(node: SpecNode) {
  if (node.type === "text" || node.type === "icon" || node.type === "path") return undefined;
  if (node.fills?.length !== 1) return undefined;
  if (node.arc && (node.arc.innerRadius > 0 || Math.abs(node.arc.sweepAngle) < 360)) return undefined;
  return node.fills[0].color;
}

function hasInk(node: SpecNode) {
  if (node.type === "text") return Boolean(node.text?.content.trim());
  return (node.type === "icon" || node.type === "path") && Boolean(node.fills?.some((fill) => fill.color));
}

function hex([r, g, b, a]: RGBA) {
  const channels = a === 255 ? [r, g, b] : [r, g, b, a];
  return "#" + channels.map((value) => value.toString(16).padStart(2, "0")).join("");
}

/** RGB must match exactly and alpha within 1/255; the delta is the largest channel difference. */
function colorFinding(node: SpecNode, property: Property, mock: RGBA, app: RGBA | undefined, missing: string): Finding | undefined {
  if (!app) return { node: node.id, name: node.name, property, mock: hex(mock), app: missing, delta: 255 };
  const rgb = Math.max(...[0, 1, 2].map((index) => Math.abs(mock[index] - app[index])));
  const alpha = Math.abs(mock[3] - app[3]);
  if (rgb <= tolerance.colorChannel && alpha <= tolerance.alpha) return undefined;
  return { node: node.id, name: node.name, property, mock: hex(mock), app: hex(app), delta: Math.max(rgb, alpha) };
}

function select(elements: AppElement[], selector: Selector): AppElement | undefined {
  const matches = elements.filter((element) =>
    (selector.label === undefined || element.label === selector.label) &&
    (selector.role === undefined || element.role === selector.role) &&
    (selector.id === undefined || element.identifier === selector.id));
  return matches[selector.index ?? 0];
}

/** CSS weight of a pen.dev `fontWeight` ("normal", "bold", "500"). */
function cssWeight(weight: string) {
  if (weight === "normal") return 400;
  if (weight === "bold") return 700;
  return Number(weight);
}

/** Compares family names without the leading dot and spacing AppKit uses for private system families. */
function sameFamily(mock: string, app: string) {
  const normalize = (family: string) => family.replace(/^\./, "").replace(/\s+/g, "").toLowerCase();
  return normalize(mock) === normalize(app);
}

/**
 * A point inside `node` that no descendant or later-drawn node covers, as far from every edge as the grid allows,
 * so the pixel there shows the node's own fill.
 */
function probePoint(node: SpecNode, covering: SpecNode[]): { x: number; y: number } | undefined {
  const radius = typeof node.cornerRadius === "number" ? node.cornerRadius : Math.max(0, ...(node.cornerRadius ?? [0]));
  const inset = Math.max(1, radius);
  const left = node.x + inset, top = node.y + inset;
  const right = node.x + node.width - inset, bottom = node.y + node.height - inset;
  if (right < left || bottom < top) return undefined;
  const steps = 24;
  let best: { x: number; y: number } | undefined;
  let bestClearance = 0.75;
  for (let i = 0; i <= steps; i++) {
    for (let j = 0; j <= steps; j++) {
      const x = left + ((right - left) * i) / steps;
      const y = top + ((bottom - top) * j) / steps;
      let clearance = Math.min(x - node.x, node.x + node.width - x, y - node.y, node.y + node.height - y);
      for (const other of covering) {
        const dx = Math.max(other.x - x, 0, x - (other.x + other.width));
        const dy = Math.max(other.y - y, 0, y - (other.y + other.height));
        clearance = Math.min(clearance, Math.hypot(dx, dy));
        if (clearance <= bestClearance) break;
      }
      if (clearance > bestClearance) [best, bestClearance] = [{ x, y }, clearance];
    }
  }
  return best;
}

/** Measures every in-scope mock node of `spec` against the app render described by `layout` and `sampler`. */
export function compare(spec: Spec, mapping: Mapping, layout: AppLayout, sampler: Sampler, accepted: Accepted[]): Report {
  const byId = new Map(spec.nodes.map((node) => [node.id, node]));
  const originId = mapping.origin ?? spec.frame.id;
  const origin = byId.get(originId);
  if (!origin) throw new Error(`Mapping origin ${originId} is not a node of frame ${spec.frame.id}`);
  for (const id of [...Object.keys(mapping.nodes), ...Object.keys(mapping.ignore), ...mapping.regions]) {
    if (!byId.has(id)) throw new Error(`Mapping for ${spec.frame.id} names ${id}, which the spec does not contain`);
  }
  const ancestors = (node: SpecNode) => {
    const chain: string[] = [];
    for (let parent = node.parent; parent; parent = byId.get(parent)?.parent ?? null) chain.push(parent);
    return chain;
  };

  const local = (node: SpecNode): SpecNode => ({ ...node, x: node.x - origin.x, y: node.y - origin.y });
  const scope = spec.nodes.filter((node) => node.id === originId || ancestors(node).includes(originId)).map(local);
  const ignoredRoots = new Set(Object.keys(mapping.ignore));
  const isIgnored = (node: SpecNode) => ignoredRoots.has(node.id) || ancestors(node).some((id) => ignoredRoots.has(id));
  const order = new Map(scope.map((node, index) => [node.id, index]));

  const report: Report = { findings: [], unmapped: [], structural: 0, ignored: 0, fontUnmeasured: [] };
  const add = (finding: Finding | undefined) => finding && report.findings.push(finding);

  for (const node of scope) {
    if (isIgnored(node)) {
      report.ignored++;
      continue;
    }
    const selector = mapping.nodes[node.id];
    if (selector) {
      const element = select(layout.elements, selector);
      if (!element) {
        add({ node: node.id, name: node.name, property: "x", mock: "present", app: `no element ${JSON.stringify(selector)}`, delta: Infinity });
      } else {
        for (const finding of compareGeometry(node, element)) add(finding);
        if (node.text) compareText(node, selector, element, add, report);
      }
    } else if (paints(node)) {
      report.unmapped.push(node);
    } else {
      report.structural++;
    }

    const fill = solidFill(node);
    if (fill && (node.opacity ?? 1) === 1) {
      const covering = scope.filter((other) => other.id !== node.id &&
        (order.get(other.id) ?? 0) > (order.get(node.id) ?? 0) && !ancestors(node).includes(other.id) && paints(other));
      const point = probePoint(node, covering);
      const mock = point && sampler.mockPixel(point.x, point.y);
      if (point && mock) add(colorFinding(node, "fill", mock, sampler.appPixel(point.x, point.y), "outside render"));
    }
    if (hasInk(node)) {
      const mock = sampler.mockInk(node);
      if (mock) add(colorFinding(node, "ink", mock, sampler.appInk(node), "nothing drawn"));
    }
  }

  for (const finding of report.findings) {
    const match = accepted.find((entry) => entry.frame === spec.frame.id && entry.node === finding.node &&
      entry.property === finding.property);
    if (match) finding.accepted = match.reason;
  }
  report.findings.sort((a, b) => score(b) - score(a));
  return report;
}

/** Roles whose accessibility frame is the hit target around their content, not the content itself. */
const tapAreaRoles = new Set(["AXButton", "AXLink", "AXCheckBox", "AXRadioButton", "AXMenuButton", "AXPopUpButton"]);

const right = (box: Rect) => box.x + box.width;
const bottom = (box: Rect) => box.y + box.height;

function geometryFinding(node: SpecNode, element: AppElement, property: "x" | "y" | "width" | "height"): Finding | undefined {
  const delta = Math.abs(node[property] - element[property]);
  if (delta <= tolerance.geometry) return undefined;
  return { node: node.id, name: node.name, property, mock: fmt(node[property]), app: fmt(element[property]), delta };
}

/**
 * Compares a mock node's box with the app element's frame. For a text node the two boxes mean different things:
 * the mock's is the text box (wider than the string when the text wraps or is left-aligned in a stretched box),
 * and the app reports the laid-out text frame, or for text in a button the whole tap area. So the laid-out frame
 * must sit inside the mock box, and the tap area must contain it.
 */
function compareGeometry(node: SpecNode, element: AppElement): Finding[] {
  const find = (properties: ("x" | "y" | "width" | "height")[]) =>
    properties.map((property) => geometryFinding(node, element, property)).filter((finding): finding is Finding => !!finding);
  const all = ["x", "y", "width", "height"] as const;
  if (!node.text) return find([...all]);

  const slack = tolerance.geometry;
  if (tapAreaRoles.has(element.role)) {
    const overshoot = (property: "width" | "height", amount: number): Finding[] => amount > slack
      ? [{ node: node.id, name: node.name, property, mock: fmt(node[property]), app: `tap area ${fmt(element[property])}`, delta: amount }]
      : [];
    return [
      ...overshoot("width", Math.max(element.x - node.x, right(node) - right(element))),
      ...overshoot("height", Math.max(element.y - node.y, bottom(node) - bottom(element))),
    ];
  }

  const inside = element.x >= node.x - slack && right(element) <= right(node) + slack;
  return find(inside && element.width < node.width ? ["y", "height"] : [...all]);
}

function compareText(
  node: SpecNode, selector: Selector, element: AppElement, add: (finding: Finding | undefined) => void, report: Report,
) {
  const text = node.text!;
  // A label the mapping pins is the author's name for the element ("120 lines added" for "+120"), not its visible text.
  const pinnedAlias = selector.label !== undefined;
  if (!pinnedAlias && element.role === "AXStaticText" && element.label !== undefined && element.label !== text.content) {
    add({ node: node.id, name: node.name, property: "text", mock: text.content, app: element.label, delta: 1 });
  }
  if (!element.font) {
    report.fontUnmeasured.push(node.id);
    return;
  }
  if (text.fontFamily && !sameFamily(text.fontFamily, element.font.family)) {
    add({ node: node.id, name: node.name, property: "font-family", mock: text.fontFamily, app: element.font.family, delta: 1 });
  }
  const weight = Math.abs(cssWeight(text.fontWeight) - element.font.weight);
  if (weight > 0) {
    add({ node: node.id, name: node.name, property: "font-weight", mock: String(cssWeight(text.fontWeight)), app: String(element.font.weight), delta: weight });
  }
  const size = Math.abs((text.fontSize ?? 0) - element.font.size);
  if (size > tolerance.fontSize) {
    add({ node: node.id, name: node.name, property: "font-size", mock: fmt(text.fontSize ?? 0), app: fmt(element.font.size), delta: size });
  }
}

/** Orders findings worst first: each delta in multiples of its tolerance unit. */
function score(finding: Finding) {
  if (!Number.isFinite(finding.delta)) return Infinity;
  switch (finding.property) {
    case "x": case "y": case "width": case "height": return finding.delta / tolerance.geometry;
    case "font-size": return finding.delta / tolerance.fontSize;
    case "font-weight": return finding.delta / 10;
    case "font-family": case "text": return 50;
    case "fill": case "ink": return finding.delta;
  }
}

function fmt(value: number) {
  return String(Math.round(value * 100) / 100);
}

/** The part of `rect` inside a render of `render` size, or undefined when none of it is. */
export function clipToRender(rect: Rect, render: { width: number; height: number }): Rect | undefined {
  const x = Math.max(0, rect.x), y = Math.max(0, rect.y);
  const width = Math.min(render.width, right(rect)) - x, height = Math.min(render.height, bottom(rect)) - y;
  return width > 0 && height > 0 ? { x, y, width, height } : undefined;
}

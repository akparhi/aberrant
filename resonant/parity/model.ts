/** Shapes shared by the parity tool: mock specs from pen.dev, app layouts from resonant-gallery, and findings. */

export type Theme = "oldest-house" | "noctis";

export type Paint = { color?: string; gradient?: string[]; other?: string };

export type SpecText = {
  content: string;
  color?: string;
  fontFamily?: string;
  fontSize?: number;
  fontWeight: string;
  lineHeight?: number;
  letterSpacing?: number;
};

/** A visible mock node. `x` and `y` are absolute, in points from the frame's top-left corner. */
export type SpecNode = {
  id: string;
  name: string;
  type: string;
  parent: string | null;
  x: number;
  y: number;
  width: number;
  height: number;
  component?: { id: string; name: string };
  fills?: Paint[];
  strokes?: (Paint & { width: number | Record<string, number> })[];
  cornerRadius?: number | number[];
  opacity?: number;
  effect?: unknown;
  icon?: { name: string; library: string };
  /** Ellipse sweep; a ring or a partial sweep is not a solid fill. */
  arc?: { innerRadius: number; startAngle: number; sweepAngle: number };
  text?: SpecText;
};

export type Spec = { frame: { id: string; name: string }; nodes: SpecNode[] };

export type AppFont = { family: string; name: string; size: number; weight: number };

/** One accessibility element of a gallery render, in points from the scene's top-left corner. */
export type AppElement = {
  identifier?: string;
  role: string;
  label?: string;
  x: number;
  y: number;
  width: number;
  height: number;
  font?: AppFont;
};

export type AppLayout = { scene: string; theme: Theme; width: number; height: number; scale: number; elements: AppElement[] };

/** Picks one app element. Every given field must match; `index` breaks ties in document order. */
export type Selector = { label?: string; role?: string; id?: string; index?: number };

/** `resonant/parity/mappings/<frame>.json`. */
export type Mapping = {
  frame: string;
  scene: string;
  theme: Theme;
  /** The window node inside the frame; its top-left is the scene's origin and its size the render size. */
  origin?: string;
  /** Mock node id to the app element it is measured against. */
  nodes: Record<string, Selector>;
  /** Mock node id to the reason its subtree is not compared. */
  ignore: Record<string, string>;
  /** Mock node ids whose bounds get their own pixel diff. */
  regions: string[];
};

export type Accepted = { frame: string; node: string; property: string; reason: string };

export type Property = "x" | "y" | "width" | "height" | "fill" | "ink" | "text" | "font-family" | "font-weight" | "font-size";

export type Finding = {
  node: string;
  name: string;
  property: Property;
  mock: string;
  app: string;
  /** Distance from the mock value, in points, CSS weight steps, or 0...255 channel units for colours. */
  delta: number;
  accepted?: string;
};

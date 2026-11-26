// Writes resonant.lottie, the dotLottie source of the Resonant agent cursor.
// Usage: bun resonant/cua/cursor-theme/build-theme.ts [--output <path>]
// Compile with `cua-cursor-theme build <file> --output <theme.cua-theme>`.
import { mkdirSync, rmSync, mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";

export const themeId = "dev.resonant.cursor.resonant";

const CANVAS = 128;
const FPS = 30;
const HOTSPOT = [40, 30] as const;
const INDIGO = [0.478, 0.424, 1, 1];
const WHITE = [1, 1, 1, 1];

type Json = Record<string, unknown>;
type Pt = [number, number];

const still = (k: unknown): Json => ({ a: 0, k });
const tween = (keys: [number, number | number[]][]): Json => ({
  a: 1,
  k: keys.map(([t, v], i) => ({
    t,
    s: [v].flat(),
    ...(i + 1 < keys.length && {
      e: [keys[i + 1][1]].flat(),
      i: { x: [0.25], y: [1] },
      o: { x: [0.2], y: [0.75] },
    }),
  })),
});

const polyline = (pts: Pt[], closed = false, nm = "Path"): Json => ({
  ty: "sh",
  nm,
  ks: still({ i: pts.map(() => [0, 0]), o: pts.map(() => [0, 0]), v: pts, c: closed }),
});
const ellipse = (x: number, y: number, d: number): Json => ({
  ty: "el", nm: "Ring", p: still([x, y]), s: still([d, d]), d: 1,
});
const roundRect = (x: number, y: number, w: number, h: number, r: number): Json => ({
  ty: "rc", nm: "Rect", p: still([x, y]), s: still([w, h]), r: still(r), d: 1,
});
const stroke = (c: number[], w: number, o = 100): Json => ({
  ty: "st", c: still(c), o: still(o), w: still(w), lc: 2, lj: 2, ml: 4,
});
const fill = (c: number[]): Json => ({ ty: "fl", c: still(c), o: still(100), r: 1 });
const identity = (): Json => ({
  ty: "tr", p: still([0, 0]), a: still([0, 0]), s: still([100, 100]),
  r: still(0), o: still(100), sk: still(0), sa: still(0),
});

interface Motion { p?: Json; s?: Json; r?: Json; o?: Json }

function layer(ind: number, nm: string, shapes: Json[], frames: number, m: Motion = {}): Json {
  const [hx, hy] = HOTSPOT;
  return {
    ddd: 0, ind, ty: 4, nm, sr: 1,
    ks: {
      o: m.o ?? still(100), r: m.r ?? still(0), p: m.p ?? still([hx, hy]),
      a: still([hx, hy]), s: m.s ?? still([100, 100]),
    },
    ao: 0, shapes: [...shapes, identity()], ip: 0, op: frames, st: 0, bm: 0,
  };
}

// Arrow with a vertical left edge and an off-centre notch, tip on the hotspot.
const ARROW: Pt[] = [[40, 30], [40, 88], [54, 75], [64, 98], [75, 93], [65, 71], [84, 71]];
const arrowPath = polyline(ARROW, true, "Cursor");

function cursor(frames: number, m: Motion = {}): Json[] {
  const halo = [[40, 4], [28, 6], [18, 9]].map(([w, o], i) =>
    layer(i + 1, `Cursor glow ${w}`, [arrowPath, stroke(INDIGO, w, o)], frames, m));
  return [...halo, layer(4, "Cursor body", [arrowPath, fill(INDIGO), stroke(WHITE, 5)], frames, m)];
}

// A cue is drawn twice: a white outline under the indigo line, so it reads on any background.
function cue(geometry: Json[], frames: number, m: Motion, width = 4): Json[] {
  return [
    layer(10, "Cue outline", [...geometry, stroke(WHITE, width + 3)], frames, m),
    layer(11, "Cue", [...geometry, stroke(INDIGO, width)], frames, m),
  ];
}

const [hx, hy] = HOTSPOT;
const ring = (d: number) => [ellipse(hx, hy, d)];
const pulse = (from: number, to: number, start = 0, end = 40): Motion => ({
  s: tween([[start, from], [end, to]].map(([t, v]) => [t, [v, v]] as [number, number[]])),
  o: tween([[start, 100], [end, 0]]),
});
const grow = (start: number, end: number): Motion => pulse(30, 100, start, end);

function animation(name: string, frames: number, layers: Json[]): Json {
  return {
    v: "5.12.2", fr: FPS, ip: 0, op: frames, w: CANVAS, h: CANVAS, nm: name,
    ddd: 0, assets: [], layers: layers.reverse(), markers: [],
  };
}

const around = (dx: number, dy: number, pts: Pt[]) => pts.map(([x, y]): Pt => [x + dx, y + dy]);
const at = (x: number, y: number): Motion => ({ p: still([x, y]) });

const animations: Record<string, { still: number; build: () => Json }> = {
  idle: { still: 0, build: () => animation("action_idle", 1, cursor(1)) },
  observe: {
    still: 18,
    build: () => animation("action_observe", 48, [
      ...cursor(48), ...cue(ring(70), 48, grow(0, 36), 3), ...cue(ring(70), 48, grow(12, 48), 3),
    ]),
  },
  click: {
    still: 8,
    build: () => animation("action_click", 20, [
      ...cursor(20, { s: tween([[0, [100, 100]], [5, [88, 88]], [14, [100, 100]]]), p: still([hx, hy]) }),
      ...cue(ring(40), 20, pulse(40, 160, 4, 20)),
    ]),
  },
  drag: {
    still: 20,
    build: () => animation("action_drag", 24, [
      ...cursor(24), ...cue(ring(44), 24, { o: tween([[0, 0], [10, 100]]) }),
    ]),
  },
  scroll: {
    still: 16,
    build: () => animation("action_scroll", 32, [
      ...cursor(32),
      ...cue([polyline([[92, 36], [100, 28], [108, 36]]), polyline([[92, 54], [100, 62], [108, 54]])], 32,
        { p: tween([[0, [hx, hy - 4]], [16, [hx, hy + 4]], [32, [hx, hy - 4]]]) }),
    ]),
  },
  text: {
    still: 8,
    build: () => animation("action_text", 30, [
      ...cursor(30),
      ...cue([polyline([[96, 20], [96, 56]])], 30,
        { o: tween([[0, 100], [14, 100], [15, 0], [29, 0], [30, 100]]) }),
    ]),
  },
  key: {
    still: 8,
    build: () => animation("action_key", 20, [
      ...cursor(20),
      ...cue([roundRect(100, 44, 28, 28, 7)], 20,
        { s: tween([[0, [100, 100]], [6, [84, 84]], [14, [100, 100]]]), p: still([100, 44]) }),
    ]),
  },
  navigate: {
    still: 12,
    build: () => animation("action_navigate", 24, [
      ...cursor(24),
      ...cue([polyline(around(0, 0, [[92, 40], [112, 40], [104, 32]])), polyline([[112, 40], [104, 48]])], 24,
        { p: tween([[0, [hx - 10, hy]], [18, [hx + 6, hy]]]), o: tween([[0, 0], [6, 100], [18, 100], [24, 0]]) }),
    ]),
  },
  app: {
    still: 18,
    build: () => animation("action_app", 36, [
      ...cursor(36),
      ...cue([roundRect(104, 40, 30, 30, 8)], 36, {
        s: tween([[0, [40, 40]], [14, [110, 110]], [24, [100, 100]]]),
        o: tween([[0, 0], [8, 100], [28, 100], [36, 0]]), p: still([104, 40]),
      }),
    ]),
  },
  transfer: {
    still: 16,
    build: () => animation("action_transfer", 32, [
      ...cursor(32),
      ...cue([ellipse(100, 40, 8)], 32, {
        p: tween([[0, [100, 40]], [32, [100, 80]]]), o: tween([[0, 0], [8, 100], [24, 100], [32, 0]]),
      }, 5),
    ]),
  },
  record: {
    still: 16,
    build: () => animation("action_record", 32, [
      ...cursor(32),
      layer(10, "Record dot outline", [ellipse(104, 36, 14), stroke(WHITE, 4)], 32,
        { p: still([104, 36]), o: tween([[0, 100], [16, 35], [32, 100]]) }),
      layer(11, "Record dot", [ellipse(104, 36, 14), fill([1, 0.3, 0.35, 1])], 32,
        { p: still([104, 36]), o: tween([[0, 100], [16, 35], [32, 100]]) }),
    ]),
  },
  system: {
    still: 18,
    build: () => animation("action_system", 48, [
      ...cursor(48),
      ...cue([polyline([[100, 28], [112, 28], [112, 40]]), polyline([[100, 52], [88, 52], [88, 40]])], 48, {
        r: tween([[0, -20], [24, 60], [36, 0], [48, 0]]),
        o: tween([[0, 0], [6, 100], [36, 100], [44, 0], [48, 0]]), p: still([100, 40]),
      }),
    ]),
  },
};

const json = (v: unknown) => `${JSON.stringify(v)}\n`;

export function themeFiles(): Record<string, string> {
  const files: Record<string, string> = {};
  for (const [name, a] of Object.entries(animations)) files[`a/action_${name}.json`] = json(a.build());
  files["manifest.json"] = json({
    version: "2",
    generator: "Resonant cursor generator",
    animations: Object.keys(animations).map((n) => ({ id: `action_${n}`, name: `action_${n}` })),
  });
  files["cua/theme.json"] = json({
    schema: "cua.cursor-theme/2",
    id: themeId,
    name: "Resonant",
    version: "1.0.0",
    author: "Resonant",
    license: "MIT",
    compatibility: { profile: "cua-driver-actions-v2", semantics: 2 },
    canvas: { width: CANVAS, height: CANVAS, fps: FPS },
    hotspot: { x: HOTSPOT[0], y: HOTSPOT[1] },
    actions: Object.fromEntries(
      Object.entries(animations).map(([n, a]) => [n, { animation: `action_${n}`, still_frame: a.still }]),
    ),
  });
  return files;
}

export function writeLottie(output: string) {
  const dir = mkdtempSync(join(tmpdir(), "resonant-theme-"));
  try {
    const names = Object.keys(themeFiles()).sort();
    for (const [name, text] of Object.entries(themeFiles())) {
      mkdirSync(dirname(join(dir, name)), { recursive: true });
      writeFileSync(join(dir, name), text);
    }
    mkdirSync(dirname(output), { recursive: true });
    rmSync(output, { force: true });
    // -X drops timestamps and uid/gid, so the archive is reproducible.
    const zip = Bun.spawnSync(["/usr/bin/zip", "-q", "-X", "-9", output, ...names], { cwd: dir });
    if (!zip.success) throw new Error(`zip failed: ${zip.stderr.toString()}`);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

if (import.meta.main) {
  const args = Bun.argv.slice(2);
  const output = resolve(args[0] === "--output" && args[1] ? args[1] : join(import.meta.dir, "resonant.lottie"));
  writeLottie(output);
  console.log(output);
}

# Mock parity

`resonant/scripts/parity.ts` measures a gallery scene against a mock frame in `design/resonant.pen` and lists every difference outside tolerance, worst first. Use it instead of comparing screenshots by eye.

## Run it

```sh
bun resonant/scripts/parity.ts --frame z7betm
bun resonant/scripts/parity.ts --frame c4F9HF --theme noctis --region CgrZN
```

| Flag | Meaning |
| --- | --- |
| `--frame <id>` | Mock frame. It needs `specs/<id>.json` and `mappings/<id>.json`. |
| `--scene <name>` | Gallery scene to render. Defaults to the mapping's `scene`. |
| `--theme oldest-house\|noctis` | Defaults to the mapping's `theme`. |
| `--region <nodeId>` | Pixel-diff only this node's bounds. By default the tool diffs the window and each of the mapping's `regions`. |

The run writes to `.tmp/parity/<frame>-<scene>-<theme>/`:

- `app.png` is the gallery render at 2x.
- `layout.json` is the accessibility geometry the app exposed.
- `diff-<node>.png` is the pixelmatch diff of each region.
- `findings.txt` is the printed report.

Exit codes:

- 0 means every finding is inside tolerance or accepted.
- 1 means at least one finding is open.
- 2 means the run itself failed, for example a build error or a bad mapping.

The first run installs pixelmatch and pngjs into `resonant/parity/node_modules` with `bun install --frozen-lockfile`.

## Tolerances

| Property | Tolerance |
| --- | --- |
| x, y, width, height | 0.5 pt |
| Fill and ink colour | Exact RGB hex. Alpha within 1/255. |
| Font family | Exact, ignoring AppKit's leading dot and spaces (`.AppleSystemUIFont` matches `AppleSystemUIFont`). |
| Font weight | Exact, on the CSS 100 to 900 scale. |
| Font size | 0.1 pt |
| Text content | Exact |

The pixel diff uses pixelmatch with threshold 0.1 and reports a mismatch percentage per region. It is a guide for spotting what the mapping does not cover. It does not pass or fail the run.

## Accept a difference

Add an entry to `accepted.json` to keep an intended difference from failing the run:

```json
[{ "frame": "z7betm", "node": "PxjIq", "property": "font-family", "reason": "design-decisions.md <section>: why the app differs on purpose" }]
```

The reason must cite `design-decisions.md`. The tool rejects the file otherwise. Accepted findings stay in the table and are marked `accepted`.

## Add a frame

1. Open `design/resonant.pen` in pen.dev and extract the frame: `bun resonant/scripts/parity.ts --extract --frame <id>`. Run `--extract` without `--frame` to refresh every frame in `frames.json`. Never edit `specs/*.json` by hand.
2. Add or reuse a gallery scene whose fixtures show the same text as the mock: same project names, tab titles and counts. Scenes for parity live in `macos/ResonantKit/Sources/ResonantUI/Gallery/Scenes/MockScenes.swift`. Without matching fixtures, label selectors find nothing and every row reports as missing.
3. Write `mappings/<id>.json`:

   ```json
   {
    "frame": "<id>",
    "scene": "mock-main",
    "theme": "oldest-house",
    "origin": "<window node, optional; defaults to the frame>",
    "nodes": { "<mock node id>": { "label": "Add Project", "role": "AXButton", "index": 0 } },
    "ignore": { "<mock node id>": "why this subtree is not compared" },
    "regions": ["<mock node id to pixel-diff>"]
   }
   ```

   - `nodes` maps a mock node to one element in the scene's `layout.json`. A selector matches on `label`, `role` and `id` (the accessibility identifier). `index` picks among several matches in document order.
   - `ignore` skips a node and its whole subtree. Examples are AppKit's traffic lights and Ghostty's terminal content, which the gallery cannot draw.
4. Run the tool. The report lists the painted mock nodes that are still unmapped. Map the ones whose geometry matters.

To find selectors, run the tool once and read `.tmp/parity/<run>/layout.json`. Spec node ids are in `specs/<id>.json`.

## How it measures

### Mock side

`specs/<frame>.json` holds one record per visible node:

- its absolute frame in pt;
- its component;
- its fills and strokes as hex;
- its corner radius and opacity;
- its ellipse arc;
- its text and font.

`snippet.js` runs inside pen.dev through the pen.dev MCP server, which `pen.ts` spawns. The exported mock PNG is cached in `.tmp/parity/mocks/`, because each one is about 1 MB at 2x. The tool finds the window inside the drop-shadow padding as the first fully opaque pixel.

### App side

`resonant-gallery --dump-layout` renders the scene off screen at 2x into a bitmap. It then walks the SwiftUI accessibility tree and writes each element's frame, role, label and, for static text, the resolved font. See `GalleryLayout.swift`.

The tool reads geometry from the accessibility tree for three reasons:

- It is public AppKit API.
- It reports absolute frames for SwiftUI views with no product code changes.
- Elements carry the same labels the user sees, so mappings read as plain text.

Two alternatives fell short:

- SwiftUI's `_ViewDebug` data is private and gives positions relative to each container.
- Accessibility identifiers cannot tell sidebar elements from tab elements, because an identifier on a container propagates to every element inside it and overrides the inner ones.

Accessibility has two limits:

- AppKit exposes a font only on static text, so text inside a button gets geometry and ink checks but no font check. The report lists these nodes. `_ViewDebug` is the upgrade path if button fonts matter.
- A frame is the hit target, not the painted glyph. For example, an icon inside a 24 pt button reports the button's frame, so map the button, not the icon.
- A text node mapped to a button is compared with the button as a tap area: the button must contain the text box, and only an overshoot is a finding.
- A text node's mock box is a wrapping box. The app reports the laid-out text frame, so a frame narrower than the box and inside it passes; a frame wider than the box, or outside it, is a finding.
- A `label` in a mapping selector is the accessibility label, which may differ from the visible text ("120 lines added" for "+120"). The text check runs only for selectors without a label.

### Colour

Colour is checked by position, so it also covers nodes with no mapping:

- **Fill.** For each node with one solid fill, the tool picks the point farthest from every child and every later-drawn node. It compares the mock and app pixels at that point.
- **Ink.** For text, icons and paths, the background is the most common colour in a 2 px ring around the node's rect. Ink is the in-rect pixel farthest from that background. Differences under 24 per channel count as no ink, which the report shows as `nothing drawn`.

### Pixel diff

pixelmatch is pure JavaScript, ships its own types and runs inside bun. odiff was the runner-up. It is faster, but it is a native binary per platform, and these 1440x900 regions do not need the speed.

## Files

| Path | Role |
| --- | --- |
| `resonant/scripts/parity.ts` | CLI. Builds the gallery, renders, compares, prints. |
| `compare.ts` | Pure comparison and tolerances. Tested in `resonant/scripts/parity.test.ts`. |
| `image.ts` | PNG reading, ink sampling, window origin, pixel diff. |
| `specs.ts`, `pen.ts`, `snippet.js` | Spec extraction from pen.dev. |
| `model.ts` | Shared types for specs, layouts, mappings and findings. |
| `frames.json` | Frame ids from the design-decisions index. |
| `mappings/`, `accepted.json` | Checked-in mapping and accepted differences. |

const frameIds = __FRAMES__;
const exportDir = __EXPORT_DIR__;
const options = { resolveInstances: true, resolveVariables: true };
const hex = (value) => typeof value === "string" ? value.toLowerCase() : undefined;
function paint(value) {
  if (value == null) return [];
  if (Array.isArray(value)) return value.flatMap(paint);
  if (typeof value === "string") return [{ color: hex(value) }];
  if (value.enabled === false) return [];
  if (value.type === "color") return [{ color: hex(value.color) }];
  if (value.type === "gradient") return [{ gradient: (value.colors || []).map((stop) => hex(stop.color)) }];
  return [{ other: value.type || "unknown" }];
}
function absolute(ctx) {
  let x = 0, y = 0;
  for (let c = ctx; c && c.parentCtx; c = c.parentCtx) { x += c.bounds.x; y += c.bounds.y; }
  return { x, y };
}
const componentNames = {};
function component(id) {
  const raw = Get(id, { depth: 0 });
  if (!raw || raw.type !== "ref" || !raw.ref) return undefined;
  if (!(raw.ref in componentNames)) {
    try { componentNames[raw.ref] = Get(raw.ref, { depth: 0 }).name || ""; } catch (error) { componentNames[raw.ref] = ""; }
  }
  return { id: raw.ref, name: componentNames[raw.ref] };
}
for (const frameId of frameIds) {
  const root = Get(frameId, { depth: 0 });
  Print("FRAME " + JSON.stringify({ id: frameId, name: root.name || "" }));
  Get(frameId, (n, c) => {
    if (n.enabled === false) { c.skipChildren(); return undefined; }
    const at = absolute(c);
    const node = {
      id: n.id, name: n.name || "", type: n.type,
      parent: c.parentCtx ? c.parentCtx.node.id : null,
      x: at.x, y: at.y, width: c.bounds.width, height: c.bounds.height,
    };
    const comp = component(n.id);
    if (comp) node.component = comp;
    const fills = paint(n.fill);
    if (fills.length && n.type !== "text") node.fills = fills;
    if (n.stroke != null) node.strokes = paint(n.stroke).map((p) => ({ ...p, width: n.strokeWidth ?? 1 }));
    if (n.cornerRadius != null) node.cornerRadius = n.cornerRadius;
    if (n.opacity != null) node.opacity = n.opacity;
    if (n.effect != null) node.effect = n.effect;
    if (n.type === "ellipse" && (n.innerRadius != null || n.sweepAngle != null)) {
      node.arc = { innerRadius: n.innerRadius ?? 0, startAngle: n.startAngle ?? 0, sweepAngle: n.sweepAngle ?? 360 };
    }
    if (n.type === "icon") node.icon = { name: n.icon, library: n.library };
    if (n.type === "text") {
      node.text = {
        content: n.content ?? "", color: fills[0] && fills[0].color, fontFamily: n.fontFamily,
        fontSize: n.fontSize, fontWeight: String(n.fontWeight ?? "normal"),
        lineHeight: n.lineHeight, letterSpacing: n.letterSpacing,
      };
    }
    Print("NODE " + JSON.stringify(node));
    return undefined;
  }, options);
}
if (exportDir) Export(frameIds, "png", exportDir, { scale: 2 });

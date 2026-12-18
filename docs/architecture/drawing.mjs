// Glint — architecture diagram, drawn as an isometric technical drawing (SVG).
//
// Every point comes from k.iso(x, y, z) via the copied kernel in ./isometric.mjs.
// svgForFrame(t) is a pure function of time t in seconds, 0 <= t <= 10 (one seamless loop).
// Colours are the default bdesign tokens (light + dark) from ./tokens.mjs.
import { createIso, depthSort, fit } from "./isometric.mjs";
import { BDESIGN_TOKENS } from "./tokens.mjs";

export const WIDTH = 1440;
export const PADDING = 44;
export const LABEL_ROW = 96;
export const DURATION = 10;
export const FPS = 30;
export const HOLD_TIME = 5.7; // quiet stretch where every part is at its final state
export const BASENAME = "glint-architecture";
export const TOKENS_SOURCE = "bdesign";
export const TOKENS = BDESIGN_TOKENS;

export const PAGE = {
  eyebrow: "glint · docs",
  title: "Architecture",
  lede: "A Mac menu-bar app reads the selection, asks a FastAPI gateway for the answer, and streams it back from llama.cpp. Optional TTS speaks it sentence by sentence and Prometheus watches metrics. The loop shows that path end to end.",
  caption: "Glint.app → gateway :8787 → llama.cpp :8080 / tts :8000 · Prometheus :9090",
  legend: "accent = lights, flow pips, active keys and TTS/metrics state",
  storageKey: "glint-arch-theme",
};

export const SVG_TITLE = "glint — architecture";
export const SVG_DESC =
  "Isometric architecture diagram of Glint. The Mac menu-bar app Glint.app reads the selection through Accessibility and shows a glass panel; it calls the FastAPI gateway on port 8787 over HTTP and SSE. The gateway sends OpenAI chat requests to llama.cpp on port 8080, backed by a GGUF model volume, and streams deltas back. An optional Kokoro TTS service on port 8000 speaks sentences, and optional Prometheus on port 9090 scrapes gateway metrics.";

/* ---------------------------------------------------------------------------------------------
 * Parts (world units). x runs to the lower right, y to the lower left, z up.
 * ------------------------------------------------------------------------------------------- */
const macBase = { x: 0, y: 0, z: 0, w: 54, d: 40, h: 3, r: 3 };
const panel = { x: 8, y: 6, z: 3, w: 42, d: 30, h: 4.5, r: 2 };
const PANEL_TOP = panel.z + panel.h;
const gateway = { x: 64, y: 0, z: 0, w: 30, d: 28, h: 22, r: 2 };
const GATE_TOP = gateway.z + gateway.h;
const llama = { x: 112, y: 0, z: 0, w: 34, d: 28, h: 18, r: 2 };
const LLAMA_TOP = llama.z + llama.h;
const ggufDrum = { x: 158, y: 12, z: 0, radius: 8, h: 8 };
const ggufBox = { x: 150, y: 4, z: 0, w: 16, d: 16, h: 8 };
const tts = { x: 108, y: 44, z: 0, w: 26, d: 20, h: 12, r: 2 };
const TTS_TOP = tts.z + tts.h;
const prom = { x: 64, y: 48, z: 0, w: 20, d: 16, h: 9, r: 1.5 };
const PROM_TOP = prom.z + prom.h;
const BAR_H = [3, 5, 4, 6.5];
const barBoxes = BAR_H.map((h, i) => ({
  x: 66.6 + i * 4.0,
  y: 52,
  z: PROM_TOP,
  w: 2.8,
  d: 5,
  h,
  r: 0.4,
}));
const KEY_X = [11, 20, 29, 38];
const KEY_Y = 28;
const KEY_W = 7.5;
const KEY_D = 4.4;

const allBoxes = [macBase, panel, gateway, llama, ggufBox, tts, prom, ...barBoxes];

/* ---------------------------------------------------------------------------------------------
 * Frame and projection: fit() over every box at its raised position, plus a band above for labels.
 * ------------------------------------------------------------------------------------------- */
const frame = fit(allBoxes, { width: WIDTH, pad: PADDING });
export const HEIGHT = frame.height + LABEL_ROW;
const k = createIso({ scale: frame.scale, origin: [frame.origin[0], frame.origin[1] + LABEL_ROW] });

/* ---------------------------------------------------------------------------------------------
 * Timing (seconds inside the 10 s loop).
 * ------------------------------------------------------------------------------------------- */
const T = {
  pipMacGateway: [0.55, 1.0], // selection → gateway (translate request)
  keyTranslate: 0.85, // first panel key turns on
  gatewayOn: 1.0,
  pipGatewayLlama: [1.12, 1.62], // gateway → llama.cpp chat request
  fan: [1.35, 2.95], // two full turns, lands back on the static drawing
  llamaOn: 1.5,
  deltaPips: [
    [1.8, 2.15],
    [2.05, 2.4],
    [2.3, 2.65],
  ], // SSE deltas returning llama → gateway
  resultLines: [1.95, 2.2, 2.45], // panel result lines appear as deltas arrive
  doneAt: 2.65,
  pipReadToGateway: [2.55, 2.95], // read-aloud request
  keyRead: 2.75,
  pipGatewayTts: [3.0, 3.55], // gateway → tts speech
  ttsOn: 3.35,
  pipMetrics: [3.75, 4.15], // gateway → Prometheus scrape
  promOn: 4.0,
  barsRise: 4.05,
  barStagger: 0.03,
  barDur: 0.4,
  reset: 7.7,
  barsSink: 8.0,
  barSinkStagger: 0.03,
  barSinkDur: 0.32,
};

const TONE_FADE = 0.3; // seconds for a light or accent tone to fade in or out
const clamp01 = (x) => Math.min(1, Math.max(0, x));
const smooth = (x) => {
  const v = clamp01(x);
  return v * v * (3 - 2 * v);
};
const ramp = (t, t0, dur) => smooth((t - t0) / dur);
// On during [t0, t1): fades in over fadeIn, fades out over fadeOut from t1.
const win = (t, t0, t1, fadeIn, fadeOut) => ramp(t, t0, fadeIn) * (1 - ramp(t, t1, fadeOut));
const mix = (a, pct, b) => `color-mix(in oklab, ${a} ${pct.toFixed(1)}%, ${b})`;
const xml = (s) =>
  String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");

/** Seat of each Prometheus bar, 0 flush in its slot .. 1 risen; sinks in reverse on reset. */
export function barSeats(t) {
  return barBoxes.map(
    (_, i) =>
      ramp(t, T.barsRise + i * T.barStagger, T.barDur) *
      (1 - ramp(t, T.barsSink + (barBoxes.length - 1 - i) * T.barSinkStagger, T.barSinkDur)),
  );
}

/* ---------------------------------------------------------------------------------------------
 * Painting helpers.
 * ------------------------------------------------------------------------------------------- */
const P = (cls, d, extra = "") => `<path class="${cls}" d="${d}"${extra}/>`;
const solid = (f, extra = "") =>
  P("left", f.left) + P("right", f.right) + P("edges", f.edges) + P("top", f.top) + extra;
const topQuad = (x, y, w, d, z) => k.quad(x, y, w, d, z);
const fillEtch = (q) => P("etch-fill", q);
const outlineEtch = (q) => P("etch", q);
const line = (x1, y1, z1, x2, y2, z2, cls = "etch") =>
  P(cls, k.seg(k.iso(x1, y1, z1), k.iso(x2, y2, z2)));
const onLeft = (y, x0, x1, z0, z1) =>
  k.face([
    [x0, y, z1],
    [x1, y, z1],
    [x1, y, z0],
    [x0, y, z0],
  ]);
const onRight = (x, y0, y1, z0, z1) =>
  k.face([
    [x, y0, z1],
    [x, y1, z1],
    [x, y1, z0],
    [x, y0, z0],
  ]);
// Opacity wrapper: omit the group entirely at 0 so the idle frame carries no accent or detail.
const fade = (o, body) => (o > 0.002 ? `<g opacity="${o.toFixed(3)}">${body}</g>` : "");

/* ---------------------------------------------------------------------------------------------
 * Ground connectors and moving flow pips (drawn before the solids so the solids hide their ends).
 * ------------------------------------------------------------------------------------------- */
const ZC = 0.35;
const cable = (pts, cls = "cable") =>
  P(
    cls,
    k.pathOf(
      pts.map(([x, y]) => k.iso(x, y, ZC)),
      false,
    ),
  );

// Routes run along ground corridors that stay clear of the solids in projection: the front
// edge of the main chain, and the open ground in front of the optional services.
const ROUTES = {
  macGateway: [
    [50, 32],
    [57, 32],
    [57, 28],
    [64, 28],
  ],
  gatewayLlama: [
    [94, 24],
    [101, 24],
    [101, 28],
    [112, 28],
  ],
  gatewayTts: [
    [88, 28],
    [88, 36],
    [140, 36],
    [140, 54],
    [134, 54],
  ],
  gatewayProm: [
    [78, 28],
    [78, 44],
    [86, 44],
    [86, 52],
    [84, 52],
  ],
  llamaGguf: [
    [146, 12],
    [150, 12],
  ],
};

/** Point at fraction u along a polyline of ground points (square turns in world space). */
function along(route, u) {
  const lens = [];
  let total = 0;
  for (let i = 1; i < route.length; i++) {
    const l = Math.hypot(route[i][0] - route[i - 1][0], route[i][1] - route[i - 1][1]);
    lens.push(l);
    total += l;
  }
  let d = clamp01(u) * total;
  for (let i = 0; i < lens.length; i++) {
    if (d <= lens[i] || i === lens.length - 1) {
      const [ax, ay] = route[i];
      const [bx, by] = route[i + 1];
      const f = lens[i] ? clamp01(d / lens[i]) : 1;
      return [ax + (bx - ax) * f, ay + (by - ay) * f];
    }
    d -= lens[i];
  }
  return route[route.length - 1];
}

const PIP = 1.1;
const pipAt = ([x, y]) => P("accent-fill", topQuad(x - PIP / 2, y - PIP / 2, PIP, PIP, 0.4));

// Flow markers: while travelling a pip slides along its route; once delivered it parks as a small
// flow light until reset. `reverse` runs the route backwards (llama → gateway deltas).
const PIPS = [
  { route: "macGateway", span: T.pipMacGateway, park: 0.35, reverse: false },
  { route: "gatewayLlama", span: T.pipGatewayLlama, park: 0.12, reverse: false },
  ...T.deltaPips.map((span, i) => ({
    route: "gatewayLlama",
    span,
    park: [0.65, 0.42, 0.18][i],
    reverse: true,
  })),
  { route: "macGateway", span: T.pipReadToGateway, park: 0.72, reverse: false },
  { route: "gatewayTts", span: T.pipGatewayTts, park: 0.85, reverse: false },
  { route: "gatewayProm", span: T.pipMetrics, park: 0.55, reverse: false },
];

function pipsAt(t) {
  if (t >= T.reset) return "";
  let out = "";
  for (const pip of PIPS) {
    const [t0, t1] = pip.span;
    const route = ROUTES[pip.route];
    if (t < t0) continue;
    if (t < t1) {
      const progress = smooth((t - t0) / (t1 - t0));
      out += pipAt(along(route, pip.reverse ? 1 - progress : progress));
    } else {
      out += pipAt(along(route, pip.reverse ? 1 - pip.park : pip.park));
    }
  }
  return out;
}

function connectorsAt() {
  return [
    cable(ROUTES.macGateway),
    cable(ROUTES.gatewayLlama),
    cable(ROUTES.gatewayTts, "cable cable-dash"),
    cable(ROUTES.gatewayProm, "cable cable-dash"),
    cable(ROUTES.llamaGguf),
  ].join("\n");
}

/* ---------------------------------------------------------------------------------------------
 * Rising parts: the Prometheus bars rise out of the block surface and sink back on reset.
 * ------------------------------------------------------------------------------------------- */
const DEFS = [];

function rising(id, box, seat, detail = "") {
  const p = k.rising(box);
  DEFS.push(`<clipPath id="${id}"><path d="${p.silhouette}"/></clipPath>`);
  const sunk = 1 - clamp01(seat);
  const flush = sunk > 0.999;
  const reveal = clamp01((seat - 0.55) / 0.35);
  const faces = flush
    ? P("top", p.top)
    : P("left", p.left) + P("right", p.right) + P("edges", p.edges) + P("top", p.top);
  const details = reveal > 0.002 ? `<g opacity="${reveal.toFixed(3)}">${detail}</g>` : "";
  return (
    `<g class="rising">` +
    `<g clip-path="url(#${id})"><g transform="translate(0 ${(p.drop * sunk).toFixed(2)})">${faces}${details}</g></g>` +
    P("edges", p.base) +
    `</g>`
  );
}

/* ---------------------------------------------------------------------------------------------
 * Solids.
 * ------------------------------------------------------------------------------------------- */
function macItems(t) {
  const baseDetail = [
    line(6, macBase.y + macBase.d, 1.1, 48, macBase.y + macBase.d, 1.1),
    ...Array.from({ length: 7 }, (_, i) => {
      const x = 8 + i * 1.6;
      return line(x, macBase.y + macBase.d, 1.6, x, macBase.y + macBase.d, 2.2);
    }),
  ].join("");
  const z = PANEL_TOP;
  const panelDetail = [
    // selection card with two lines
    outlineEtch(topQuad(11, 9, 36, 7.5, z)),
    fillEtch(topQuad(12.8, 10.7, 24, 0.55, z)),
    fillEtch(topQuad(12.8, 13.2, 17, 0.55, z)),
    // streamed result lines, revealed as deltas arrive
    ...T.resultLines.map((t0, i) =>
      fade(
        win(t, t0, T.reset, TONE_FADE, TONE_FADE),
        fillEtch(topQuad(12.8, 19.0 + i * 2.4, [29, 24, 18][i], 0.6, z)),
      ),
    ),
    // small completion light at the end of the result
    fade(win(t, T.doneAt, T.reset, TONE_FADE, TONE_FADE), P("accent-fill", topQuad(44.2, 18.9, 1.5, 1.5, z))),
    // action keys: translate (key 0) and read aloud (key 2)
    ...KEY_X.map((x, i) => {
      const active =
        i === 0
          ? win(t, T.keyTranslate, T.reset, TONE_FADE, TONE_FADE)
          : i === 2
            ? win(t, T.keyRead, T.reset, TONE_FADE, TONE_FADE)
            : 0;
      return (
        fade(active, P("accent-soft", topQuad(x, KEY_Y, KEY_W, KEY_D, z))) +
        outlineEtch(topQuad(x, KEY_Y, KEY_W, KEY_D, z)) +
        fillEtch(topQuad(x + 2.2, KEY_Y + 1.9, 3.2, 0.5, z))
      );
    }),
    // panel side seam
    line(12, panel.y + panel.d, 5.2, 26, panel.y + panel.d, 5.2),
  ].join("");
  return [
    { box: macBase, svg: solid(k.slab(macBase), baseDetail) },
    { box: panel, svg: solid(k.slab(panel), panelDetail) },
  ];
}

function gatewayItem(t) {
  const f = k.slab(gateway);
  const domY = gateway.y + gateway.d; // 28
  const domX = gateway.x + gateway.w; // 94
  const z = GATE_TOP;
  const vents = Array.from({ length: 8 }, (_, i) => {
    const x = 67.5 + i * 1.7;
    return line(x, domY, 3.6, x, domY, 6.8);
  }).join("");
  const ports = [68, 72.2, 76.4, 80.6]
    .map((x) => outlineEtch(onLeft(domY, x, x + 1.6, 10.8, 12.6)))
    .join("");
  const on = win(t, T.gatewayOn, T.reset, TONE_FADE, TONE_FADE);
  const detail = [
    vents,
    line(66.5, domY, 9.0, 91.5, domY, 9.0),
    ports,
    // auth / guard panel with keyhole
    outlineEtch(onLeft(domY, 85, 89.5, 11.2, 15.8)),
    fillEtch(onLeft(domY, 86.8, 87.9, 13.0, 14.4)),
    P(
      "light",
      onLeft(domY, 89.2, 91.2, 17.6, 19.8),
      ` style="fill:${mix("var(--iso-accent)", on * 100, "var(--iso-etch)")}"`,
    ),
    // top inset: prompts · limits · SSE
    outlineEtch(topQuad(68, 5, 22, 18, z)),
    fillEtch(topQuad(70.5, 8, 13, 0.8, z)),
    fillEtch(topQuad(70.5, 10.8, 17, 0.7, z)),
    fillEtch(topQuad(70.5, 13.2, 10, 0.7, z)),
    // metrics port on the right face
    outlineEtch(onRight(domX, 10, 13.5, 5, 8.5)),
    line(domX, 8, 4.2, domX, 20, 4.2),
  ].join("");
  return { box: gateway, svg: solid(f, detail) };
}

function llamaItem(t) {
  const f = k.slab(llama);
  const domY = llama.y + llama.d; // 28
  const domX = llama.x + llama.w; // 146
  const z = LLAMA_TOP;
  const cx = 120;
  const cz = 10.5;
  const r = 5.6;
  const theta = 2 * Math.PI * 2 * smooth((t - T.fan[0]) / (T.fan[1] - T.fan[0]));
  const spoke = (phi) =>
    line(
      cx - r * Math.cos(phi),
      domY,
      cz - r * Math.sin(phi),
      cx + r * Math.cos(phi),
      domY,
      cz + r * Math.sin(phi),
    );
  const vents = Array.from({ length: 7 }, (_, i) => {
    const x = 129 + i * 1.8;
    return line(x, domY, 3.8, x, domY, 7.6);
  }).join("");
  const on = win(t, T.llamaOn, T.reset, TONE_FADE, TONE_FADE);
  const detail = [
    vents,
    P("etch", k.ring("y", [cx, domY, cz], 6.2)),
    P("etch", k.ring("y", [cx, domY, cz], 6.2 * 0.72)),
    P("etch", k.ring("y", [cx, domY, cz], 2.0)),
    spoke(theta),
    spoke(theta + Math.PI / 2),
    P(
      "light",
      onLeft(domY, 132.5, 135.3, 13.2, 15.6),
      ` style="fill:${mix("var(--iso-accent)", on * 100, "var(--iso-etch)")}"`,
    ),
    outlineEtch(topQuad(116, 5, 24, 16, z)),
    fillEtch(topQuad(118.5, 8, 15, 0.8, z)),
    fillEtch(topQuad(118.5, 10.4, 19, 0.7, z)),
    fillEtch(topQuad(118.5, 12.6, 11, 0.7, z)),
    // right face seams
    line(domX, 7, 4, domX, 21, 4),
    line(domX, 7, 6, domX, 17, 6),
  ].join("");
  return { box: llama, svg: solid(f, detail) };
}

function ggufItem() {
  const f = k.cylinder(ggufDrum);
  const z = ggufDrum.z + ggufDrum.h;
  const detail = [
    P("etch", k.ring("z", [ggufDrum.x, ggufDrum.y, z], 5.0)),
    P("etch", k.ring("z", [ggufDrum.x, ggufDrum.y, z], 1.6)),
  ].join("");
  return { box: ggufBox, svg: solid(f, detail) };
}

function ttsItem(t) {
  const f = k.slab(tts);
  const domY = tts.y + tts.d; // 64
  const z = TTS_TOP;
  const on = win(t, T.ttsOn, T.reset, TONE_FADE, TONE_FADE);
  const detail = [
    P("etch", k.ring("y", [116, domY, 6], 4.4)),
    P("etch", k.ring("y", [116, domY, 6], 2.6)),
    P("etch", k.ring("y", [116, domY, 6], 0.9)),
    line(122.5, domY, 4.5, 122.5, domY, 7.5),
    line(124.5, domY, 3.8, 124.5, domY, 8.2),
    line(126.5, domY, 4.6, 126.5, domY, 7.4),
    P(
      "light",
      onLeft(domY, 128.2, 130.4, 9.2, 11.4),
      ` style="fill:${mix("var(--iso-accent)", on * 100, "var(--iso-etch)")}"`,
    ),
    outlineEtch(topQuad(111, 47, 20, 13, z)),
    fillEtch(topQuad(113.2, 50, 12, 0.7, z)),
    fillEtch(topQuad(113.2, 52.5, 15, 0.6, z)),
    fillEtch(topQuad(113.2, 55, 9, 0.6, z)),
  ].join("");
  return { box: tts, svg: solid(f, detail) };
}

function promItem(t) {
  const f = k.slab(prom);
  const domY = prom.y + prom.d; // 64
  const z = PROM_TOP;
  const on = win(t, T.promOn, T.reset, TONE_FADE, TONE_FADE);
  const detail = [
    outlineEtch(onLeft(domY, 67.2, 75.2, 2.8, 6.2)),
    line(68.5, domY, 4.6, 71.8, domY, 4.6),
    line(68.5, domY, 3.7, 70.5, domY, 3.7),
    ...Array.from({ length: 4 }, (_, i) => line(77.2 + i * 1.3, domY, 3.2, 77.2 + i * 1.3, domY, 6.4)),
    P(
      "light",
      onLeft(domY, 81.4, 83.1, 6.9, 8.5),
      ` style="fill:${mix("var(--iso-accent)", on * 100, "var(--iso-etch)")}"`,
    ),
    outlineEtch(topQuad(65.5, 50.5, 17, 11.5, z)),
  ].join("");
  return { box: prom, svg: solid(f, detail) };
}

function barItem(i, seat) {
  const b = barBoxes[i];
  const z = b.z + b.h;
  const detail = outlineEtch(topQuad(b.x + 0.6, b.y + 0.6, b.w - 1.2, 1.0, z));
  return { box: b, svg: rising(`clip-bar-${i}`, b, seat, detail) };
}

/* ---------------------------------------------------------------------------------------------
 * Labels: straight vertical leaders to a row above; two tiers so no label collides.
 * `w` is the widest text line measured with measure-text.mjs in headless Chrome plus ~4 px.
 * ------------------------------------------------------------------------------------------- */
const LABEL_END_X = WIDTH * 0.8;
const LABELS = [
  { at: [9.5, 33, PANEL_TOP], name: "Glint.app · macOS", value: "AX selection · glass panel", tier: "A", w: 177 },
  { at: [68, 24, GATE_TOP], name: "gateway · FastAPI :8787", value: "prompts · SSE · metrics", tier: "A", w: 162 },
  { at: [129, 23, LLAMA_TOP], name: "llama.cpp :8080", value: "OpenAI chat · GGUF", tier: "A", w: 139 },
  { at: [82.5, 55, PROM_TOP], name: "Prometheus :9090", value: "metrics · --profile obs", tier: "B", w: 152 },
  { at: [132, 46, TTS_TOP], name: "tts :8000 · optional", value: "Kokoro · OpenAI speech", tier: "B", w: 166 },
  { at: [158, 12, 8], name: "GGUF model", value: "~2.5 GB · ./models", tier: "B", w: 129 },
];

const fmt = (n) => n.toFixed(1);

function labelSvg() {
  return LABELS.map(({ at, name, value, tier }) => {
    const [ax, ay] = k.iso(...at);
    const ty = tier === "B" ? 20 : 60;
    const vy = tier === "B" ? 38 : 80;
    const leadTop = tier === "B" ? 42 : 84;
    const end = ax > LABEL_END_X;
    const tx = ax + (end ? -8 : 8);
    const anchor = end ? "end" : "start";
    return [
      P("leader", `M${fmt(ax)} ${fmt(ay)}L${fmt(ax)} ${leadTop}`),
      `<circle class="anchor" cx="${fmt(ax)}" cy="${fmt(ay)}" r="3.2"/>`,
      `<text class="name" x="${fmt(tx)}" y="${ty}" text-anchor="${anchor}">${xml(name)}</text>`,
      `<text class="value" x="${fmt(tx)}" y="${vy}" text-anchor="${anchor}">${xml(value)}</text>`,
    ].join("\n");
  }).join("\n");
}

/** Rendered label boxes (anchor x, text span), used by the overlap and leader gates. */
export function labelSpans() {
  return LABELS.map(({ at, name, tier, w }) => {
    const [ax] = k.iso(...at);
    const end = ax > LABEL_END_X;
    const [left, right] = end ? [ax - 8 - w, ax - 8] : [ax + 8, ax + 8 + w];
    return { tier, name, ax, left, right };
  });
}

/* ---------------------------------------------------------------------------------------------
 * One frame.
 * ------------------------------------------------------------------------------------------- */
const vars = (t) =>
  `--iso-page:${t.page};--iso-surface:${t.surface};--iso-ink:${t.ink};--iso-accent:${t.accent};` +
  `--iso-top:${t.top};--iso-left:${t.left};--iso-right:${t.right};--iso-edge:${t.edge};` +
  `--iso-etch:${t.etch};--iso-name:${t.name};--iso-file:${t.file};`;

export function svgForFrame(t, { theme } = {}) {
  DEFS.length = 0;
  const seats = barSeats(t);
  const items = [
    ...macItems(t),
    gatewayItem(t),
    llamaItem(t),
    ggufItem(),
    ttsItem(t),
    promItem(t),
    ...barBoxes.map((_, i) => barItem(i, seats[i])),
  ];
  const sorted = depthSort(items, (item) => item.box);
  const themeAttr = theme === "dark" || theme === "light" ? ` data-theme="${theme}"` : "";
  return `<svg xmlns="http://www.w3.org/2000/svg" class="iso"${themeAttr} role="img" aria-labelledby="arch-title arch-desc" viewBox="0 0 ${WIDTH} ${HEIGHT}" width="${WIDTH}" height="${HEIGHT}">
<title id="arch-title">${xml(SVG_TITLE)}</title>
<desc id="arch-desc">${xml(SVG_DESC)}</desc>
<style>
  .iso { ${vars(TOKENS.light)} color-scheme: light dark; stroke-width: 1.5; stroke-linecap: round; stroke-linejoin: miter; font-family: system-ui, -apple-system, "Helvetica Neue", Arial, sans-serif; }
  @media (prefers-color-scheme: dark) { .iso:not([data-theme="light"]) { ${vars(TOKENS.dark)} } }
  .iso[data-theme="dark"] { ${vars(TOKENS.dark)} }
  .iso .top { fill: var(--iso-top); stroke: var(--iso-edge); }
  .iso .left { fill: var(--iso-left); }
  .iso .right { fill: var(--iso-right); }
  .iso .edges, .iso .cable, .iso .leader { fill: none; stroke: var(--iso-edge); }
  .iso .cable-dash { stroke-dasharray: 3 3; }
  .iso .etch { fill: none; stroke: var(--iso-etch); }
  .iso .etch-fill { fill: var(--iso-etch); stroke: none; }
  .iso .accent-fill { fill: var(--iso-accent); stroke: none; }
  .iso .accent-soft { fill: color-mix(in oklab, var(--iso-accent) 55%, var(--iso-top)); stroke: var(--iso-accent); }
  .iso .anchor { fill: var(--iso-surface); stroke: var(--iso-edge); }
  .iso .name { fill: var(--iso-name); font-size: 11px; letter-spacing: 0.04em; }
  .iso .value { fill: var(--iso-ink); font-size: 14px; font-weight: 600; }
  .iso .file { fill: var(--iso-file); }
</style>
<defs>
${DEFS.join("\n")}
</defs>
<g class="connectors">
${connectorsAt()}
${pipsAt(t)}
</g>
<g class="solids">
${sorted.map((i) => i.svg).join("\n")}
</g>
<g class="labels">
${labelSvg()}
</g>
</svg>
`;
}

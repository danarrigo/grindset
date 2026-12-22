import { type DigitFrame, digitOutlines, unitsPerEm } from "@/lib/clock-digits";
import type { ClockPose } from "@/lib/clock-flight";

const tracking = -0.055;
const digitPitch = 1320 / unitsPerEm + tracking;
const colonPitch = 550 / unitsPerEm + tracking;
const colonRaise = 244 / unitsPerEm;
const origins = [0, digitPitch, 2 * digitPitch, 2 * digitPitch + colonPitch, 3 * digitPitch + colonPitch];
const pad = 0.1;
const cellWidth = 1320 / unitsPerEm + pad * 2;
const cellHeight = 0.94;
const domain = [-0.2, -0.16, 2.9, 0.92];
const columns = 4;
const rows = 3;
const shapeSize = [744, 260] as const;

type Rgb = readonly [number, number, number];

export type LightPalette = { ink: Rgb; ghost: Rgb; track: Rgb; go: Rgb };

export type LightFrame = ClockPose & {
  /** Left edge of the first digit's cell, in CSS pixels. */
  x: number;
  digits: DigitFrame;
  /** How much of the bar is lit, 0 to 1. */
  lit: number;
  power: number;
  /** 1 draws plain ink, so the clock can hand over to page text. */
  flat: number;
  /** 1 draws the digits as if the light were off. */
  ghost: number;
  /** 0 is night, 1 is day. */
  day: number;
  time: number;
  swing: readonly [number, number];
  palette: LightPalette;
};

type Atlas = { data: Float32Array; width: number; height: number; cellWidth: number; cellHeight: number };
type Program = { program: WebGLProgram; uniforms: Record<string, WebGLUniformLocation | null> };
type Target = { texture: WebGLTexture; buffer: WebGLFramebuffer; width: number; height: number };

function distances(line: Float64Array, out: Float64Array, hull: Uint16Array, bounds: Float64Array, length: number) {
  hull[0] = 0;
  bounds[0] = -1e20;
  bounds[1] = 1e20;
  let k = 0;
  for (let q = 1; q < length; q++) {
    let s: number;
    do {
      const r = hull[k];
      s = (line[q] - line[r] + q * q - r * r) / (q - r) / 2;
    } while (s <= bounds[k] && --k > -1);
    k++;
    hull[k] = q;
    bounds[k] = s;
    bounds[k + 1] = 1e20;
  }
  k = 0;
  for (let q = 0; q < length; q++) {
    while (bounds[k + 1] < q) k++;
    const r = hull[k];
    out[q] = line[r] + (q - r) * (q - r);
  }
}

function distanceField(grid: Float64Array, width: number, height: number) {
  const length = Math.max(width, height);
  const line = new Float64Array(length);
  const out = new Float64Array(length);
  const hull = new Uint16Array(length);
  const bounds = new Float64Array(length + 1);
  for (let x = 0; x < width; x++) {
    for (let y = 0; y < height; y++) line[y] = grid[y * width + x];
    distances(line, out, hull, bounds, height);
    for (let y = 0; y < height; y++) grid[y * width + x] = out[y];
  }
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) line[x] = grid[y * width + x];
    distances(line, out, hull, bounds, width);
    for (let x = 0; x < width; x++) grid[y * width + x] = Math.sqrt(out[x]);
  }
}

function buildAtlas(scale: number): Atlas {
  const cw = Math.round(cellWidth * scale);
  const ch = Math.round(cellHeight * scale);
  const width = cw * columns;
  const data = new Float32Array(width * ch * rows);
  const context = new OffscreenCanvas(cw, ch).getContext("2d", { willReadFrequently: true });
  if (!context) throw new Error("no 2d canvas");
  const outer = new Float64Array(cw * ch);
  const inner = new Float64Array(cw * ch);
  for (const [index, char] of [..."0123456789:"].entries()) {
    context.setTransform(1, 0, 0, 1, 0, 0);
    context.clearRect(0, 0, cw, ch);
    context.setTransform(scale / unitsPerEm, 0, 0, -scale / unitsPerEm, pad * scale, ch - pad * scale);
    context.fill(new Path2D(digitOutlines[char].d));
    const rgba = context.getImageData(0, 0, cw, ch).data;
    for (let i = 0; i < cw * ch; i++) {
      const cover = rgba[i * 4 + 3] / 255;
      outer[i] = cover === 1 ? 0 : cover === 0 ? 1e20 : Math.max(0, 0.5 - cover) ** 2;
      inner[i] = cover === 1 ? 1e20 : cover === 0 ? 0 : Math.max(0, cover - 0.5) ** 2;
    }
    distanceField(outer, cw, ch);
    distanceField(inner, cw, ch);
    const left = (index % columns) * cw;
    const bottom = Math.floor(index / columns) * ch;
    for (let y = 0; y < ch; y++) {
      for (let x = 0; x < cw; x++) {
        const source = (ch - 1 - y) * cw + x;
        data[(bottom + y) * width + left + x] = (outer[source] - inner[source]) / scale;
      }
    }
  }
  return { data, width, height: ch * rows, cellWidth: cw, cellHeight: ch };
}

const float = (value: number) => (Number.isInteger(value) ? `${value}.0` : `${value}`);

const vertexSource = `#version 300 es
out vec2 vUv;
void main(){
  vec2 p = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2);
  vUv = p;
  gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0);
}`;

const common = `#version 300 es
precision highp float;
precision highp int;
const vec4 DOMAIN = vec4(${domain.map(float).join(",")});
const vec2 CELL = vec2(${float(cellWidth)}, ${float(cellHeight)});
const float PAD = ${float(pad)};
in vec2 vUv;
out vec4 color;
`;

const glyphs = `
uniform sampler2D uAtlas;
uniform vec2 uTexel;
uniform float uOrigin[5];
uniform int uFrom[5];
uniform int uTo[5];
uniform float uMix[5];
vec2 cellUv(int i, vec2 c){
  vec2 cell = vec2(float(i % ${columns}), float(i / ${columns}));
  return (cell + clamp(c, uTexel * 0.5, 1.0 - uTexel * 0.5)) / vec2(${float(columns)}, ${float(rows)});
}
float digit(int k, vec2 q, bool extend){
  vec2 c = (q - vec2(uOrigin[k], k == 2 ? ${float(colonRaise)} : 0.0) + PAD) / CELL;
  vec2 inside = clamp(c, 0.0, 1.0);
  float off = length((c - inside) * CELL);
  if (!extend && off > 0.001) return 9.0;
  float d = textureLod(uAtlas, cellUv(uTo[k], inside), 0.0).r;
  float m = uMix[k];
  if (m < 1.0) d = mix(textureLod(uAtlas, cellUv(uFrom[k], inside), 0.0).r, d, m) - 0.085 * m * (1.0 - m);
  return d + off;
}
float clockShape(vec2 q, bool extend){
  float d = 9.0;
  for (int k = 0; k < 5; k++) d = min(d, digit(k, q, extend));
  return d;
}
`;

const space = `
uniform vec2 uSize;
uniform vec3 uPose;
uniform vec4 uBar;
uniform float uLit;
uniform vec2 uSwing;
vec2 toEm(vec2 uv){
  vec2 px = vec2(uv.x, 1.0 - uv.y) * uSize;
  return vec2(px.x - uPose.x, uPose.y - px.y) / uPose.z;
}
vec4 barEm(){
  return vec4((uBar.x - uPose.x) / uPose.z, (uPose.y - uBar.y - uBar.w * 0.5) / uPose.z, uBar.z / uPose.z, uBar.w / uPose.z);
}
`;

const shapeSource = `${common}${glyphs}
void main(){
  color = vec4(clockShape(mix(DOMAIN.xy, DOMAIN.zw, vUv), true), 0.0, 0.0, 1.0);
}`;

const lightSource = `${common}${space}
uniform sampler2D uShape;
float shape(vec2 q){ return textureLod(uShape, (q - DOMAIN.xy) / (DOMAIN.zw - DOMAIN.xy), 0.0).r; }
float visibility(vec2 p, vec2 source, float spread){
  vec2 d = source - p;
  d += vec2(abs(d.x) < 1e-4 ? 1e-4 : 0.0, abs(d.y) < 1e-4 ? 1e-4 : 0.0);
  vec2 a = (DOMAIN.xy - p) / d;
  vec2 b = (DOMAIN.zw - p) / d;
  vec2 lo = min(a, b);
  vec2 hi = max(a, b);
  float t = max(max(lo.x, lo.y), 0.0);
  float end = min(min(hi.x, hi.y), 0.995);
  if (t >= end) return 1.0;
  float reach = length(d);
  float v = 1.0;
  for (int i = 0; i < 30; i++) {
    float gap = shape(p + d * t);
    v = min(v, clamp(0.5 + 0.5 * gap / (spread * t + 0.006), 0.0, 1.0));
    if (v < 0.004) return 0.0;
    t += max(gap * 0.85, 0.012) / reach;
    if (t >= end) break;
  }
  return v * v * (3.0 - 2.0 * v);
}
void main(){
  vec2 p = toEm(vUv);
  vec4 bar = barEm();
  float lit = bar.z * uLit;
  float shadowed = 0.0;
  float open = 0.0;
  float centre = 0.0;
  const int COUNT = 10;
  float spread = 0.5 * lit / float(COUNT);
  for (int k = 0; k < COUNT; k++) {
    float f = (float(k) + 0.5) / float(COUNT);
    vec2 source = vec2(bar.x + lit * f, bar.y) + uSwing;
    vec2 nearest = vec2(clamp(p.x, source.x - spread, source.x + spread), source.y);
    float r = mix(length(p - nearest), length(p - source), 0.25);
    float strength = (0.5 + 0.9 * f * f) * exp(-r * 0.56) / (r + 0.080);
    float v = visibility(p, mix(source, nearest, 0.35), spread + 0.012);
    open += strength;
    shadowed += strength * v;
    centre += strength * v * source.x;
  }
  float power = sqrt(max(lit, 0.0)) / float(COUNT);
  color = vec4(shadowed * power, open * power, shadowed > 0.0001 ? centre / shadowed : bar.x, 1.0);
}`;

const drawSource = `${common}${glyphs}${space}
uniform sampler2D uLight;
uniform float uPower;
uniform float uFlat;
uniform float uGhost;
uniform float uDay;
uniform float uTime;
uniform float uScale;
uniform vec3 uInk;
uniform vec3 uGhostInk;
uniform vec3 uTrack;
uniform vec3 uGo;
float hash(vec2 p){ p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float noise(vec2 p){
  vec2 i = floor(p);
  vec2 f = fract(p);
  f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}
float smoke(vec2 p){
  float v = 0.0;
  float a = 0.5;
  for (int i = 0; i < 4; i++) { v += a * noise(p); p = mat2(1.6, 1.2, -1.2, 1.6) * p + 3.1; a *= 0.5; }
  return v;
}
vec4 over(vec4 below, vec4 above){ return above + below * (1.0 - above.a); }
float box(vec2 px, vec4 r){
  vec2 a = clamp((px - r.xy) * uScale + 0.5, 0.0, 1.0);
  vec2 b = clamp((r.xy + r.zw - px) * uScale + 0.5, 0.0, 1.0);
  return a.x * a.y * b.x * b.y;
}
void main(){
  vec2 px = vec2(vUv.x, 1.0 - vUv.y) * uSize;
  vec2 q = toEm(vUv);
  vec4 bar = barEm();
  float lit = bar.z * uLit;
  vec3 field = texture(uLight, vUv).rgb;

  float under = bar.y - bar.w * 0.5;
  float beyond = max(max(bar.x - q.x, q.x - bar.x - bar.z), 0.0);
  float spill = exp(-max(under - q.y, 0.0) / (mix(0.030, 0.045, uDay) + beyond * 0.30));
  spill *= mix(1.0, mix(0.62, 1.0, uDay), smoothstep(under + 0.002, under - 0.002 - beyond * 0.5, q.y));
  float shadowed = field.r * uPower * spill;
  float open = field.g * uPower * spill;

  vec2 away = q - vec2(field.b, bar.y);
  float angle = atan(away.y, away.x);
  float streak = noise(vec2(angle * 17.0, uTime * 0.04)) * 0.65 + noise(vec2(angle * 43.0, 7.0 - uTime * 0.06)) * 0.35;
  float air = 0.70 + 0.60 * smoke(q * 1.7 + vec2(uTime * 0.016, -uTime * 0.04));
  air *= mix(1.0, 0.84 + 0.32 * streak, smoothstep(0.12, 0.7, length(away)));

  float glow = shadowed * air + open * 0.035;
  glow = glow * glow / (glow + 0.20) * 1.16;
  vec3 night = 1.0 - exp(-glow * vec3(0.44, 1.12, 0.60) * 0.80);

  float sun = 1.0 - exp(-shadowed * mix(1.0, air, 0.5) * 1.9);
  float shadow = (1.0 - exp(-clamp(open - shadowed, 0.0, 3.0) * 0.75)) * 0.23;
  float near = clamp(1.0 - exp(-open * 0.42), 0.0, 1.0);
  vec3 beam = mix(vec3(1.0), vec3(0.60, 0.93, 0.70), near * near);
  vec4 day = over(vec4(vec3(0.10, 0.17, 0.13) * shadow, shadow), vec4(beam * sun, sun) * 0.96);

  vec4 c = mix(vec4(night, 0.0), day, uDay);

  float d = clockShape(q, false);
  float cover = clamp(0.5 - d * uPose.z * uScale, 0.0, 1.0);

  float gap = min(3.0, uBar.z * 0.01) * step(0.001, uLit) * step(uLit, 0.995);
  float head = uBar.x + uBar.z * uLit;
  float rest = box(px, vec4(head + gap * 0.5, uBar.y, max(uBar.x + uBar.z - head - gap * 0.5, 0.0), uBar.w));
  float done = box(px, vec4(uBar.x, uBar.y, max(uBar.z * uLit - gap * 0.5, 0.0), uBar.w));
  float reach = exp(-max(px.x - head, 0.0) / (uPose.z * 0.16)) * step(0.001, uLit);
  vec3 track = uTrack + mix(vec3(0.05, 0.17, 0.09), vec3(-0.10, 0.015, -0.065), uDay) * reach * uPower * (1.0 - uFlat);
  c = over(c, vec4(track, 1.0) * rest);
  float along = clamp((px.x - uBar.x) / max(uBar.z * uLit, 1.0), 0.0, 1.0);
  float core = 1.0 - abs((px.y - uBar.y) / uBar.w * 2.0 - 1.0);
  vec3 hot = mix(vec3(0.88, 1.0, 0.92), vec3(0.30, 0.78, 0.44), uDay);
  float heat = (0.30 + 0.62 * along * along) * (0.45 + 0.55 * core) * (1.0 - uFlat) * min(uPower, 1.2);
  c = over(c, vec4(mix(uGo, hot, clamp(heat, 0.0, 1.0)), 1.0) * done);

  if (cover > 0.0) {
    float e = 0.007;
    vec2 n = vec2(clockShape(q + vec2(e, 0.0), false) - clockShape(q - vec2(e, 0.0), false), clockShape(q + vec2(0.0, e), false) - clockShape(q - vec2(0.0, e), false));
    n = length(n) > 1e-5 ? normalize(n) : vec2(0.0);
    vec2 to = vec2(clamp(q.x, bar.x, bar.x + lit), bar.y) + uSwing - q;
    float r = length(to);
    float facing = max(dot(n, to / max(r, 1e-4)), 0.0);
    float fall = exp(-r * 0.62) * min(uPower, 1.0);
    float rim = smoothstep(-0.0085, -0.0005, d);

    vec3 nightFace = mix(vec3(0.60, 0.63, 0.62), vec3(0.985, 1.0, 0.99), clamp(0.06 + 1.10 * fall, 0.0, 1.0));
    nightFace = mix(nightFace, vec3(0.90, 1.0, 0.935), clamp(fall * 1.6 - 0.75, 0.0, 1.0));
    nightFace += vec3(0.22, 0.42, 0.28) * rim * facing * (0.25 + 0.75 * fall);
    vec3 dayFace = mix(uInk, vec3(0.085, 0.125, 0.098), clamp(fall * 1.1, 0.0, 1.0));
    dayFace += vec3(0.10, 0.50, 0.22) * rim * facing * fall * 0.8;

    vec3 face = mix(nightFace, dayFace, uDay);
    face = mix(face, uGhostInk, uGhost * (1.0 - clamp(fall * 1.5, 0.0, 1.0)));
    c = over(c, vec4(mix(face, uInk, uFlat), 1.0) * cover);
  }

  float dust = 0.0;
  for (int layer = 0; layer < 2; layer++) {
    float l = float(layer);
    vec2 size = vec2(82.0) * (1.0 + l * 0.6);
    vec2 drift = vec2(sin(uTime * 0.11 + l) * 14.0, uTime * (5.0 + l * 4.0));
    vec2 id = floor((px + drift) / size);
    vec2 h = vec2(hash(id + l * 17.0), hash(id * 1.7 + 9.2));
    float radius = 0.45 + 0.6 * hash(id + 31.0);
    float twinkle = 0.5 + 0.5 * sin(uTime * (0.6 + h.x) + h.y * 6.28);
    dust += step(0.5, hash(id * 2.3 + 4.0)) * twinkle * smoothstep(radius + 0.7, radius - 0.3, length(px - (id + 0.15 + 0.7 * h) * size + drift));
  }
  c.rgb += vec3(0.75, 1.0, 0.82) * dust * clamp(shadowed * 0.8, 0.0, 0.7) * (1.0 - cover) * (1.0 - uDay) * (1.0 - done) * step(bar.y, q.y);

  float grain = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715)))) - 0.5;
  c.rgb += grain / 255.0 * 1.6 * step(0.002, max(c.a, max(c.r, c.g)));
  color = c;
}`;

/**
 * Draws the clock as a solid object lit by its own progress bar. The digits are distance fields, so the same
 * shapes can be drawn sharply, cast soft shadows and ease into each other. Runs in a worker: starting WebGL
 * can block for a second, and the page must not wait for it.
 */
export class ClockLight {
  private shape!: Program;
  private light!: Program;
  private draw!: Program;
  private atlas!: Atlas;
  private atlasTexture!: WebGLTexture;
  private shapeTarget!: Target;
  private lightTarget: Target | null = null;
  private shapeKey = "";
  private width = 0;
  private height = 0;
  private scale = 0;

  private constructor(
    private readonly canvas: OffscreenCanvas,
    private readonly gl: WebGL2RenderingContext,
  ) {}

  /** Null when the browser can't draw it on a real graphics chip. */
  static create(canvas: OffscreenCanvas, atlasScale: number): ClockLight | null {
    const gl = canvas.getContext("webgl2", {
      alpha: true,
      premultipliedAlpha: true,
      antialias: false,
      depth: false,
      stencil: false,
      failIfMajorPerformanceCaveat: true,
      powerPreference: "low-power",
    });
    if (!gl) return null;
    if (!gl.getExtension("EXT_color_buffer_float") && !gl.getExtension("EXT_color_buffer_half_float")) return null;
    const self = new ClockLight(canvas, gl);
    const programs = [shapeSource, lightSource, drawSource].map((source) => self.compile(source));
    self.atlas = buildAtlas(atlasScale);
    [self.shape, self.light, self.draw] = programs.map((program) => self.link(program));
    self.atlasTexture = self.texture(self.atlas.width, self.atlas.height, gl.R16F, gl.RED, gl.FLOAT, self.atlas.data);
    self.shapeTarget = self.target(shapeSize[0], shapeSize[1], gl.R16F, gl.RED);
    return self;
  }

  private compile(fragment: string): WebGLProgram {
    const { gl } = this;
    const program = gl.createProgram();
    for (const [type, source] of [
      [gl.VERTEX_SHADER, vertexSource],
      [gl.FRAGMENT_SHADER, fragment],
    ] as const) {
      const shader = gl.createShader(type)!;
      gl.shaderSource(shader, source);
      gl.compileShader(shader);
      gl.attachShader(program, shader);
    }
    gl.linkProgram(program);
    return program;
  }

  private link(program: WebGLProgram): Program {
    const { gl } = this;
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(program) || "context lost");
    const uniforms: Program["uniforms"] = {};
    for (let i = 0; i < gl.getProgramParameter(program, gl.ACTIVE_UNIFORMS); i++) {
      const name = gl.getActiveUniform(program, i)!.name;
      uniforms[name.replace("[0]", "")] = gl.getUniformLocation(program, name);
    }
    return { program, uniforms };
  }

  private texture(width: number, height: number, internal: number, format: number, type: number, data: Float32Array | null): WebGLTexture {
    const { gl } = this;
    const texture = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, texture);
    gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
    gl.texImage2D(gl.TEXTURE_2D, 0, internal, width, height, 0, format, type, data);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    return texture;
  }

  private target(width: number, height: number, internal: number, format: number): Target {
    const { gl } = this;
    const texture = this.texture(width, height, internal, format, gl.HALF_FLOAT, null);
    const buffer = gl.createFramebuffer();
    gl.bindFramebuffer(gl.FRAMEBUFFER, buffer);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, texture, 0);
    return { texture, buffer, width, height };
  }

  resize(width: number, height: number, scale: number) {
    if (width === this.width && height === this.height && scale === this.scale) return;
    this.width = width;
    this.height = height;
    this.scale = scale;
    this.canvas.width = Math.max(1, Math.round(width * scale));
    this.canvas.height = Math.max(1, Math.round(height * scale));
    const { gl } = this;
    if (this.lightTarget) {
      gl.deleteTexture(this.lightTarget.texture);
      gl.deleteFramebuffer(this.lightTarget.buffer);
    }
    const detail = Math.min(0.5, 760 / width);
    this.lightTarget = this.target(Math.max(2, Math.round(width * detail)), Math.max(2, Math.round(height * detail)), gl.RGBA16F, gl.RGBA);
  }

  private sample(unit: number, texture: WebGLTexture, location: WebGLUniformLocation | null) {
    const { gl } = this;
    gl.activeTexture(gl.TEXTURE0 + unit);
    gl.bindTexture(gl.TEXTURE_2D, texture);
    gl.uniform1i(location, unit);
  }

  private setDigits(u: Program["uniforms"], digits: DigitFrame) {
    const { gl } = this;
    this.sample(0, this.atlasTexture, u.uAtlas);
    gl.uniform2f(u.uTexel, 1 / this.atlas.cellWidth, 1 / this.atlas.cellHeight);
    gl.uniform1fv(u.uOrigin, origins);
    gl.uniform1iv(u.uFrom, digits.from);
    gl.uniform1iv(u.uTo, digits.to);
    gl.uniform1fv(u.uMix, digits.mix);
  }

  private setSpace(u: Program["uniforms"], frame: LightFrame) {
    const { gl } = this;
    gl.uniform2f(u.uSize, this.width, this.height);
    gl.uniform3f(u.uPose, frame.x, frame.baseline, frame.em);
    gl.uniform4f(u.uBar, frame.bar.x, frame.bar.y, frame.bar.width, frame.bar.height);
    gl.uniform1f(u.uLit, frame.lit);
    gl.uniform2f(u.uSwing, frame.swing[0], frame.swing[1]);
  }

  render(frame: LightFrame) {
    const { gl, lightTarget } = this;
    if (!lightTarget) return;
    const on = frame.power > 0.002 && frame.lit > 0.0005;
    if (on) {
      const { from, to, mix } = frame.digits;
      const key = `${from}|${to}|${mix}`;
      if (key !== this.shapeKey) {
        this.shapeKey = key;
        gl.useProgram(this.shape.program);
        gl.bindFramebuffer(gl.FRAMEBUFFER, this.shapeTarget.buffer);
        gl.viewport(0, 0, this.shapeTarget.width, this.shapeTarget.height);
        this.setDigits(this.shape.uniforms, frame.digits);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
      }
      gl.useProgram(this.light.program);
      gl.bindFramebuffer(gl.FRAMEBUFFER, lightTarget.buffer);
      gl.viewport(0, 0, lightTarget.width, lightTarget.height);
      this.setSpace(this.light.uniforms, frame);
      this.sample(0, this.shapeTarget.texture, this.light.uniforms.uShape);
      gl.drawArrays(gl.TRIANGLES, 0, 3);
    }
    const u = this.draw.uniforms;
    gl.useProgram(this.draw.program);
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
    gl.viewport(0, 0, this.canvas.width, this.canvas.height);
    this.setDigits(u, frame.digits);
    this.setSpace(u, frame);
    this.sample(1, lightTarget.texture, u.uLight);
    gl.uniform1f(u.uPower, on ? frame.power : 0);
    gl.uniform1f(u.uFlat, frame.flat);
    gl.uniform1f(u.uGhost, frame.ghost);
    gl.uniform1f(u.uDay, frame.day);
    gl.uniform1f(u.uTime, frame.time);
    gl.uniform1f(u.uScale, this.scale);
    gl.uniform3f(u.uInk, ...frame.palette.ink);
    gl.uniform3f(u.uGhostInk, ...frame.palette.ghost);
    gl.uniform3f(u.uTrack, ...frame.palette.track);
    gl.uniform3f(u.uGo, ...frame.palette.go);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  }
}

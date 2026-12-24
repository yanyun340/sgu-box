#version 460 core
#include <flutter/runtime_effect.glsl>

// 致敬 Obsidian Prism (master-shaders.js) 的双世界光学背景着色器：
// - mode 0.0: Obsidian Caustics / Daylight Crystal（域扭曲黑曜丝绸 + 柔焦水波焦散 + 微弱棱镜色散）
// - mode 1.0: Liquid Mica（余弦光场网格 + 光滑 SDF 液态云母折射透镜）
// - uWarmth 1.0: Warm Charcoal / Warm Alabaster（暖玉宣纸 / 暖炭黑曜调性）
// 末尾叠加 Interleaved Gradient Blue-Noise 抖动，彻底消除 8-bit 渐变色带。

uniform vec2 uSize;
uniform float uTime;
uniform float uIsDark;
uniform float uMode;
uniform float uWarmth;
uniform vec2 uPointer;

out vec4 fragColor;

float h21(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

float vn(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  vec2 u = f * f * (3.0 - 2.0 * f);
  return mix(
    mix(h21(i), h21(i + vec2(1.0, 0.0)), u.x),
    mix(h21(i + vec2(0.0, 1.0)), h21(i + vec2(1.0, 1.0)), u.x),
    u.y
  );
}

float fbm3(vec2 p) {
  mat2 rot = mat2(0.80, -0.60, 0.60, 0.80);
  float v = 0.0;
  float a = 0.54;
  for (int i = 0; i < 3; i++) {
    v += a * vn(p);
    p = rot * p * 2.03 + vec2(1.7, 9.2);
    a *= 0.48;
  }
  return v;
}

float caust(vec2 p, float t) {
  vec2 q = vec2(
    fbm3(p * 1.15 + vec2(0.0, t * 0.08)),
    fbm3(p * 1.15 + vec2(5.2, -t * 0.06))
  );
  vec2 r = vec2(
    fbm3(p * 1.35 + 1.55 * q + vec2(t * 0.05, 1.4)),
    fbm3(p * 1.35 + 1.55 * q + vec2(-2.1, t * 0.04))
  );
  float r1 = 1.0 - abs(sin((p.x * 1.6 + r.x * 3.1 - r.y * 1.4) * 1.8));
  float r2 = 1.0 - abs(sin((p.y * 1.4 - r.y * 2.7 + q.x * 2.2) * 1.6));
  return pow(clamp(r1 * 0.58 + r2 * 0.42, 0.0, 1.0), 4.0) * (0.55 + 0.45 * r.x);
}

float smin(float a, float b, float k) {
  float h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
  return mix(b, a, h) - k * h * (1.0 - h);
}

vec3 cosPal(float t, vec3 a, vec3 b, vec3 d) {
  return a + b * cos(6.2831853 * (t + d));
}

float micaSdf(vec2 p, vec2 c1, vec2 c2, vec2 c3) {
  float d1 = length((p - c1) * vec2(0.86, 1.12)) - 0.36;
  float d2 = length((p - c2) * vec2(1.05, 0.90)) - 0.30;
  float d3 = length((p - c3) * vec2(0.95, 1.08)) - 0.24;
  return smin(smin(d1, d2, 0.28), d3, 0.26);
}

float bnDither(vec2 fc) {
  return fract(52.9829189 * fract(dot(fc, vec2(0.06711056, 0.00583715))));
}

void main() {
  vec2 safeSize = max(uSize, vec2(1.0));
  vec2 frag = FlutterFragCoord().xy;
  vec2 vUv = frag / safeSize;
  float asp = safeSize.x / safeSize.y;
  vec2 uv = (vUv - 0.5) * vec2(asp, 1.0);

  // 主色：冷调 Cobalt / 暖调 Terracotta Amber
  vec3 accent = mix(
    vec3(0.357, 0.537, 0.839),
    vec3(0.851, 0.467, 0.341),
    uWarmth
  );

  vec3 col;
  if (uMode < 0.5) {
    // World 1: Obsidian Caustics / Daylight Crystal Silk
    vec2 p = uv * 1.45 + uPointer * vec2(0.10, -0.08);
    float t = uTime * 0.28;
    float d = 0.007;
    vec3 cRgb = vec3(
      caust(p + vec2(d, 0.002), t),
      caust(p, t),
      caust(p - vec2(d, 0.002), t)
    );
    float silk = fbm3(p * 0.85 + vec2(t * 0.03, -t * 0.02));

    vec3 bCol = mix(
      mix(vec3(0.910, 0.935, 0.968), vec3(0.955, 0.938, 0.905), uWarmth),
      mix(vec3(0.036, 0.042, 0.062), vec3(0.066, 0.058, 0.052), uWarmth),
      uIsDark
    );
    vec3 mCol = mix(
      mix(vec3(0.828, 0.875, 0.942), vec3(0.892, 0.858, 0.808), uWarmth),
      mix(vec3(0.082, 0.102, 0.148), vec3(0.122, 0.100, 0.086), uWarmth),
      uIsDark
    );
    col = mix(bCol, mCol, smoothstep(0.20, 0.82, silk));

    vec2 fp = (vUv - vec2(0.70, 0.28)) * vec2(1.15, 1.35);
    float glow = exp(-dot(fp, fp));
    vec3 tint = mix(vec3(0.84, 0.90, 0.99), mix(accent, vec3(0.68, 0.78, 0.98), 0.34), 0.62);
    col += cRgb * tint * mix(0.22, 0.48, uIsDark) * (0.50 + 0.70 * glow);

    // 柔和四角渐晕，凸显中央阅读区纵深
    float vig = 1.0 - smoothstep(0.42, 1.35, length(uv * vec2(0.82, 0.92)));
    col = mix(bCol * mix(0.95, 0.78, uIsDark), col, 0.68 + 0.32 * vig);
  } else {
    // World 2: Liquid Mica（液态云母柔光折射球体 + 余弦丝绸光场）
    float t = uTime * 0.24;
    vec2 c1 = vec2(0.22 + sin(t * 0.72) * 0.10, -0.18 + cos(t * 0.58) * 0.09) + uPointer * vec2(0.06, -0.05);
    vec2 c2 = vec2(-0.18 + cos(t * 0.51) * 0.12, 0.12 + sin(t * 0.67) * 0.10) - uPointer * vec2(0.04, -0.03);
    vec2 c3 = vec2(0.12 + sin(t * 0.43 + 1.4) * 0.14, 0.28 + cos(t * 0.49 + 0.8) * 0.08);

    float sdf = micaSdf(uv, c1, c2, c3);
    vec2 e = vec2(0.012, 0.0);
    vec2 grad = vec2(
      micaSdf(uv + e.xy, c1, c2, c3) - sdf,
      micaSdf(uv + e.yx, c1, c2, c3) - sdf
    ) / e.x;
    vec2 rp = uv + grad * 0.065;

    float fld = 0.5
        + 0.26 * sin(rp.x * 2.4 + t * 0.8 + sin(rp.y * 1.9 - t * 0.5))
        + 0.24 * cos(rp.y * 2.7 - t * 0.65 + cos(rp.x * 2.1 + t * 0.4));

    vec3 lCol = cosPal(
      fld,
      mix(vec3(0.912, 0.932, 0.964), vec3(0.952, 0.934, 0.902), uWarmth),
      mix(vec3(0.055, 0.052, 0.066), vec3(0.050, 0.044, 0.040), uWarmth),
      mix(vec3(0.08, 0.18, 0.30), vec3(0.02, 0.12, 0.24), uWarmth)
    );
    vec3 dCol = cosPal(
      fld,
      mix(vec3(0.070, 0.086, 0.126), vec3(0.100, 0.088, 0.078), uWarmth),
      mix(vec3(0.042, 0.052, 0.076), vec3(0.048, 0.038, 0.032), uWarmth),
      mix(vec3(0.12, 0.22, 0.36), vec3(0.04, 0.14, 0.26), uWarmth)
    );
    col = mix(lCol, dCol, uIsDark);

    float inside = 1.0 - smoothstep(-0.08, 0.15, sdf);
    float rim = exp(-pow(sdf / 0.055, 2.0)) * clamp(length(grad), 0.2, 1.25);
    vec3 tint = mix(accent, vec3(0.95, 0.96, 1.0), uIsDark > 0.5 ? 0.34 : 0.62);
    col = mix(col, mix(col, tint, uIsDark > 0.5 ? 0.16 : 0.12), inside)
        + tint * rim * (uIsDark > 0.5 ? 0.22 : 0.14);
  }

  col += (bnDither(frag) - 0.5) / 255.0;
  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}

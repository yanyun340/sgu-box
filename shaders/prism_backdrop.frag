#version 460 core
#include <flutter/runtime_effect.glsl>

// 致敬 Obsidian Prism (master-shaders.js) 的活态动态光学背景着色器：
// - mode 0.0: Obsidian Caustics / Daylight Crystal（流动极光柔光池 + 域扭曲丝绸焦散 + 棱镜 RGB 色散）
// - mode 1.0: Liquid Mica（液态云母 SDF 折射融球 + 虹彩余弦波场）
// - uWarmth 1.0: Warm Charcoal / Warm Alabaster（暖玉宣纸 / 暖炭黑曜调性）
// 优化：单次域扭曲 + 三通道相位偏移色散（噪声开销降低 ~70%），30fps 全屏丝滑流动且不抢占前景 120fps。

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

float fbm2(vec2 p) {
  mat2 rot = mat2(0.80, -0.60, 0.60, 0.80);
  float v = 0.56 * vn(p);
  p = rot * p * 2.02 + vec2(1.7, 9.2);
  v += 0.30 * vn(p);
  return v;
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

float smin(float a, float b, float k) {
  float h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
  return mix(b, a, h) - k * h * (1.0 - h);
}

vec3 cosPal(float t, vec3 a, vec3 b, vec3 d) {
  return a + b * cos(6.2831853 * (t + d));
}

float micaSdf(vec2 p, vec2 c1, vec2 c2, vec2 c3) {
  float d1 = length((p - c1) * vec2(0.86, 1.12)) - 0.34;
  float d2 = length((p - c2) * vec2(1.05, 0.90)) - 0.28;
  float d3 = length((p - c3) * vec2(0.95, 1.08)) - 0.23;
  return smin(smin(d1, d2, 0.30), d3, 0.28);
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

  vec3 accent = mix(
    vec3(0.357, 0.537, 0.839),
    vec3(0.851, 0.467, 0.341),
    uWarmth
  );

  vec3 col;
  if (uMode < 0.5) {
    // World 1: 克制柔光氛围画布（极缓呼吸流速 + 柔和焦散光池，托底不抢前景内容）
    float t = uTime * 0.24;
    vec2 p = uv * 1.24 + uPointer * vec2(0.08, -0.06);

    // 两个极慢游弋的柔和光池，仅提供微弱空间深度
    vec2 orb1 = vec2(sin(t * 0.44) * 0.30 + 0.14, cos(t * 0.35) * 0.28 - 0.16)
        + uPointer * vec2(0.06, -0.04);
    vec2 orb2 = vec2(cos(t * 0.38 + 1.8) * 0.32 - 0.16, sin(t * 0.48 + 0.7) * 0.28 + 0.18)
        - uPointer * vec2(0.05, -0.03);
    float g1 = exp(-dot(uv - orb1, uv - orb1) * 2.4);
    float g2 = exp(-dot(uv - orb2, uv - orb2) * 2.2);

    // 单次域扭曲丝绸焦散场（收敛对比度，去噪显净）
    vec2 q = vec2(
      fbm2(p * 1.06 + vec2(t * 0.14, -t * 0.11)),
      fbm2(p * 1.06 + vec2(5.2 - t * 0.11, t * 0.13))
    );
    vec2 r = vec2(
      fbm3(p * 1.18 + 1.25 * q + vec2(t * 0.12, 1.4 - t * 0.10)),
      fbm3(p * 1.18 + 1.25 * q + vec2(-2.1 - t * 0.09, t * 0.11))
    );
    float silk = clamp(0.55 * r.x + 0.45 * q.y, 0.0, 1.0);

    vec3 phaseA = vec3(p.x * 1.45 + r.x * 2.60 - r.y * 1.20 + t * 0.26)
        + vec3(0.025, 0.0, -0.025);
    vec3 phaseB = vec3(p.y * 1.30 - r.y * 2.25 + q.x * 1.85 - t * 0.22)
        + vec3(-0.02, 0.0, 0.02);
    vec3 ridge1 = 1.0 - abs(sin(phaseA * 1.55));
    vec3 ridge2 = 1.0 - abs(sin(phaseB * 1.42));
    vec3 cRgb = pow(clamp(ridge1 * 0.58 + ridge2 * 0.42, 0.0001, 1.0), vec3(3.2))
        * (0.50 + 0.50 * r.x);

    vec3 bCol = mix(
      mix(vec3(0.922, 0.941, 0.968), vec3(0.948, 0.935, 0.908), uWarmth),
      mix(vec3(0.036, 0.042, 0.062), vec3(0.062, 0.056, 0.050), uWarmth),
      uIsDark
    );
    vec3 mCol = mix(
      mix(vec3(0.862, 0.896, 0.945), vec3(0.905, 0.878, 0.836), uWarmth),
      mix(vec3(0.072, 0.092, 0.136), vec3(0.112, 0.094, 0.080), uWarmth),
      uIsDark
    );
    col = mix(bCol, mCol, smoothstep(0.18, 0.84, silk));

    // 低饱和环境柔光池（去刺眼紫红，回归静谧耐看）
    vec3 pool1 = mix(vec3(0.320, 0.545, 0.920), vec3(0.830, 0.520, 0.390), uWarmth);
    vec3 pool2 = mix(vec3(0.490, 0.520, 0.820), vec3(0.910, 0.740, 0.480), uWarmth);
    float poolAmp = mix(0.14, 0.19, uIsDark);
    col = mix(col, mix(col, pool1, 0.56), g1 * poolAmp);
    col = mix(col, mix(col, pool2, 0.52), g2 * poolAmp * 0.85);

    vec3 causticTint = mix(
      mix(vec3(0.45, 0.65, 0.96), vec3(0.86, 0.58, 0.42), uWarmth),
      mix(vec3(0.62, 0.78, 0.98), vec3(0.94, 0.76, 0.56), uWarmth),
      uIsDark
    );
    col += cRgb * causticTint * mix(0.11, 0.22, uIsDark)
        * (0.45 + 0.55 * clamp(g1 + g2, 0.0, 1.0));

    float vig = 1.0 - smoothstep(0.45, 1.45, length(uv * vec2(0.80, 0.90)));
    col = mix(bCol * mix(0.97, 0.80, uIsDark), col, 0.78 + 0.22 * vig);
  } else {
    // World 2: Liquid Mica（收敛版静谧液态云母，极缓游弋 + 柔和折射轮廓）
    float t = uTime * 0.22;
    vec2 c1 = vec2(sin(t * 0.64) * 0.22 + 0.12, cos(t * 0.52) * 0.22 - 0.14)
        + uPointer * vec2(0.07, -0.05);
    vec2 c2 = vec2(cos(t * 0.48 + 1.1) * 0.24 - 0.14, sin(t * 0.61 + 0.5) * 0.22 + 0.12)
        - uPointer * vec2(0.05, -0.04);
    vec2 c3 = vec2(sin(t * 0.41 + 2.3) * 0.22 + 0.04, cos(t * 0.55 + 1.6) * 0.24 + 0.18);

    float sdf = micaSdf(uv, c1, c2, c3);
    vec2 e = vec2(0.012, 0.0);
    vec2 grad = vec2(
      micaSdf(uv + e.xy, c1, c2, c3) - sdf,
      micaSdf(uv + e.yx, c1, c2, c3) - sdf
    ) / e.x;
    vec2 rp = uv + grad * 0.070;

    float fld = 0.5
        + 0.22 * sin(rp.x * 2.2 + t * 0.72 + sin(rp.y * 1.8 - t * 0.52))
        + 0.20 * cos(rp.y * 2.4 - t * 0.62 + cos(rp.x * 1.9 + t * 0.46));

    vec3 lCol = cosPal(
      fld,
      vec3(0.918, 0.938, 0.964),
      vec3(0.042, 0.038, 0.048),
      vec3(0.06, 0.18, 0.34)
    );
    vec3 dCol = cosPal(
      fld,
      vec3(0.060, 0.074, 0.112),
      vec3(0.036, 0.042, 0.064),
      vec3(0.10, 0.22, 0.38)
    );
    col = mix(lCol, dCol, uIsDark);

    float inside = 1.0 - smoothstep(-0.08, 0.16, sdf);
    float sdfNorm = sdf / 0.052;
    float rim = exp(-(sdfNorm * sdfNorm)) * clamp(length(grad), 0.20, 1.15);
    vec3 rimSpec = mix(
      vec3(0.50, 0.72, 0.98),
      vec3(0.76, 0.74, 0.96),
      0.5 + 0.5 * sin(atan(grad.y, grad.x + 0.0001) * 2.0 + t * 0.65)
    );
    vec3 innerTint = mix(accent, vec3(0.92, 0.96, 1.0), uIsDark > 0.5 ? 0.24 : 0.62);
    col = mix(col, mix(col, innerTint, uIsDark > 0.5 ? 0.16 : 0.11), inside)
        + rimSpec * rim * (uIsDark > 0.5 ? 0.16 : 0.11);
  }

  col += (bnDither(frag) - 0.5) / 255.0;
  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}

#version 460 core
#include <flutter/runtime_effect.glsl>

// 液态玻璃控件（滑块 & 开关）解析 SDF 光学折射着色器
// 光学方程源自 MIT 开源项目 bilalgursen/liquid-glass (Copyright (c) 2026 Bilal Abdullah Gürşen)，
// 改写为单通道解析轨道采样，实现零离屏纹理上传的 120fps 真物理轨道折射与 RGB 色散。

uniform vec2 uSize;        // 0..1
uniform float uUnit;       // 2
uniform vec4 uTrackRect;   // 3..6: x, centerY, length, height (px)
uniform float uFillEnd;    // 7: 填充轨道右端 x (px)
uniform float uFillOpacity;// 8: 填充轨不透明度 0..1
uniform vec3 uTrackColor;  // 9..11: 未填底轨颜色
uniform vec3 uAccentColor; // 12..14: 已填高亮轨颜色
uniform vec2 uCenter;      // 15..16: 透镜中心 (px)
uniform vec2 uHalf;        // 17..18: 透镜半宽/半高 (px)
uniform vec2 uStretch;     // 19..20: 速度拉伸 (stretchX, stretchY)
uniform float uShiftX;     // 21: 速度微偏移 (px)
uniform float uRadius;     // 22: 透镜圆角半径 (px)
uniform float uBevel;      // 23: 倒角宽度 (px)
uniform float uRefract;    // 24: 边缘折射强度 (px)
uniform float uDisp;       // 25: RGB 色散系数
uniform float uFrost;      // 26: 磨砂程度 (1=静置白胶囊, 0=透明宽透镜)
uniform float uRim;        // 27: 菲涅耳边缘光强
uniform float uInner;      // 28: 内壁暗部层次强度
uniform float uTopRefl;    // 29: 顶部镜面反射强度
uniform float uCaustic;    // 30: 底部焦散回光强度
uniform float uShadowOp;   // 31: 投影不透明度
uniform float uShadowSoft; // 32: 投影柔和半径 (px)
uniform float uShadowOff;  // 33: 投影垂直偏移 (px)
uniform float uIsDark;     // 34: 0=浅色, 1=深色
uniform float uPressedGlow;// 35: 按下微白光晕

out vec4 fragColor;

float sdRoundBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + vec2(r);
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

// 解析采样底层轨道（含抗锯齿未填轨道与彩色高亮轨道）
vec4 sampleTrack(vec2 pt) {
  float tx = uTrackRect.x;
  float ty = uTrackRect.y;
  float tLen = max(uTrackRect.z, 1.0);
  float tH = max(uTrackRect.w, 1.0);
  float r = tH * 0.5;

  vec2 trackCenter = vec2(tx + tLen * 0.5, ty);
  float dTrack = sdRoundBox(pt - trackCenter, vec2(tLen * 0.5, r), r);
  float aTrack = 1.0 - smoothstep(-0.9, 0.9, dTrack);
  if (aTrack <= 0.001) {
    return vec4(0.0);
  }

  vec3 col = uTrackColor;
  if (uFillOpacity > 0.001 && uFillEnd > tx) {
    float fillLen = clamp(max(tH, uFillEnd - tx), 0.0, tLen);
    vec2 fillCenter = vec2(tx + fillLen * 0.5, ty);
    float dFill = sdRoundBox(pt - fillCenter, vec2(fillLen * 0.5, r), r);
    float aFill = (1.0 - smoothstep(-0.9, 0.9, dFill)) * uFillOpacity;
    col = mix(col, uAccentColor, aFill);
  }
  return vec4(col, aTrack);
}

void main() {
  vec2 pt = clamp(FlutterFragCoord().xy, vec2(0.0), max(uSize, vec2(1.0)));
  vec4 base = sampleTrack(pt);

  vec2 safeStretch = max(uStretch, vec2(0.5));
  vec2 local = (pt - uCenter) / safeStretch;
  vec2 halfSz = max(uHalf, vec2(1.0));
  float rad = clamp(uRadius, 0.5, min(halfSz.x, halfSz.y) - 0.25);
  float bevel = max(uBevel, 1.0);

  float dist = sdRoundBox(local, halfSz, rad);

  // 1. 倒角高度场与法线（边缘 0 -> 中心平顶 1）
  float dIn = clamp((-dist) / bevel, 0.0, 1.0);
  float hArg = 1.0 - pow(max(dIn, 1e-4), 0.7142857);
  float h = sqrt(max(0.0, 1.0 - hArg * hArg));

  float eps = max(0.75, 1.25 * uUnit);
  float distX = sdRoundBox(local + vec2(eps, 0.0), halfSz, rad);
  float distY = sdRoundBox(local + vec2(0.0, eps), halfSz, rad);

  float dInX = clamp((-distX) / bevel, 0.0, 1.0);
  float hArgX = 1.0 - pow(max(dInX, 1e-4), 0.7142857);
  float hX = sqrt(max(0.0, 1.0 - hArgX * hArgX));

  float dInY = clamp((-distY) / bevel, 0.0, 1.0);
  float hArgY = 1.0 - pow(max(dInY, 1e-4), 0.7142857);
  float hY = sqrt(max(0.0, 1.0 - hArgY * hArgY));

  vec2 gradH = vec2(hX - h, hY - h) / eps;
  vec3 normal = normalize(vec3(-gradH * 28.0, 1.0));
  float depth = clamp(1.0 - h, 0.0, 1.0);
  float edge = 1.0 - smoothstep(0.0, bevel * 0.42, -dist);

  vec2 rawDir = vec2(distX - dist, distY - dist);
  float dirLen = length(rawDir);
  vec2 sdfDir = dirLen > 1e-4 ? (rawDir / dirLen) : vec2(0.0, -1.0);

  // 2. 物理边缘折射与三通道 RGB 色散采样底轨
  vec2 refr = -sdfDir * uRefract * pow(max(edge, 1e-4), 1.55);
  vec2 origin = uCenter + vec2(uShiftX, 0.0) + local;
  float disp = uDisp * 0.42;

  vec4 trR = sampleTrack(origin + refr * (1.0 + disp));
  vec4 trG = sampleTrack(origin + refr);
  vec4 trB = sampleTrack(origin + refr * (1.0 - disp));

  // 透明透镜内部底色（透出底层画布的清透晶感）
  vec3 clearAmbient = mix(vec3(0.955, 0.968, 0.988), vec3(0.115, 0.145, 0.215), uIsDark);
  vec3 refrCol = vec3(
    mix(clearAmbient.r, trR.r, trR.a),
    mix(clearAmbient.g, trG.g, trG.a),
    mix(clearAmbient.b, trB.b, trB.a)
  );
  float trackCoverage = max(trG.a, max(trR.a, trB.a) * 0.85);

  // 3. 顶部镜面反射 & 静置态温润纯白磨砂胶囊
  float nx = local.x / halfSz.x;
  float topMask = (1.0 - smoothstep(-0.08, 0.75, local.y / halfSz.y)) * (1.0 - nx * 0.12);
  vec3 glass = refrCol * mix(vec3(1.0), vec3(0.94, 0.96, 1.0), topMask * uTopRefl * 0.35);
  glass += mix(vec3(0.20), vec3(0.18, 0.22, 0.30), uIsDark) * topMask * uTopRefl * (1.0 - uFrost);

  vec3 frostCenter = vec3(0.995, 0.997, 1.0);
  vec3 frostEdge = mix(vec3(0.90, 0.915, 0.94), vec3(0.86, 0.88, 0.92), uIsDark);
  vec3 frostedPill = mix(frostCenter, frostEdge, pow(max(depth, 1e-4), 1.55));
  glass = mix(glass, frostedPill, uFrost);

  // 4. 玻璃内壁层次感
  float up = clamp(-sdfDir.y, 0.0, 1.0);
  float left = clamp(-sdfDir.x, 0.0, 1.0);
  float right = clamp(sdfDir.x, 0.0, 1.0);
  float down = clamp(sdfDir.y, 0.0, 1.0);

  float innerRim = smoothstep(-bevel * 0.22, -bevel * 0.025, dist) *
      (up + left * 0.6 + right * 0.3 + down * 0.15) * uInner * 1.4;
  glass *= clamp(1.0 - innerRim * mix(0.42, 0.25, uIsDark), 0.68, 1.0);

  // 5. 菲涅耳斜角亮银棱边高光 + 底部焦散暖微光
  float rimW = max(1.15, uUnit * 1.15);
  float rimBand = 1.0 - smoothstep(0.0, rimW * 2.1, abs(dist + rimW * 0.75));
  float dirWeight = pow(max(up, 1e-4), 1.6) * 0.95 +
      pow(max(left, 1e-4), 1.8) * 0.65 +
      pow(max(right, 1e-4), 1.8) * 0.55 +
      pow(max(down, 1e-4), 1.6) * 0.35;
  vec3 rimTint = mix(
    vec3(1.0),
    mix(vec3(0.84, 0.92, 1.0), vec3(1.0, 0.96, 0.90), 1.0 - smoothstep(-0.5, 0.15, nx)),
    down * 0.5
  );
  float fresnel = pow(max(clamp(1.0 - normal.z, 0.0, 1.0), 1e-4), 4.5);
  float rimBoost = mix(0.95, 1.35, uIsDark);
  glass += rimTint * (rimBand * dirWeight * uRim * rimBoost + fresnel * 0.16 * (1.0 - uFrost));

  // 静置白胶囊轮廓极淡微描边（浅色模式下清晰可见）
  float restOutline = (1.0 - smoothstep(0.0, 1.3, abs(dist + 0.5))) * uFrost * mix(0.10, 0.16, uIsDark);
  glass = mix(glass, mix(vec3(0.68, 0.72, 0.78), vec3(1.0), uIsDark), restOutline);

  // 底部焦散折射回光
  vec3 causticColor = mix(vec3(1.0, 0.95, 0.90), uAccentColor * 0.6 + vec3(0.4), uIsDark);
  glass += causticColor * smoothstep(0.68, 0.98, depth) * down * uCaustic * 1.25;

  // 按下瞬间微亮通透感
  glass = mix(glass, vec3(1.0), uPressedGlow * 0.12 * (1.0 - uFrost));

  // 6. 胶囊透明度：静置完全不透明白胶囊；打开宽透镜时中心晶莹通透、边缘和轨道处实体折射
  float lensFillAlpha = mix(
    clamp(0.28 + trackCoverage * 0.68 + edge * 0.38 + rimBand * 0.45, 0.0, 0.98),
    1.0,
    uFrost
  );

  // 抗锯齿透镜遮罩
  float lensMask = 1.0 - smoothstep(-0.95, 0.95, dist);

  // 7. 双层玻璃投影（静置轻投影托底，按下打开透镜后转为柔和悬浮投影）
  float shOff = max(uShadowOff, 1.0);
  float shSoft = max(uShadowSoft, 2.0);
  float dShNear = sdRoundBox(local - vec2(0.0, shOff * 0.45), halfSz, rad);
  float dShFar = sdRoundBox(local - vec2(0.0, shOff * 0.95), halfSz, rad);
  float restSh = (1.0 - smoothstep(-1.0, 5.5, sdRoundBox(local - vec2(0.0, 1.6), halfSz, rad))) *
      mix(0.16, 0.34, uIsDark) * uFrost;
  float glassSh = ((1.0 - smoothstep(-3.0, shSoft, dShNear)) * uShadowOp +
      (1.0 - smoothstep(-5.0, shSoft * 1.45, dShFar)) * uShadowOp * 0.8) *
      (1.0 - uFrost);
  float shadowA = clamp((restSh + glassSh) * (1.0 - lensMask), 0.0, 0.45);

  // 全程预乘 Alpha SrcOver 合成：阴影 -> 底层轨道 -> 液态玻璃透镜（杜绝除零与 rgb > a）
  float trackShadowDarken = 1.0 - shadowA * 0.65;
  vec3 underPremul = base.rgb * trackShadowDarken * base.a;
  float underA = base.a + shadowA * (1.0 - base.a);

  float finalGlassA = lensFillAlpha * lensMask;
  vec3 glassPremul = clamp(glass, 0.0, 1.0) * finalGlassA;
  vec3 finalPremul = glassPremul + underPremul * (1.0 - finalGlassA);
  float finalA = finalGlassA + underA * (1.0 - finalGlassA);

  fragColor = vec4(min(finalPremul, vec3(finalA)), clamp(finalA, 0.0, 1.0));
}

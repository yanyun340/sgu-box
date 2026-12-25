#version 460 core
#include <flutter/runtime_effect.glsl>

// 导航栏与分段控制器实时液态玻璃透镜 ImageFilter 着色器（Impeller 专用）
// 当滑块按下或穿越选项时，实时折射弯曲并轻微放大透镜下方的图标与文字，叠加菲涅耳高光边与微色散。

uniform vec2 uSize;        // 0..1: Impeller 自动填入纹理物理像素尺寸
uniform vec2 uCenter;      // 2..3: 透镜中心归一化 UV (0..1, 左上原点)
uniform vec2 uHalf;        // 4..5: 透镜半宽/半高归一化 UV (0..1)
uniform vec2 uStretch;     // 6..7: 速度果冻拉伸 (stretchX, stretchY)
uniform float uRadiusNorm; // 8: 圆角半径（按高度归一化）
uniform float uStrength;   // 9: 透镜开启强度 (0=直通无开销, 1=完全透明折射透镜)
uniform float uRefract;    // 10: 折射幅度（按高度归一化）
uniform float uDisp;       // 11: RGB 色散系数
uniform float uMagnify;    // 12: 中心微放大系数
uniform float uIsDark;     // 13: 0=浅色, 1=深色
uniform float uBriefGlow;  // 14: 落位瞬时柔和微光 (0..1)

uniform sampler2D uTexture;

out vec4 fragColor;

float sdRoundBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + vec2(r);
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

vec4 sampleInput(vec2 logicalUv) {
  vec2 uv = clamp(logicalUv, vec2(0.001), vec2(0.999));
#if defined(IMPELLER_TARGET_OPENGLES) && !defined(IMPELLER_OPENGLES_UNFLIPPED_DEPRECATED)
  uv.y = 1.0 - uv.y;
#endif
  return texture(uTexture, uv);
}

void main() {
  vec2 safeSize = max(uSize, vec2(1.0));
  // FlutterFragCoord().xy 始终为左上原点像素坐标，仅在 sampleInput() 内针对 OpenGL ES 翻转一次纹理 V
  vec2 logicalUv = FlutterFragCoord().xy / safeSize;

  vec4 orig = sampleInput(logicalUv);
  vec4 result = orig;
  float activeAmt = max(uStrength, uBriefGlow);

  if (activeAmt > 0.005) {
    float asp = safeSize.x / safeSize.y;
    vec2 scaleAspect = vec2(asp, 1.0);
    vec2 safeStretch = max(uStretch, vec2(0.6));

    vec2 local = ((logicalUv - uCenter) * scaleAspect) / safeStretch;
    vec2 halfAsp = max(uHalf * scaleAspect, vec2(0.01));
    float rad = clamp(uRadiusNorm, 0.005, min(halfAsp.x, halfAsp.y) - 0.002);
    float bevel = max(halfAsp.y * 0.72, 0.04);

    float dist = sdRoundBox(local, halfAsp, rad);
    float aa = max(1.5 / safeSize.y, 0.002);
    float shapeMask = 1.0 - smoothstep(-aa, aa, dist);
    float refrMask = shapeMask * uStrength;

    // 倒角法线与边缘折射方向
    float eps = 0.008;
    float distX = sdRoundBox(local + vec2(eps, 0.0), halfAsp, rad);
    float distY = sdRoundBox(local + vec2(0.0, eps), halfAsp, rad);
    vec2 rawDir = vec2(distX - dist, distY - dist);
    float dLen = length(rawDir);
    vec2 sdfDir = dLen > 1e-4 ? (rawDir / dLen) : vec2(0.0, -1.0);

    float edge = 1.0 - smoothstep(0.0, bevel * 0.58, -dist);
    float dIn = clamp((-dist) / bevel, 0.0, 1.0);
    float hArg = 1.0 - pow(max(dIn, 1e-4), 0.72);
    float h = sqrt(max(0.0, 1.0 - hArg * hArg));

    // 中心轻度放大 + 边缘弧面折射 + 三通道微色散
    vec2 magLocal = local / (1.0 + uMagnify * h * uStrength);
    vec2 refrVec = -sdfDir * (uRefract * pow(max(edge, 1e-4), 1.55) * uStrength);
    float disp = uDisp * 0.36 * uStrength;

    vec2 uvBase = uCenter + (magLocal * safeStretch) / scaleAspect;
    vec2 uvR = uvBase + (refrVec * (1.0 + disp)) / scaleAspect;
    vec2 uvG = uvBase + refrVec / scaleAspect;
    vec2 uvB = uvBase + (refrVec * (1.0 - disp)) / scaleAspect;

    vec4 cR = sampleInput(uvR);
    vec4 cG = sampleInput(uvG);
    vec4 cB = sampleInput(uvB);
    float refrA = max(cG.a, max(cR.a, cB.a));
    vec4 refrSample = vec4(
      min(vec3(cR.r, cG.g, cB.b), vec3(refrA)),
      refrA
    );

    // 顶部柔和镜面高光与菲涅耳斜角亮银棱边（严格预乘 SrcOver 叠加，杜绝 rgb > a）
    float up = clamp(-sdfDir.y, 0.0, 1.0);
    float left = clamp(-sdfDir.x, 0.0, 1.0);
    float right = clamp(sdfDir.x, 0.0, 1.0);
    float down = clamp(sdfDir.y, 0.0, 1.0);

    float rimBand = 1.0 - smoothstep(0.0, aa * 4.2, abs(dist + aa * 1.4));
    float rimLight = rimBand * (up * 0.95 + left * 0.60 + right * 0.45 + down * 0.30);
    float topCrown = (1.0 - smoothstep(-0.35, 0.65, local.y / halfAsp.y)) * (1.0 - edge * 0.4);

    vec3 glassTint = mix(vec3(1.0), vec3(0.86, 0.93, 1.0), uIsDark);
    float sheenAlpha = clamp(
      (topCrown * mix(0.12, 0.09, uIsDark) + rimLight * mix(0.48, 0.38, uIsDark)) * refrMask +
          uBriefGlow * 0.14 * shapeMask,
      0.0,
      0.65
    );

    vec4 blended = mix(orig, refrSample, refrMask);
    // 将高光作为独立预乘前景层 SrcOver 合成在折射结果之上，确保 rgb <= a
    vec3 outRgb = glassTint * sheenAlpha + blended.rgb * (1.0 - sheenAlpha);
    float outA = sheenAlpha + blended.a * (1.0 - sheenAlpha);
    result = mix(
      orig,
      vec4(min(clamp(outRgb, 0.0, 1.0), vec3(outA)), clamp(outA, 0.0, 1.0)),
      step(0.001, shapeMask)
    );
  }

  fragColor = result;
}

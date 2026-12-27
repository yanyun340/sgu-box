#version 460 core
#include <flutter/runtime_effect.glsl>

// 悬浮胶囊底部导航栏外壳实时液态玻璃 BackdropFilter 着色器（Impeller 正式版单 Pass 专用）
// - 直接运行于单层 BackdropFilter(ImageFilter.shader)，坐标系与真实胶囊外框严丝合缝、绝无双层错位；
// - 采用紧密 13-tap 同心三环轻柔采样（间距 <= 2.5px，零点阵重影）+ 胶囊边缘厚玻璃弧面折射 +
//   细腻微色散 + 纯中性无色清透薄洗 + 方向性菲涅耳对角镜面棱边；
// - 零 flutter_gpu 依赖，不随主题氛围染色，仅随浅/深色自动切换明暗。

uniform vec2 uSize;        // 0..1: Impeller 自动填入 Backdrop 纹理物理像素尺寸
uniform vec2 uDockCenter;  // 2..3: 底栏胶囊中心屏幕物理像素坐标（左上原点）
uniform vec2 uDockHalf;    // 4..5: 底栏胶囊半宽/半高物理像素
uniform float uDockRadius; // 6: 胶囊圆角半径（物理像素）
uniform float uDpr;        // 7: devicePixelRatio
uniform float uIsDark;     // 8: 0.0=浅色, 1.0=深色
uniform float uPress;      // 9: 0.0..1.1 按住/拖拽弹性呼吸强度

uniform sampler2D uTexture;

out vec4 fragColor;

float sdRoundBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + vec2(r);
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

vec4 sampleBackdrop(vec2 px, vec2 safeSize) {
  vec2 uv = clamp(px / safeSize, vec2(0.001), vec2(0.999));
#if defined(IMPELLER_TARGET_OPENGLES) && !defined(IMPELLER_OPENGLES_UNFLIPPED_DEPRECATED)
  uv.y = 1.0 - uv.y;
#endif
  return texture(uTexture, uv);
}

// 紧密 13-tap 高斯权重采样（小半径高密度，丝滑轻霜感且彻底消除文字重影点阵）
vec3 sampleFrostedTight(vec2 px, float radiusPx, vec2 safeSize) {
  vec3 sum = sampleBackdrop(px, safeSize).rgb * 0.22;
  float r1 = radiusPx * 0.45;
  float r2 = radiusPx * 0.82;
  float r3 = radiusPx;

  // 内环 4 点（十字）
  sum += sampleBackdrop(px + vec2(r1, 0.0), safeSize).rgb * 0.095;
  sum += sampleBackdrop(px + vec2(-r1, 0.0), safeSize).rgb * 0.095;
  sum += sampleBackdrop(px + vec2(0.0, r1), safeSize).rgb * 0.095;
  sum += sampleBackdrop(px + vec2(0.0, -r1), safeSize).rgb * 0.095;

  // 中环 4 点（45° 交错）
  float d2 = r2 * 0.70710678;
  sum += sampleBackdrop(px + vec2(d2, d2), safeSize).rgb * 0.065;
  sum += sampleBackdrop(px + vec2(-d2, d2), safeSize).rgb * 0.065;
  sum += sampleBackdrop(px + vec2(d2, -d2), safeSize).rgb * 0.065;
  sum += sampleBackdrop(px + vec2(-d2, -d2), safeSize).rgb * 0.065;

  // 外环 4 点（十字收尾）
  sum += sampleBackdrop(px + vec2(r3, 0.0), safeSize).rgb * 0.035;
  sum += sampleBackdrop(px + vec2(-r3, 0.0), safeSize).rgb * 0.035;
  sum += sampleBackdrop(px + vec2(0.0, r3), safeSize).rgb * 0.035;
  sum += sampleBackdrop(px + vec2(0.0, -r3), safeSize).rgb * 0.035;
  return sum;
}

vec3 adjustVibrancy(vec3 rgb, float saturationBoost) {
  float luma = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
  return clamp(mix(vec3(luma), rgb, saturationBoost), 0.0, 1.0);
}

void main() {
  vec2 safeSize = max(uSize, vec2(1.0));
  float dpr = max(uDpr, 1.0);
  vec2 halfPx = max(uDockHalf, vec2(12.0 * dpr));
  float radiusPx = clamp(uDockRadius, 2.0 * dpr, min(halfPx.x, halfPx.y));

  vec2 fragPx = FlutterFragCoord().xy;
  vec2 centerPx = uDockCenter;
  // 自适配局部裁剪纹理（若 uSize 接近底栏自身尺寸，则原点居中）
  if (safeSize.x < halfPx.x * 2.4 && safeSize.y < halfPx.y * 2.4) {
    centerPx = safeSize * 0.5;
  }

  vec2 localPx = fragPx - centerPx;
  float dist = sdRoundBox(localPx, halfPx, radiusPx);

  // 中心差分法计算平滑外法线（直边与圆角过渡无折痕）
  float eps = max(1.0, 0.85 * dpr);
  float gx = sdRoundBox(localPx + vec2(eps, 0.0), halfPx, radiusPx) -
             sdRoundBox(localPx - vec2(eps, 0.0), halfPx, radiusPx);
  float gy = sdRoundBox(localPx + vec2(0.0, eps), halfPx, radiusPx) -
             sdRoundBox(localPx - vec2(0.0, eps), halfPx, radiusPx);
  vec2 grad = vec2(gx, gy);
  float gLen = length(grad);
  vec2 normal = gLen > 1e-4 ? (grad / gLen) : vec2(0.0, -1.0);

  // 整块微弧水滴枕面（斜坡覆盖约 92% 胶囊半高），从外缘到中心形成连续顺滑的曲面折射
  float bevelPx = halfPx.y * 0.92;
  float dIn = clamp(-dist / max(bevelPx, 1.0), 0.0, 1.0);
  float edgeCurve = pow(max(1.0 - dIn, 1e-4), 1.55);
  float domeHeight = sqrt(max(0.0, 1.0 - (1.0 - dIn) * (1.0 - dIn)));
  float pressBoost = clamp(uPress, 0.0, 1.1);

  // 柔和曲面折射 + 极克制微凸放大（边缘呈现水滴质感，中心避免将滚过文字拉扯放大成重影噪点）
  vec2 refrOffset = -normal * ((9.2 + 2.0 * pressBoost) * dpr * edgeCurve);
  vec2 magOffset = vec2(
    -localPx.x * 0.012,
    -localPx.y * 0.036
  ) * domeHeight;
  vec2 samplePx = fragPx + refrOffset + magOffset;

  // 适度柔和轻霜磨砂（2.7–3.1dp 半径，把背后滚过文字柔化为平滑色雾同时保留胶囊玻璃通透度）
  float baseFrostPx = mix(2.70, 3.10, uIsDark) * dpr;
  float frostPx = baseFrostPx * mix(1.0, 0.58, edgeCurve);
  vec3 refrColor = sampleFrostedTight(samplePx, frostPx, safeSize);

  // 细腻光学微色散（集中在偏外弧面，中心保持纯净不泛彩）
  float dispCurve = pow(max(1.0 - dIn, 1e-4), 1.90);
  float dispPx = (1.10 + 0.25 * pressBoost) * dpr * dispCurve;
  if (dispPx > 0.22) {
    vec2 dispVec = -normal * dispPx;
    float rCh = sampleBackdrop(samplePx + dispVec, safeSize).r;
    float bCh = sampleBackdrop(samplePx - dispVec, safeSize).b;
    float dispMix = clamp(dispCurve * 0.40, 0.0, 0.40);
    refrColor.r = mix(refrColor.r, rCh, dispMix);
    refrColor.b = mix(refrColor.b, bCh, dispMix);
  }

  // 类似 iOS Regular 的轻微鲜活度提振（防止玻璃发灰）
  refrColor = adjustVibrancy(refrColor, mix(1.14, 1.10, uIsDark));

  // 纯中性高可读清透磨砂洗（边缘保持晶透折射，中心提升雾度洗色确保浅/深色下图标与文字清晰无重影）
  float centerWeight = smoothstep(0.0, 0.78, dIn);
  vec3 washColor = mix(vec3(0.985, 0.990, 1.0), vec3(0.085, 0.092, 0.110), uIsDark);
  float washAlpha = mix(
    mix(0.46, 0.64, centerWeight), // 浅色：边缘 46% -> 中心 64% 纯白柔雾洗
    mix(0.50, 0.68, centerWeight), // 深色：边缘 50% -> 中心 68% 中性深墨洗
    uIsDark
  );
  vec3 glassRgb = mix(refrColor, washColor, washAlpha);

  // 顶部柔和微曲面受光（模拟厚玻璃上表面漫反射）
  float topSheen = (1.0 - smoothstep(-halfPx.y, halfPx.y * 0.35, localPx.y)) *
                   (1.0 - edgeCurve * 0.35);
  glassRgb += vec3(1.0) * (topSheen * mix(0.09, 0.045, uIsDark));

  // 纯中性菲涅耳对角镜面棱边（严格贴合外框单层一体，无主题染色）
  vec2 normPos = localPx / halfPx;
  float rimOuter = 1.0 - smoothstep(0.0, 1.55 * dpr, abs(dist + 0.75 * dpr));
  float rimSoft = (1.0 - smoothstep(0.0, 4.0 * dpr, abs(dist + 1.35 * dpr))) * 0.30;

  float dirTopLeft = clamp(dot(-normal, normalize(vec2(0.55, 0.84))), 0.0, 1.0);
  float dirBottomRight = clamp(dot(-normal, normalize(vec2(-0.55, -0.84))), 0.0, 1.0);
  float cornerAccent = clamp(abs(normPos.x) * 0.45 + 0.55, 0.55, 1.0);

  float specular = (pow(max(dirTopLeft, 1e-4), 1.6) * 0.95 +
                    pow(max(dirBottomRight, 1e-4), 2.0) * 0.55 +
                    0.18) * cornerAccent;
  float rimStrength = (rimOuter + rimSoft) * specular *
                      (mix(0.84, 0.52, uIsDark) + 0.10 * pressBoost);
  glassRgb = mix(glassRgb, vec3(1.0), clamp(rimStrength, 0.0, 0.92));

  // 极克制底缘厚度内影
  float bottomLip = (1.0 - smoothstep(0.0, 2.0 * dpr, abs(dist + 1.0 * dpr))) *
                    clamp(normal.y, 0.0, 1.0);
  glassRgb *= 1.0 - bottomLip * mix(0.055, 0.04, uIsDark);

  // BackdropFilter 输出完全不透明预乘像素，彻底杜绝 rgb > a 脏边
  fragColor = vec4(clamp(glassRgb, 0.0, 1.0), 1.0);
}

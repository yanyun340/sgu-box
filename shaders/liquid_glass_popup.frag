#version 460 core
#include <flutter/runtime_effect.glsl>

// 液态玻璃拉颈分离弹出菜单着色器（smooth-min SDF 液态融桥 + 菲涅耳棱边高光 + 软投影）
// 参考 MIT 协议开源项目 bilalgursen/liquid-glass (glass-popup) 的液态融桥美学，
// 针对 Flutter Impeller 120Hz 单 Pass 静态局部包围盒绘制优化（单出口、正序 smoothstep、严格预乘 Alpha）。

uniform vec2 uSize;        // 0..1: 局部绘制区域逻辑尺寸 (w, h)
uniform vec4 uAnchorBox;   // 2..5: 锚点卡片 (cx, cy, hx, hy)
uniform vec4 uPanelBox;    // 6..9: 下拉菜单 (cx, cy, hx, hy)
uniform float uAnchorR;    // 10: 锚点卡片圆角
uniform float uPanelR;     // 11: 菜单圆角
uniform float uSmoothK;    // 12: smooth-min 融桥平滑半径（像素，0=分离）
uniform float uPanelAlpha; // 13: 菜单整体显隐进度 (0..1)
uniform float uIsDark;     // 14: 0=浅色, 1=深色
uniform float uBridge;     // 15: 液态粘连张力强度 (0..1)
uniform vec4 uFillColor;   // 16..19: 面板液态玻璃底色 (r, g, b, a)
uniform float uHasAnchor;  // 20: 1=存在真实浮起卡片, 0=无锚点纯独立菜单（杜绝幽灵轮廓）

out vec4 fragColor;

float sdRoundBox(vec2 p, vec2 b, float r) {
  vec2 safeB = max(b, vec2(1.0));
  float safeR = clamp(r, 0.5, min(safeB.x, safeB.y));
  vec2 q = abs(p) - safeB + vec2(safeR);
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - safeR;
}

// 多项式二次 smooth-min：平滑融合两块液态玻璃并拉出柔和细颈，无 C1 尖角
float sminPoly(float a, float b, float k) {
  float safeK = max(k, 0.001);
  float h = clamp(0.5 + 0.5 * (b - a) / safeK, 0.0, 1.0);
  return mix(b, a, h) - safeK * h * (1.0 - h);
}

float combinedSdf(vec2 p) {
  float dP = sdRoundBox(p - uPanelBox.xy, uPanelBox.zw, uPanelR);
  if (uHasAnchor < 0.5) {
    return dP;
  }
  float dA = sdRoundBox(p - uAnchorBox.xy, uAnchorBox.zw, uAnchorR);
  if (uSmoothK > 0.25) {
    return sminPoly(dA, dP, uSmoothK);
  }
  return min(dA, dP);
}

void main() {
  vec2 p = FlutterFragCoord().xy;
  vec4 outColor = vec4(0.0);

  if (uPanelAlpha > 0.004 && uSize.x > 1.0 && uSize.y > 1.0) {
    float dP = sdRoundBox(p - uPanelBox.xy, uPanelBox.zw, uPanelR);
    float dA = uHasAnchor > 0.5
        ? sdRoundBox(p - uAnchorBox.xy, uAnchorBox.zw, uAnchorR)
        : 1000.0;
    float dUnion = combinedSdf(p);

    // 1. 外侧柔和液态投影（落在整体融合轮廓外侧；包围盒外扩 34px 完整承接 8+22=30px 衰减）
    float dShadow = combinedSdf(p - vec2(0.0, 8.0));
    float shadowMask = (1.0 - smoothstep(-2.0, 22.0, dShadow)) *
        smoothstep(-1.0, 2.0, dUnion);
    float shadowA = shadowMask * mix(0.14, 0.42, uIsDark) * uPanelAlpha;
    vec4 shadowLayer = vec4(vec3(0.0), shadowA);

    // 2. 菜单 + 液态细颈本体遮罩：避开锚点卡片内部让清晰原卡片完整透出
    float unionFill = 1.0 - smoothstep(-0.75, 0.75, dUnion);
    float outsideAnchor = uHasAnchor > 0.5 ? smoothstep(-2.0, 1.5, dA) : 1.0;
    float panelFill = 1.0 - smoothstep(-0.75, 0.75, dP);
    float neckMask = uHasAnchor > 0.5
        ? clamp(unionFill * outsideAnchor * (1.0 - panelFill), 0.0, 1.0)
        : 0.0;
    float bodyMask = clamp(max(panelFill, neckMask), 0.0, 1.0) * uPanelAlpha;

    // 3. 精确 SDF 梯度法线，用于菲涅耳棱边高光与顶部水滴反光
    float eps = 1.2;
    float gx = combinedSdf(p + vec2(eps, 0.0)) - combinedSdf(p - vec2(eps, 0.0));
    float gy = combinedSdf(p + vec2(0.0, eps)) - combinedSdf(p - vec2(0.0, eps));
    vec2 rawN = vec2(gx, gy);
    float nLen = length(rawN);
    vec2 nrm = nLen > 1e-4 ? (rawN / nLen) : vec2(0.0, -1.0);

    float up = clamp(-nrm.y, 0.0, 1.0);
    float left = clamp(-nrm.x, 0.0, 1.0);
    float right = clamp(nrm.x, 0.0, 1.0);
    float down = clamp(nrm.y, 0.0, 1.0);

    vec2 pRel = (p - uPanelBox.xy) / max(uPanelBox.zw, vec2(1.0));
    float topCrown = (1.0 - smoothstep(-0.95, 0.25, pRel.y)) *
        (1.0 - smoothstep(0.0, 18.0, -dUnion));
    float neckSheen = neckMask * (0.14 + 0.16 * uBridge);

    // 连续菲涅耳玻璃棱边（覆盖菜单 + 液态细颈 + 粘连期的卡片衔接边）
    float rimBand = 1.0 - smoothstep(0.0, 2.1, abs(dUnion + 0.8));
    float rimDirectional = up * 0.95 + left * 0.62 + right * 0.45 + down * 0.28;
    float rimScope = clamp(
      max(bodyMask, unionFill * uBridge * uHasAnchor * 0.85),
      0.0,
      1.0
    );
    float rimAlpha = rimBand * rimDirectional *
        mix(0.46, 0.34, uIsDark) * rimScope * uPanelAlpha;

    // 4. 严格预乘 SrcOver 合成（底影 -> 玻璃本体 -> 弧面/细颈高光 -> 菲涅耳棱边）
    float baseA = clamp(uFillColor.a * bodyMask, 0.0, 1.0);
    vec3 baseRgb = uFillColor.rgb * baseA;

    vec3 compRgb = baseRgb + shadowLayer.rgb * (1.0 - baseA);
    float compA = baseA + shadowLayer.a * (1.0 - baseA);

    vec3 highlightTint = mix(vec3(1.0), vec3(0.88, 0.94, 1.0), uIsDark);
    float sheenA = clamp(
      (topCrown * mix(0.11, 0.07, uIsDark) * bodyMask) +
          neckSheen * uPanelAlpha +
          rimAlpha,
      0.0,
      0.62
    );
    compRgb = highlightTint * sheenA + compRgb * (1.0 - sheenA);
    compA = sheenA + compA * (1.0 - sheenA);

    float safeA = clamp(compA, 0.0, 1.0);
    outColor = vec4(min(clamp(compRgb, 0.0, 1.0), vec3(safeA)), safeA);
  }

  fragColor = outColor;
}

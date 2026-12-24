#version 460 core
#include <flutter/runtime_effect.glsl>

// Impeller ImageFilter.shader 约定：
// 0..1: 引擎自动注入 backdrop 纹理尺寸（物理像素）
uniform vec2 uSize;
// 2: 圆角半径（物理像素）
uniform float uRadius;
// 3..4: 陀螺仪/重力实时归一化光源方向 [-1, 1]
uniform vec2 uLight;
// 5: 暗色模式标记 (0.0 浅色 / 1.0 深色)
uniform float uDark;
// 6: 透镜折射与高光强度 (0.4 .. 1.4)
uniform float uIntensity;
// 7..8: 指尖触摸归一化坐标 [0, 1]（可超出 [0,1] 表示屏幕邻近触点）
uniform vec2 uTouch;
// 9: 指尖光学交互强度 [0, 1]
uniform float uTouchGlow;
// 10: 玻璃基础透光白/暗染强度 [0, 0.7]
uniform float uTintAlpha;

// 引擎自动绑定 backdrop 快照纹理
uniform sampler2D uTexture;

out vec4 fragColor;

float sdRoundedBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + vec2(r);
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

vec4 sampleBackdrop(vec2 uv) {
  vec2 c = clamp(uv, vec2(0.0015), vec2(0.9985));
#ifdef IMPELLER_TARGET_OPENGLES
  c.y = 1.0 - c.y;
#endif
  return texture(uTexture, c);
}

void main() {
  vec2 safeSize = max(uSize, vec2(1.0));
  vec2 frag = FlutterFragCoord().xy;
  vec2 uv = frag / safeSize;

  vec2 halfSize = safeSize * 0.5;
  float minDim = min(safeSize.x, safeSize.y);
  float r = clamp(uRadius, 1.0, minDim * 0.5);
  vec2 p = frag - halfSize;

  float d = sdRoundedBox(p, halfSize, r);

  // 中心差分求解圆角矩形外法线
  float eps = 1.5;
  vec2 grad = vec2(
    sdRoundedBox(p + vec2(eps, 0.0), halfSize, r) -
        sdRoundedBox(p - vec2(eps, 0.0), halfSize, r),
    sdRoundedBox(p + vec2(0.0, eps), halfSize, r) -
        sdRoundedBox(p - vec2(0.0, eps), halfSize, r)
  );
  float gLen = max(length(grad), 0.0001);
  vec2 n = grad / gLen;

  // iOS 26 弧形玻璃倒角带
  float bevelW = clamp(minDim * 0.28, 12.0, 44.0);
  float edgeT = clamp(1.0 + d / bevelW, 0.0, 1.0);
  float lensCurve = edgeT * edgeT * (3.0 - 2.0 * edgeT);
  float sharpBevel = pow(edgeT, 3.0);

  float k = clamp(uIntensity, 0.2, 1.45);
  vec2 aspect = vec2(safeSize.x / minDim, safeSize.y / minDim);
  vec2 toTouch = (uv - uTouch) * aspect;
  float touchDist2 = dot(toTouch, toTouch);

  // 1. 光学折射弯曲 + 指尖实时液态微凸水滴折射（按住或拖动时背后画面随手指实时涌动）
  vec2 centerZoom = (uv - vec2(0.5)) * (-0.022 * k);
  vec2 refractShift = -n * (lensCurve * 15.5 * k) / safeSize;
  float fingerBulge = exp(-touchDist2 * 4.8) * uTouchGlow;
  vec2 touchShift = -toTouch * (fingerBulge * 0.055 * k);
  vec2 baseUv = uv + centerZoom + refractShift + touchShift;

  // 2. 棱镜色散（弧边 + 指尖液滴边缘均产生细腻 RGB 棱镜色散）
  vec2 dispShift =
      (-n * (sharpBevel * 4.0 * k) / safeSize) + (toTouch * (fingerBulge * 0.010 * k));
  float rCh = sampleBackdrop(baseUv + dispShift).r;
  vec4 gSample = sampleBackdrop(baseUv);
  float bCh = sampleBackdrop(baseUv - dispShift).b;
  vec3 col = vec3(rCh, gSample.g, bCh);

  // 3. 晶透底色提纯 + 立体内倒角微影
  vec3 tintTarget = mix(vec3(0.985, 0.992, 1.0), vec3(0.065, 0.09, 0.135), uDark);
  col = mix(col, tintTarget, clamp(uTintAlpha, 0.0, 0.72));

  float innerShade = smoothstep(0.18, 0.78, edgeT) * (1.0 - smoothstep(0.84, 1.0, edgeT));
  col *= mix(1.0 - innerShade * 0.058 * k, 1.0 + innerShade * 0.04 * k, uDark);

  // 4. 实时光源合成：陀螺仪方向 + 指尖强锁定引导（手指移动时整条棱边高光 1:1 跟随旋转）
  vec2 gyroDir = normalize(uLight + vec2(0.0001, -0.0001));
  vec2 fingerVec = (uTouch - vec2(0.5)) * aspect;
  float fLen = length(fingerVec);
  vec2 fingerDir = fLen > 0.01 ? (fingerVec / fLen) : gyroDir;
  float lockWeight = clamp(uTouchGlow * 0.78, 0.0, 0.82);
  vec2 lightDir = normalize(mix(gyroDir, fingerDir, lockWeight) + vec2(0.0001));

  float ndl = dot(n, lightDir);
  float primaryArc = pow(max(ndl, 0.0), 2.0);
  float counterArc = pow(max(-ndl, 0.0), 2.8) * 0.56;

  float sheenAxis = clamp(dot(p / max(halfSize, vec2(1.0)), lightDir) * 0.5 + 0.5, 0.0, 1.0);
  float topSheen = pow(sheenAxis, 2.1) * mix(0.14, 0.10, uDark) * k;

  float softRim = smoothstep(0.40, 0.98, edgeT);
  float crispRim = smoothstep(0.83, 1.0, edgeT);
  float rimEnergy = (primaryArc + counterArc) * softRim * mix(0.46, 0.36, uDark) * k
                  + (0.28 + 0.88 * primaryArc + 0.45 * counterArc) * crispRim * mix(0.74, 0.60, uDark) * k;

  vec3 specColor = mix(vec3(1.0), vec3(0.84, 0.93, 1.0), sharpBevel * 0.38);
  col += specColor * (topSheen + rimEnergy);

  // 5. 指尖跟手光学焦散与棱镜光环（亮色模式下采用青蓝折射晕+纯白高光核，绝不发白看不清）
  if (uTouchGlow > 0.001) {
    float coreSpot = exp(-touchDist2 * 9.5) * uTouchGlow;
    float haloRing = (exp(-touchDist2 * 3.2) - coreSpot * 0.55) * uTouchGlow;
    float nearRim = exp(-touchDist2 * 2.2) * crispRim * uTouchGlow;

    if (uDark > 0.5) {
      col += vec3(0.72, 0.88, 1.0) * (haloRing * 0.24);
      col += vec3(1.0, 1.0, 1.0) * (coreSpot * 0.34 + nearRim * 0.72);
    } else {
      // 浅色玻璃：外圈冷冰蓝折射着色增强对比，中心纯白高光核 + 近边亮白棱边
      col = mix(col, vec3(0.76, 0.89, 1.0), clamp(haloRing * 0.42, 0.0, 0.38));
      col += vec3(1.0, 1.0, 1.0) * (coreSpot * 0.38 + nearRim * 0.68);
    }
  }

  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}

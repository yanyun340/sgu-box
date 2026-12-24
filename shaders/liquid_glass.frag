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
// 6: 透镜折射与高光强度 (0.4 .. 1.35)
uniform float uIntensity;
// 7..8: 触摸点归一化坐标 [0, 1]
uniform vec2 uTouch;
// 9: 触摸点液态光晕强度 [0, 1]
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

  // 中心差分求解圆角矩形外法线（拐角平滑无锯齿）
  float eps = 1.5;
  vec2 grad = vec2(
    sdRoundedBox(p + vec2(eps, 0.0), halfSize, r) -
        sdRoundedBox(p - vec2(eps, 0.0), halfSize, r),
    sdRoundedBox(p + vec2(0.0, eps), halfSize, r) -
        sdRoundedBox(p - vec2(0.0, eps), halfSize, r)
  );
  float gLen = max(length(grad), 0.0001);
  vec2 n = grad / gLen;

  // iOS 26 弧形玻璃倒角带（外缘向内约 26% 短边，12..42px）
  float bevelW = clamp(minDim * 0.28, 12.0, 42.0);
  float edgeT = clamp(1.0 + d / bevelW, 0.0, 1.0);
  float lensCurve = edgeT * edgeT * (3.0 - 2.0 * edgeT);
  float sharpBevel = pow(edgeT, 3.2);

  // 1. 光学折射弯曲 + 微距凸透镜放大（模拟水滴边缘折射背后文字与色块）
  float k = clamp(uIntensity, 0.2, 1.4);
  vec2 centerZoom = (uv - vec2(0.5)) * (-0.022 * k);
  vec2 refractShift = -n * (lensCurve * 15.0 * k) / safeSize;
  vec2 baseUv = uv + centerZoom + refractShift;

  // 2. 棱镜色散（高曲率边缘将 R/G/B 通道沿法线微分离，呈现真实水晶折射边）
  vec2 dispShift = -n * (sharpBevel * 3.8 * k) / safeSize;
  float rCh = sampleBackdrop(baseUv + dispShift).r;
  vec4 gSample = sampleBackdrop(baseUv);
  float bCh = sampleBackdrop(baseUv - dispShift).b;
  vec3 col = vec3(rCh, gSample.g, bCh);

  // 3. 适度晶透提纯：浅色轻盈洁净，深色深邃通透
  vec3 tintTarget = mix(vec3(0.985, 0.992, 1.0), vec3(0.07, 0.095, 0.14), uDark);
  float tintMix = clamp(uTintAlpha, 0.0, 0.72);
  col = mix(col, tintTarget, tintMix);

  // 轻度边缘内阴影（让亮色背景下的玻璃体拥有真实厚度与立体边界）
  float innerShade = smoothstep(0.18, 0.78, edgeT) * (1.0 - smoothstep(0.84, 1.0, edgeT));
  col *= mix(1.0 - innerShade * 0.055 * k, 1.0 + innerShade * 0.04 * k, uDark);

  // 4. 实时陀螺仪方向性菲涅尔镜面高光（主受光弧 + 对侧全内反射副弧）
  vec2 lightDir = normalize(uLight + vec2(0.0001, -0.0001));
  float ndl = dot(n, lightDir);
  float primaryArc = pow(max(ndl, 0.0), 2.1);
  float counterArc = pow(max(-ndl, 0.0), 2.8) * 0.56;

  // 表面顶层斜向流光光泽
  float sheenAxis = clamp(dot(p / max(halfSize, vec2(1.0)), lightDir) * 0.5 + 0.5, 0.0, 1.0);
  float topSheen = pow(sheenAxis, 2.2) * mix(0.14, 0.09, uDark) * k;

  // 边缘锐利菲涅尔高光线 + 宽柔光折射晕
  float softRim = smoothstep(0.42, 0.98, edgeT);
  float crispRim = smoothstep(0.84, 1.0, edgeT);

  float rimEnergy = (primaryArc + counterArc) * softRim * mix(0.46, 0.34, uDark) * k
                  + (0.28 + 0.85 * primaryArc + 0.45 * counterArc) * crispRim * mix(0.72, 0.56, uDark) * k;

  // 微妙水晶冷暖棱镜光晕
  vec3 specColor = mix(
    vec3(1.0, 1.0, 1.0),
    vec3(0.86, 0.94, 1.0),
    sharpBevel * 0.35
  );
  col += specColor * (topSheen + rimEnergy);

  // 5. 指尖触控液态光晕（按压/滑动时从手指落点向玻璃内部与近侧棱边绽放光学辉光）
  if (uTouchGlow > 0.001) {
    vec2 aspect = vec2(safeSize.x / minDim, safeSize.y / minDim);
    vec2 diff = (uv - uTouch) * aspect;
    float dist2 = dot(diff, diff);
    float spot = exp(-dist2 * 6.5) * uTouchGlow;
    float rimBoost = exp(-dist2 * 3.0) * crispRim * uTouchGlow;
    col += vec3(1.0, 0.99, 1.0) * (spot * mix(0.28, 0.22, uDark) + rimBoost * 0.55);
  }

  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}

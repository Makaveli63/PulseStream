// SPDX-License-Identifier: AGPL-3.0-only
//
// "Super résolution" for the Remote Play stream on phones, in the spirit of
// AMD FidelityFX Super Resolution 1 (like the PC path):
//  1. upscale: the stream's own pixels are recovered from the input (the
//     engine's bilinear scaling goes exactly through them at their centres)
//     and rebuilt with a 4x4 Catmull-Rom kernel clamped to the 2x2
//     neighbourhood (sharp edges, no ringing: the EASU idea);
//  2. sharpen: contrast-adaptive (RCAS-like), less where contrast is high.
// When the picture is shown smaller than the stream, only step 2 runs.

#version 460 core
#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;        // set by the engine: size of the input (screen px)
uniform float uSharpness;  // 0..1
uniform vec2 uSrc;         // stream resolution (e.g. 1920x1080), 0 = unknown
uniform float uDeband;     // 1 = anti-banding + dithering
uniform sampler2D uInput;  // set by the engine: the rendered video

out vec4 fragColor;

vec3 tap(vec2 uv) {
  return texture(uInput, uv).rgb;
}

// a stream pixel (integer coordinates) read at its centre
vec3 src(vec2 p) {
  p = clamp(p, vec2(0.0), uSrc - 1.0);
  return tap((p + 0.5) / uSrc);
}

// interleaved gradient noise: blue-noise-like, no texture needed
float ign(vec2 p) {
  return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

// Anti-banding (like mpv / PXPlay): 4 points 10-20 px away at a random
// angle; where all are within a few levels (a smooth gradient the encoder
// turned into steps) their average is used. Then dithering, so the 8-bit
// output shows no steps either.
vec3 finish(vec3 col, vec2 uv, vec2 frag) {
  if (uDeband < 0.5) return col;
  float a = ign(frag) * 6.2831853;
  float r = 10.0 + 10.0 * ign(frag.yx + 17.0);
  vec2 d = vec2(cos(a), sin(a)) * r / uSize;
  vec2 e = vec2(-d.y, d.x);
  vec3 s1 = tap(uv + d), s2 = tap(uv - d), s3 = tap(uv + e), s4 = tap(uv - e);
  vec3 m = max(max(abs(s1 - col), abs(s2 - col)), max(abs(s3 - col), abs(s4 - col)));
  if (max(max(m.r, m.g), m.b) < 3.0 / 255.0) col = (s1 + s2 + s3 + s4) * 0.25;
  return col + (ign(frag + 0.5) - 0.5) / 255.0;
}

float cr(float x) {
  x = abs(x);
  return x < 1.0 ? (1.5 * x - 2.5) * x * x + 1.0
                 : (x < 2.0 ? ((-0.5 * x + 2.5) * x - 4.0) * x + 2.0 : 0.0);
}

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  float k = clamp(uSharpness, 0.0, 1.0);

  if (uSrc.x > 0.0 && uSize.x > uSrc.x * 1.05) {
    // ---- upscale (EASU-like) + sharpening in one pass
    vec2 pos = uv * uSrc - 0.5;
    vec2 b = floor(pos);
    vec2 f = pos - b;
    vec3 acc = vec3(0.0);
    float ws = 0.0;
    vec3 n00 = src(b), n10 = src(b + vec2(1.0, 0.0));
    vec3 n01 = src(b + vec2(0.0, 1.0)), n11 = src(b + vec2(1.0, 1.0));
    for (int y = -1; y <= 2; y++) {
      for (int x = -1; x <= 2; x++) {
        vec2 o = vec2(float(x), float(y));
        vec3 c = (x == 0 && y == 0) ? n00
               : (x == 1 && y == 0) ? n10
               : (x == 0 && y == 1) ? n01
               : (x == 1 && y == 1) ? n11
               : src(b + o);
        float w = cr(o.x - f.x) * cr(o.y - f.y);
        acc += c * w;
        ws += w;
      }
    }
    vec3 mn = min(min(n00, n10), min(n01, n11));
    vec3 mx = max(max(n00, n10), max(n01, n11));
    vec3 col = clamp(acc / ws, mn, mx);
    // sharpen against the local mean, scaled down where contrast is high
    vec3 mean = (n00 + n10 + n01 + n11) * 0.25;
    vec3 amp = sqrt(clamp(min(mn, 1.0 - mx) / max(mx, vec3(1e-4)), 0.0, 1.0));
    col = clamp(col + (col - mean) * amp * (0.6 * k), mn, mx);
    fragColor = vec4(clamp(finish(col, uv, FlutterFragCoord().xy), 0.0, 1.0), 1.0);
    return;
  }

  // ---- contrast-adaptive sharpening only (RCAS-like, at screen size)
  vec2 px = 1.0 / uSize;
  //   a
  // b c d
  //   e
  vec3 a = tap(uv + vec2(0.0, -px.y));
  vec3 bb = tap(uv + vec2(-px.x, 0.0));
  vec3 c = tap(uv);
  vec3 d = tap(uv + vec2(px.x, 0.0));
  vec3 e = tap(uv + vec2(0.0, px.y));

  vec3 mn = min(min(min(a, bb), min(d, e)), c);
  vec3 mx = max(max(max(a, bb), max(d, e)), c);
  vec3 amp = clamp(min(mn, 2.0 - mx) / max(mx, vec3(1e-4)), 0.0, 1.0);
  amp = sqrt(amp);

  float peak = -1.0 / mix(8.0, 5.0, k);
  vec3 w = amp * peak;
  vec3 rcp = 1.0 / (1.0 + 4.0 * w);
  vec3 col = k < 0.001 ? c : ((a + bb + d + e) * w + c) * rcp;

  fragColor = vec4(clamp(finish(col, uv, FlutterFragCoord().xy), 0.0, 1.0), 1.0);
}

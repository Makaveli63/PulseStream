// SPDX-License-Identifier: AGPL-3.0-only
//
// "Super résolution" for the Remote Play stream: contrast-adaptive sharpening
// (in the spirit of AMD FidelityFX CAS / the RCAS pass of FSR 1) applied to
// the video once it has been upscaled to the screen resolution. It restores
// the edges and fine detail that video compression and scaling soften,
// without the halos of a plain unsharp mask.

#version 460 core
#include <flutter/runtime_effect.glsl>

precision mediump float;

uniform vec2 uSize;        // set by the engine: size of the input
uniform float uSharpness;  // 0..1
uniform sampler2D uInput;  // set by the engine: the rendered video

out vec4 fragColor;

vec3 tap(vec2 uv) {
  return texture(uInput, uv).rgb;
}

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  // Note: no y-flip on OpenGL ES; recent engines already normalise the
  // orientation of filter inputs (verified on Impeller GLES).
  vec2 px = 1.0 / uSize;

  //   a
  // b c d
  //   e
  vec3 a = tap(uv + vec2(0.0, -px.y));
  vec3 b = tap(uv + vec2(-px.x, 0.0));
  vec3 c = tap(uv);
  vec3 d = tap(uv + vec2(px.x, 0.0));
  vec3 e = tap(uv + vec2(0.0, px.y));

  vec3 mn = min(min(min(a, b), min(d, e)), c);
  vec3 mx = max(max(max(a, b), max(d, e)), c);

  // Amount of sharpening allowed per pixel: less where contrast is already high.
  vec3 amp = clamp(min(mn, 2.0 - mx) / max(mx, vec3(1e-4)), 0.0, 1.0);
  amp = sqrt(amp);

  float peak = -1.0 / mix(8.0, 5.0, clamp(uSharpness, 0.0, 1.0));
  vec3 w = amp * peak;
  vec3 rcp = 1.0 / (1.0 + 4.0 * w);
  vec3 col = ((a + b + d + e) * w + c) * rcp;

  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}

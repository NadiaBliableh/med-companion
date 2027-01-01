// Travelling light of the login heart and of the opening.
// One picture (uMaps, 720x480, opaque) carries three maps:
//   r = when the light reaches this pixel (arrival time * 250/255)
//   g = how strongly this pixel lights (outline and vessels of the heart)
//   b = brightness of the heart picture here
// uMode 0: the light itself, in uColor (premultiplied).
// uMode 1: opening only, how much of the picture is already "born" (alpha mask).
#version 460 core

#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;     // size of the drawn rectangle, in local units
uniform float uP;       // light phase: it is at arrival time uP now
uniform float uMode;    // 0 light, 1 birth mask
uniform float uBright;  // brightness of the beat (1 = none)
uniform float uFade;    // opening skipped: 0 -> 1 shows the whole picture, hides the light
uniform vec3 uColor;    // light colour, 0..1

uniform sampler2D uMaps;

out vec4 fragColor;

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  vec3 m = texture(uMaps, uv).rgb;
  float arrival = m.r * 1.02;  // 255 / 250
  float gain = m.g;
  float dt = uP - arrival;

  if (uMode > 0.5) {
    float whole = clamp((uP - 0.85) / 0.35, 0.0, 1.0);
    float z = clamp(dt / 0.06, 0.0, 1.0);
    float born = z * z * (3.0 - 2.0 * z) * min(1.0, gain * 1.6);
    fragColor = vec4(max(max(whole, born), uFade));
    return;
  }

  float v = 0.0;
  float w = 0.0;
  if (dt > -0.035) {
    float k = 1.0;
    if (dt < 0.0) {
      float x = 1.0 + dt / 0.035;
      k = x * x * (3.0 - 2.0 * x);
    }
    v = dt < 0.07 ? k : exp(-(dt - 0.07) / 0.085);
    float d = max(dt, 0.0) / 0.03;
    w = k * exp(-d * d);
  }
  v *= gain;
  w *= gain;

  float l = min(1.0, m.b * (1.05 + 0.25 * w));
  // a dark colour keeps its own hue in the highlights instead of washing out to white
  float dark = max(uColor.r, max(uColor.g, uColor.b)) < 0.9216 ? 0.4 : 1.0;
  float h = max(0.0, (l - 0.8) / 0.2) * (0.35 + 0.5 * w) * dark;
  float e = min(1.0, l / 0.8);
  vec3 rgb = min(e * (uColor + (1.0 - uColor) * h) * uBright, 1.0);
  float a = min(1.0, v * 1.15) * (1.0 - uFade);
  fragColor = vec4(rgb * a, a);
}

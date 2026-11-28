#include <flutter/runtime_effect.glsl>
uniform vec2 extent;
uniform vec2 pixels;
uniform float top;
uniform sampler2D source;
out vec4 fragColor;

void main() {
  vec2 point = FlutterFragCoord().xy;
  float distance = top > 0.5 ? extent.y - point.y : point.y;
  float t = clamp(distance / extent.y, 0.0, 1.0);
  float pixelScale = pixels.x / extent.x;
  float depth = distance * pixelScale / pixels.y;
  vec2 uv = vec2(point.x / extent.x, top > 0.5 ? depth : 1.0 - depth);
  vec2 radius = (0.4 + 17.0 * smoothstep(0.0, 1.0, t)) * pixelScale / pixels;
  vec4 color = vec4(0.0);
  float weight = 0.0;
  for (int y = -2; y <= 2; ++y) {
    for (int x = -2; x <= 2; ++x) {
      vec2 offset = vec2(float(x), float(y));
      float w = exp(-0.7 * dot(offset, offset));
      color += texture(source, clamp(uv + radius * offset, vec2(0.0), vec2(1.0))) * w;
      weight += w;
    }
  }
  float opacity = top > 0.5 ? mix(1.0, 0.80, t) : 1.0 - smoothstep(0.0, 1.0, t);
  fragColor = color / weight * opacity;
}

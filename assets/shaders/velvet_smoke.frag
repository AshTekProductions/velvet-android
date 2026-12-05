#version 460 core
// Velvet ambient crimson smoke. Cheap value-noise fbm (4 octaves) so it
// stays well inside the frame budget on an Adreno 620. Rendered only while
// the app is visible and motion is allowed; otherwise drawn once (static).

#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uTime;
uniform float uStrength;  // 0..1 overall smoke opacity
uniform float uEnergy;    // 0..1 extra glow (e.g. active session level)

out vec4 fragColor;

float hash(vec2 p) {
    p = fract(p * vec2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

float noise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    float a = hash(i);
    float b = hash(i + vec2(1.0, 0.0));
    float c = hash(i + vec2(0.0, 1.0));
    float d = hash(i + vec2(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
    float v = 0.0;
    float amp = 0.5;
    for (int i = 0; i < 4; i++) {
        v += amp * noise(p);
        p = p * 2.03 + vec2(1.7, 9.2);
        amp *= 0.5;
    }
    return v;
}

void main() {
    vec2 frag = FlutterFragCoord().xy;
    vec2 uv = frag / uSize;
    vec2 p = vec2(uv.x * (uSize.x / uSize.y), uv.y) * 3.0;
    float t = uTime * 0.035;

    // Domain warping gives the drifting, wispy look.
    vec2 q = vec2(fbm(p + vec2(0.0, t)), fbm(p + vec2(5.2, -t * 0.8)));
    float smoke = fbm(p + 2.2 * q + vec2(t * 0.6, t * 0.3));
    smoke = smoothstep(0.42, 0.95, smoke);

    // Concentrate smoke toward the edges and lower half, keep centre text clear.
    float edge = smoothstep(0.15, 0.75, abs(uv.x - 0.5) * 2.0);
    float lower = smoothstep(0.35, 1.0, uv.y);
    float mask = clamp(edge * 0.75 + lower * 0.55, 0.0, 1.0);

    vec3 crimson = vec3(0.58, 0.05, 0.17);
    vec3 ember = vec3(0.95, 0.18, 0.30);
    vec3 colour = mix(crimson, ember, smoke * (0.35 + 0.65 * uEnergy));

    float alpha = smoke * mask * uStrength * (0.55 + 0.45 * uEnergy);
    fragColor = vec4(colour * alpha, alpha);
}

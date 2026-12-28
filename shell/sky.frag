#version 440
// The sky at each prayer's time. scene: 0 Fajr, 1 morning, 2 Dhuhr, 3 Asr, 4 Maghrib, 5 Isha
// Build: /usr/lib/qt6/bin/qsb --qt6 -o sky.frag.qsb sky.frag
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float time;       // seconds
    float progress;   // how much of the prayer's time has passed, 0..1
    float scene;
    float moon;       // moon age, 0..1 (0 new, 0.5 full)
    float horizon;    // 0 top .. 1 bottom
    vec2 size;        // pixels
    vec4 ground;      // the wallpaper's dark colour; the sky settles into it
};

float hash(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float noise(vec2 p) {
    vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}
float fbm(vec2 p) {
    float a = 0.5, s = 0.0;
    for (int i = 0; i < 4; i++) { s += a * noise(p); p = mat2(1.6, 1.2, -1.2, 1.6) * p + 3.1; a *= 0.5; }
    return s;
}
float stars(vec2 px, float cell, float amount) {
    vec2 g = floor(px / cell), f = fract(px / cell) - 0.5;
    float h = hash(g);
    if (h > amount) return 0.0;
    vec2 o = (vec2(hash(g + 7.1), hash(g + 3.7)) - 0.5) * 0.7;
    float mag = 0.35 + 0.65 * hash(g + 11.3);
    float tw = 0.72 + 0.28 * sin(time * (0.6 + 1.8 * hash(g + 1.9)) + 40.0 * h);
    return mag * mag * tw * smoothstep(1.5 * mag, 0.0, length(f - o) * cell - 0.35);
}
float ridge(float x, float seed, float rough) { return noise(vec2(x * rough + seed, seed)) * 0.7 + noise(vec2(x * rough * 2.3 + seed, seed + 4.0)) * 0.3; }

void main() {
    vec2 uv = qt_TexCoord0, px = uv * size;
    float asp = size.x / size.y;
    float unit = size.y;
    vec2 q = vec2((uv.x - 0.5) * asp, uv.y);          // height = 1, x centred
    float up = clamp((horizon - uv.y) / horizon, 0.0, 1.0);   // 0 at the horizon, 1 at the top
    float low = exp(-up * 3.2);
    int s = int(scene + 0.5);
    // the sun and moon stay in the gap between the name and the countdown
    float sx = mix(-0.20, 0.20, progress) * min(asp, 1.8);
    vec3 col = vec3(0.0), land = ground.rgb;
    float landLight = 0.0;

    if (s == 0) {                 // Fajr: the first light spreads sideways along the horizon while the stars go out
        float d = 0.35 + 0.65 * progress;
        col = mix(vec3(0.20, 0.27, 0.42), vec3(0.035, 0.06, 0.16), pow(up, 0.6));
        float spread = mix(0.35, 1.5, d);
        float band = exp(-up * mix(6.0, 3.2, d)) * exp(-pow(q.x / spread, 2.0));
        band *= 0.90 + 0.10 * noise(vec2(q.x * 3.0 - time * 0.05, uv.y * 14.0));
        col += band * mix(vec3(0.62, 0.44, 0.42), vec3(1.05, 0.60, 0.38), d) * 1.05;
        float wisps = smoothstep(0.50, 0.80, fbm(vec2(q.x * 1.6 - time * 0.010, uv.y * 11.0)));
        col += wisps * low * vec3(0.36, 0.20, 0.20) * d * 0.5;
        col += stars(px, 26.0, 0.30) * (1.0 - 0.80 * d) * smoothstep(0.15, 0.75, up) * 1.1;
        landLight = 0.05;
    } else if (s == 1) {          // morning: the sun climbs away from the horizon
        col = mix(vec3(0.42, 0.50, 0.58), vec3(0.08, 0.23, 0.42), pow(up, 0.55));
        vec2 sun = vec2(sx, horizon * mix(0.80, 0.34, progress));
        float r = length(q - sun);
        col += vec3(1.0, 0.74, 0.42) * (0.38 * exp(-r * 5.0) + 0.16 * exp(-r * 1.8));
        col += vec3(1.0, 0.92, 0.75) * smoothstep(0.044, 0.038, r) * 0.65;
        float cl = smoothstep(0.52, 0.86, fbm(vec2(q.x * 1.5 - time * 0.012, uv.y * 7.0)));
        col = mix(col, vec3(0.86, 0.80, 0.74), cl * 0.22 * smoothstep(0.0, 0.3, up));
        landLight = 0.16;
    } else if (s == 2) {          // Dhuhr: the sun has just passed its highest point; clouds cross slowly
        col = mix(vec3(0.34, 0.54, 0.68), vec3(0.06, 0.26, 0.48), pow(up, 0.5));
        vec2 sun = vec2(sx, horizon * mix(0.10, 0.42, progress * progress));
        vec2 v = q - sun; float r = length(v), a = atan(v.y, v.x);
        float rays = 0.5 + 0.5 * noise(vec2(a * 5.0, time * 0.10)) * noise(vec2(a * 11.0 + 9.0, time * 0.07));
        col += vec3(0.86, 0.92, 0.95) * (0.34 * exp(-r * 6.0) + 0.24 * exp(-r * 2.0) * rays);
        col += smoothstep(0.040, 0.034, r) * 0.55;
        vec2 cp = vec2(q.x * 1.5 - time * 0.020, uv.y * 4.6);
        float n = fbm(cp + 0.35 * fbm(cp * 1.7 + time * 0.012)), cl = smoothstep(0.50, 0.82, n);
        float shade = clamp((n - fbm(cp + vec2(0.05, -0.16))) * 3.0 + 0.6, 0.0, 1.0);
        col = mix(col, mix(vec3(0.38, 0.52, 0.64), vec3(0.88, 0.93, 0.96), shade), cl * 0.42);
        landLight = 0.20;
    } else if (s == 3) {          // Asr: low amber sun, dust in the light, shadows growing longer
        col = mix(vec3(0.62, 0.45, 0.30), vec3(0.11, 0.21, 0.34), pow(up, 0.55));
        vec2 sun = vec2(sx, horizon * mix(0.45, 0.88, progress));
        vec2 v = q - sun; float r = length(v), a = atan(v.y, v.x);
        float rays = noise(vec2(a * 4.0, time * 0.05)) * noise(vec2(a * 9.0 + 5.0, time * 0.04));
        col += vec3(1.0, 0.62, 0.26) * (0.42 * exp(-r * 4.6) + 0.30 * exp(-r * 1.7) * (0.35 + rays));
        col += vec3(1.0, 0.86, 0.60) * smoothstep(0.050, 0.043, r) * 0.65;
        for (int i = 0; i < 3; i++) {
            float k = float(i), cell = 58.0 + 26.0 * k;
            vec2 m = px + vec2(-time * (5.0 + 3.0 * k), time * (2.0 + k) + 9.0 * sin(time * 0.25 + px.x * 0.006 + k));
            vec2 g = floor(m / cell), f = fract(m / cell) - 0.5, o = (vec2(hash(g + k), hash(g + 9.0 + k)) - 0.5) * 0.7;
            float dd = length(f - o) * cell, sz = 0.8 + 1.6 * hash(g + 5.0);
            col += vec3(1.0, 0.76, 0.44) * smoothstep(sz + 0.9, 0.0, dd) * exp(-r * 1.9) * (0.45 + 0.35 * sin(time * 0.8 + 30.0 * hash(g))) * 0.8;
        }
        landLight = mix(0.26, 0.12, progress);
    } else if (s == 4) {          // Maghrib: the sun slips under the sea and the red fades
        float dusk = progress;
        col = mix(mix(vec3(0.72, 0.31, 0.17), vec3(0.40, 0.17, 0.20), dusk), mix(vec3(0.13, 0.12, 0.25), vec3(0.04, 0.05, 0.14), dusk), pow(up, 0.50));
        vec2 sun = vec2(0.0, horizon + mix(-0.012, 0.16, min(1.0, dusk * 2.2)));
        float r = length(q - sun);
        col += vec3(1.0, 0.45, 0.18) * exp(-r * 3.6) * mix(0.55, 0.14, dusk);
        col += vec3(1.0, 0.66, 0.36) * smoothstep(0.076, 0.070, r) * 0.60;
        float cl = smoothstep(0.50, 0.82, fbm(vec2(q.x * 1.1 - time * 0.010, uv.y * 9.0)));
        col = mix(col, mix(vec3(0.92, 0.42, 0.28), vec3(0.34, 0.18, 0.28), dusk), cl * 0.34 * smoothstep(0.02, 0.25, up));
        col += stars(px, 34.0, 0.22) * smoothstep(0.35, 0.95, dusk) * smoothstep(0.3, 0.9, up);
    } else {                      // Isha: night, with tonight's real moon
        col = mix(vec3(0.075, 0.115, 0.23), vec3(0.018, 0.032, 0.095), pow(up, 0.6));
        vec2 turn = px + vec2(-time * 0.9, time * 0.10);
        float way = exp(-pow((q.x * 0.55 + (uv.y - 0.16) * 1.0) / 0.17, 2.0)) * fbm(q * 4.0 + 2.0);
        col += way * vec3(0.17, 0.20, 0.32) * 0.9;
        col += (stars(turn, 22.0, 0.34) + stars(turn + 311.0, 47.0, 0.30) * 1.2) * vec3(0.86, 0.92, 1.0) * smoothstep(0.0, 0.35, up) * (0.75 + way);
        vec2 mp = vec2(sx, horizon * mix(0.42, 0.30, sin(progress * 3.14159)));
        vec2 v = (q - mp) / 0.052; float r = length(v);
        float glow = 0.5 - 0.5 * cos(moon * 6.28318);
        col += vec3(0.52, 0.62, 0.85) * exp(-max(r - 1.0, 0.0) * 0.36) * 0.26 * (0.25 + glow);
        if (r < 1.06) {
            float z = sqrt(max(0.0, 1.0 - r * r)), ph = moon * 6.28318;
            float lit = smoothstep(-0.06, 0.16, dot(vec3(v.x, -v.y, z), vec3(sin(ph), 0.0, -cos(ph))));
            vec3 face = vec3(0.88, 0.90, 0.92) * (0.80 + 0.28 * fbm(v * 2.2 + 5.0) - 0.22 * smoothstep(0.45, 0.70, fbm(v * 1.5 + 1.0)));
            col = mix(col, mix(vec3(0.045, 0.06, 0.12), face * 0.88, lit), smoothstep(1.05, 0.97, r));
        }
        float w = floor(time / 13.0), t = fract(time / 13.0) * 13.0;   // now and then, a falling star
        if (t < 0.9) {
            vec2 a0 = vec2(mix(-0.55, 0.35, hash(vec2(w, 2.0))) * asp, mix(0.03, 0.16, hash(vec2(w, 5.0)))), dir = normalize(vec2(1.0, 0.34));
            vec2 rel = q - (a0 + dir * t * 0.55); float along = dot(rel, dir), off = abs(rel.x * dir.y - rel.y * dir.x);
            col += vec3(0.85, 0.92, 1.0) * smoothstep(0.0022, 0.0, off) * smoothstep(-0.16, 0.0, along) * step(along, 0.0) * sin(t / 0.9 * 3.14159) * 0.8;
        }
        landLight = 0.02;
    }

    // ---- below the horizon ----
    if (s == 4) {
        float dep = max(0.0, uv.y - horizon) / (1.0 - horizon);
        vec3 sea = mix(vec3(0.24, 0.13, 0.16) * mix(1.0, 0.55, progress), land, smoothstep(0.0, 0.50, dep));
        float z = 1.0 / (dep * 5.0 + 0.10);
        float wv = noise(vec2(q.x * 7.0 * z * 0.35 + time * 0.12, z * 9.0 + time * 0.55)) * 0.6 + noise(vec2(q.x * 19.0 * z * 0.35 - time * 0.2, z * 21.0 - time * 0.8)) * 0.4;
        float path = exp(-pow(q.x / (0.07 + dep * 0.45), 2.0)) * smoothstep(0.50, 0.78, wv) * exp(-dep * 4.5);
        sea += vec3(1.0, 0.52, 0.26) * path * mix(0.95, 0.16, progress);
        col = mix(col, sea, smoothstep(-0.001, 0.002, uv.y - horizon));
    } else {
        // three dune ridges, nearer ones darker; the lit side faces the sun
        for (int i = 0; i < 3; i++) {
            float k = float(i), y = horizon + 0.030 + k * 0.052 - ridge(q.x, 3.0 + k * 9.0, 1.5 + 0.5 * k) * (0.075 + 0.02 * k);
            float slope = (ridge(q.x + 0.02, 3.0 + k * 9.0, 1.5 + 0.5 * k) - ridge(q.x - 0.02, 3.0 + k * 9.0, 1.5 + 0.5 * k)) * clamp((sx - q.x) * 5.0, -1.0, 1.0);
            float face = clamp(0.5 - slope * 7.0, 0.0, 1.0);
            float fall = s == 3 ? mix(7.0, 16.0, progress) : 8.0;      // Asr: shade climbs the dunes
            vec3 lit = mix(land, col * 0.55 + vec3(0.9, 0.7, 0.5) * landLight * 0.35, landLight * 2.6 * face * exp(-(uv.y - y) * fall) + 0.10 * (1.0 - k * 0.3));
            col = mix(col, lit, smoothstep(-0.0015, 0.0015, uv.y - y) * 0.96);
        }
        col = mix(col, land, smoothstep(horizon + 0.06, horizon + 0.26, uv.y));
    }

    // quiet the corners where the name and the countdown sit
    float side = smoothstep(0.14, 0.40, abs(uv.x - 0.5));
    col *= 1.0 - 0.26 * side * smoothstep(0.0, 0.3, up);
    col += (hash(px + fract(time)) - 0.5) / 255.0 * 1.5;       // no banding
    float al = mix(0.96, 0.88, smoothstep(horizon, 1.0, uv.y)) * qt_Opacity;
    fragColor = vec4(clamp(col, 0.0, 1.0) * al, al);
}

#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float2 size;
    float2 parallax;
    float time;
    float seed;          // 0 for a scene's first version, then one for each arrangement
    float4 a, b, c, d;   // shadow, body, light, accent
};

struct Varying { float4 position [[position]]; };

vertex Varying sceneVertex(uint id [[vertex_id]]) {
    float2 p = float2((id << 1) & 2, id & 2);
    return { float4(p * 2 - 1, 0, 1) };
}

static float hash(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

/// -1...1, the same every time for one arrangement. Always 0 in the first.
static float dice(constant Uniforms &u, float n) { return u.seed == 0 ? 0 : hash(float2(u.seed * 3.17 + 0.6, n * 5.3 + 1.9)) * 2 - 1; }

static float2x2 turn(float a) { return float2x2(cos(a), sin(a), -sin(a), cos(a)); }

// Overlapping polished blades. Each has its own depth, so parallax separates them.
static float3 fins(float2 uv, constant Uniforms &u, float px) {
    float t = u.time;
    float2 p = turn(-0.52 + 0.55 * dice(u, 1)) * uv;
    float3 col = mix(u.a.rgb, u.b.rgb, 0.25 + 0.3 * uv.y);
    const int count = 11;
    for (int i = 0; i < count; i++) {
        float f = float(i) / float(count - 1);
        float2 q = p + u.parallax * mix(0.015, 0.11, f);
        float phase = float(i) * (2.17 + 0.5 * dice(u, 2));
        float w = 1.7 + 0.35 * sin(phase * 1.3);
        float s1 = q.x * w + phase + t * 0.09;
        float s2 = q.x * 3.7 - phase * 0.7 + t * 0.06;
        float edge = mix(0.92, -0.98, f) + 0.19 * sin(s1) + 0.045 * sin(s2);
        float slope = 0.19 * w * cos(s1) + 0.045 * 3.7 * cos(s2);
        float d = (edge - q.y) / sqrt(1 + slope * slope);

        // Contact shadow this blade throws on whatever is behind it.
        col *= 1 - 0.72 * exp(-max(-d, 0.0) * 13) * step(d, 0.0);

        float facing = 0.5 + 0.5 * sin(s1 + 0.9);
        facing = facing * facing * (3 - 2 * facing);
        float roll = exp(-max(d, 0.0) * mix(3.2, 7.5, facing));
        float3 body = mix(u.a.rgb, u.b.rgb, saturate(roll * 0.75 + facing * 0.38));
        body = mix(body, u.c.rgb, pow(facing, 1.6) * roll * 0.92);
        // Second, softer reflection further down the face.
        float bounce = exp(-pow((d - 0.21 - 0.05 * sin(s2)) * 8.5, 2.0));
        body += u.b.rgb * bounce * 0.34 * (1 - facing);
        // Bevel: a hairline of light, then a hairline of shade.
        body += u.d.rgb * exp(-pow((d - 0.0018) * 850, 2.0)) * (0.04 + 0.3 * facing);
        body *= 1 - 0.14 * exp(-pow((d - 0.008) * 260, 2.0));
        col = mix(col, body, smoothstep(-px, px, d));
    }
    return col;
}

static float silkHeight(float2 p, float t) {
    for (int k = 1; k < 5; k++) {
        float n = float(k);
        p.x += 0.52 / n * sin(n * 1.55 * p.y + t * 0.10 + 0.6 * n);
        p.y += 0.44 / n * cos(n * 1.35 * p.x - t * 0.08 + 1.3 * n);
    }
    return 0.5 * sin(p.x * 2.3 + p.y * 1.1) + 0.22 * sin(p.x * 5.1 - p.y * 2.2);
}

// Dark fabric with thin-film colour where the folds catch light.
static float3 silk(float2 uv, constant Uniforms &u) {
    float t = u.time;
    float2 p = turn(0.5 + dice(u, 1)) * uv * 1.25 + u.parallax * 0.06 + float2(3.1, 0.4) + 3 * float2(dice(u, 2), dice(u, 3));
    const float e = 0.0025;
    float h = silkHeight(p, t);
    float2 g = float2(silkHeight(p + float2(e, 0), t) - h, silkHeight(p + float2(0, e), t) - h) / e;
    float3 n = normalize(float3(-g * 0.42, 1));
    float3 light = normalize(float3(-0.45 + u.parallax.x * 0.5, 0.65, 0.62));
    float3 half_ = normalize(light + float3(0, 0, 1));
    float diffuse = saturate(dot(n, light));
    float sheen = pow(saturate(dot(n, half_)), 26);
    float broad = pow(saturate(dot(n, half_)), 5);
    float rim = pow(1 - n.z, 1.6);
    float3 film = 0.5 + 0.5 * cos(6.2832 * (rim * 1.5 + h * 0.35 + float3(0.02, 0.34, 0.64)));
    float3 col = u.a.rgb + u.b.rgb * (diffuse * 0.38 + broad * 0.3);
    col += u.c.rgb * sheen * 0.85;
    col += film * u.d.rgb * rim * broad * 1.7 * u.d.a;
    return col * (0.42 + 0.58 * smoothstep(-0.95, 0.75, h));
}

static float ridge(float x, float i) {
    float s = i * 7.31;
    return 0.10 * sin(x * 1.3 + s) + 0.055 * sin(x * 2.9 + s * 1.7) + 0.016 * sin(x * 7.1 + s * 0.6);
}

// Ridges of sand at low sun, haze between them.
static float3 dunes(float2 uv, constant Uniforms &u, float px) {
    float t = u.time;
    float2 sun = float2(0.36 - 0.42 * (1 + dice(u, 1)) * step(0.5, u.seed), 0.13 + 0.10 * dice(u, 2)) + u.parallax * 0.01;
    float r = length(uv - sun);
    float3 col = mix(u.c.rgb, u.b.rgb, smoothstep(-0.1, 0.62, uv.y));
    col += u.d.rgb * (0.55 * exp(-r * 3.6) + smoothstep(0.0555 + px, 0.0555 - px, r) * 0.75);
    const int count = 7;
    for (int i = 0; i < count; i++) {
        float f = float(i) / float(count - 1);
        float2 q = uv + u.parallax * float2(mix(0.01, 0.13, f), mix(0.004, 0.05, f));
        float x = q.x * mix(1.7, 0.75, f) + t * mix(0.0015, 0.007, f) + 9 * dice(u, 3);
        float top = mix(0.10, -0.42, pow(f, 0.85)) + ridge(x, float(i)) * mix(0.55, 1.25, f);
        float d = top - q.y;
        float slope = (ridge(x + 0.012, float(i)) - ridge(x - 0.012, float(i))) / 0.024;
        float lit = smoothstep(-0.16, 0.17, -slope + 0.05 * sin(d * 9 + x * 4));
        float ripple = sin((d * 95 + sin(x * 9 + d * 7) * 2.6) * mix(1.5, 0.8, f)) * 0.5 + 0.5;
        float3 sand = mix(u.a.rgb, u.b.rgb, 0.18 + 0.62 * lit);
        sand += u.d.rgb * lit * exp(-max(d, 0.0) * 6) * 0.42;
        sand *= 0.93 + 0.09 * ripple * smoothstep(0.02, 0.2, d) * f;
        float3 haze = mix(u.c.rgb, u.b.rgb, 0.3);
        sand = mix(haze, sand, mix(0.32, 1.0, pow(f, 0.6)));
        sand *= 1 - 0.32 * smoothstep(0.0, 0.5, d) * f;
        col = mix(col, sand, smoothstep(-px, px, d));
    }
    return col;
}

static float3 glow(float2 p, constant Uniforms &u) {
    p = turn(2.6 * dice(u, 1)) * p;
    float t = u.time * 0.11;
    float3 col = u.a.rgb;
    float2 p1 = p - float2(-0.42 + 0.16 * sin(t), 0.16 + 0.12 * cos(t * 1.3));
    float2 p2 = p - float2(0.34 + 0.18 * cos(t * 0.8), -0.10 + 0.14 * sin(t * 1.1));
    float2 p3 = p - float2(0.05 + 0.22 * sin(t * 0.7 + 2), 0.30 + 0.10 * cos(t));
    col = mix(col, u.b.rgb, exp(-dot(p1, p1) * 4.2));
    col = mix(col, u.c.rgb, exp(-dot(p2, p2) * 5.4) * 0.95);
    col = mix(col, u.d.rgb, exp(-dot(p3, p3) * 10.5) * 0.9);
    return col;
}

// Soft light behind ribbed glass.
static float3 fluted(float2 uv, constant Uniforms &u, float px) {
    const float pitch = 0.092;
    // Clearly slanted or perfectly upright: anything between looks like a mistake.
    float slant = 0.9 * dice(u, 2);
    if (abs(slant) > 0.2) uv = turn(slant) * uv;
    float x = uv.x + u.parallax.x * 0.012;
    float cell = floor(x / pitch), v = fract(x / pitch) * 2 - 1;
    float bend = v * abs(v);
    float2 p = float2((cell + 0.5) * pitch - bend * 0.24, uv.y + 0.03 * v * v) + u.parallax * 0.07;
    float3 col = glow(p, u);
    float ca = 0.012 * bend;
    col.r = glow(p + float2(ca, 0), u).r;
    col.b = glow(p - float2(ca, 0), u).b;
    float edge = 1 - abs(v);
    col *= 0.58 + 0.42 * smoothstep(0.0, 0.5, edge);
    col += (0.03 + col * 0.38) * exp(-pow((v + 0.52) * 6.5, 2.0));
    col *= 1 - 0.5 * smoothstep(px * 3 / pitch, 0.0, edge);
    return col;
}

// MARK: Noise

static float noise(float2 p) {
    float2 i = floor(p), f = fract(p);
    f = f * f * f * (f * (f * 6 - 15) + 10);
    return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + 1), f.x), f.y);
}

static float fbm(float2 p, int octaves) {
    float sum = 0, size = 0.5;
    const float2x2 m = float2x2(1.6, 1.2, -1.2, 1.6);
    for (int i = 0; i < octaves; i++) { sum += size * noise(p); p = m * p + 17.3; size *= 0.5; }
    return sum;
}

/// Points of light, one at most in each cell. `share` is how many cells have one.
static float stars(float2 uv, float scale, float share, float t) {
    float2 p = uv * scale, cell = floor(p);
    float h = hash(cell + 3.7);
    if (h > share) return 0;
    float2 at = 0.2 + 0.6 * float2(hash(cell + 11.1), hash(cell + 27.9));
    float size = mix(0.035, 0.10, pow(hash(cell + 41.3), 6.0)), d = length(fract(p) - at);
    float twinkle = 0.75 + 0.25 * sin(t * (0.4 + h * 9) + h * 900);
    return (exp(-pow(d / size, 2.0)) + 0.12 * exp(-d / size * 0.8)) * twinkle * mix(0.35, 1.0, hash(cell + 5.5));
}

static float3 sky(float2 uv, constant Uniforms &u, float share) {
    float2 q = uv + u.parallax * 0.006;
    return float3(stars(q, 34, share, u.time) + 0.7 * stars(q + 4.1, 71, share, u.time));
}

// MARK: Landscapes

// Curtains of light over a still lake.
static float3 aurora(float2 uv, constant Uniforms &u, float px) {
    float t = u.time;
    const float shore = -0.235;
    bool isWater = uv.y < shore;
    float depth = shore - uv.y;
    float2 p = uv;
    if (isWater) {
        p.y = shore + depth * 1.15;
        float far = 1 / (depth + 0.045);
        p.x += 0.010 * (noise(float2(uv.x * 9, far * 5 + t * 0.35)) - 0.5) * (1 + depth * 9);
        p.y += 0.030 * (noise(float2(uv.x * 14 + 9, far * 7 - t * 0.3)) - 0.5) * (1 + depth * 4);
    }
    float3 col = mix(u.b.rgb * 0.62, u.a.rgb, smoothstep(-0.25, 0.5, p.y));
    float3 light = 0;
    for (int i = 0; i < 3; i++) {
        float f = float(i), x = p.x + u.parallax.x * (0.015 + 0.012 * f) + f * 1.7 + 7 * dice(u, 1);
        float base = -0.10 + 0.05 * dice(u, 2) + (0.105 + 0.03 * dice(u, 3)) * f + 0.085 * sin(x * 1.7 + t * 0.045 + f * 2.1) + 0.045 * sin(x * 4.3 - t * 0.06 + f);
        float d = p.y - base;
        float fold = x * 7 + 1.6 * sin(x * 3.1 + t * 0.07) + f * 13;
        float ray = 0.35 + 0.65 * noise(float2(fold, t * 0.06)) * (0.55 + 0.75 * noise(float2(fold * 4.7, t * 0.12)));
        float sheet = smoothstep(-0.035, 0.03, d) * exp(-max(d, 0.0) * mix(4.2, 7.0, noise(float2(fold * 0.6, 3 + f))));
        light += mix(u.c.rgb, u.d.rgb, smoothstep(0.02, 0.36, d)) * sheet * ray * (1.05 - 0.22 * f);
    }
    if (!isWater) col += sky(uv, u, 0.32) * (1 - 0.6 * saturate(dot(light, float3(0.5))));
    col += light;
    // Two rows of mountains, the nearer one darker.
    for (int i = 0; i < 2; i++) {
        float f = float(i), x = p.x * (1.5 + f * 0.9) + u.parallax.x * (0.03 + 0.04 * f) + f * 5.3 + 11 * dice(u, 4);
        float top = shore + 0.012 + (0.19 - 0.09 * f) * pow(fbm(float2(x, 2 + f * 9), 5), 1.3) * 1.35;
        float3 rock = mix(u.b.rgb * 0.34, u.a.rgb * 0.5, 0.35 + 0.65 * f) + light * 0.03;
        col = mix(rock, col, smoothstep(-px, px * 1.5, p.y - top));
    }
    if (isWater) {
        col = col * 0.62 + u.b.rgb * 0.03;
        col += u.c.rgb * 0.05 * exp(-depth * 60);
    }
    return col;
}

static float crest(float x, float seed) {
    float sum = 0, size = 0.5;
    for (int i = 0; i < 5; i++) {
        sum += size * (1 - abs(noise(float2(x, seed + float(i) * 3.1)) * 2 - 1));
        x = x * 2.07 + 5.3;
        size *= 0.46;
    }
    return sum;
}

/// The outline of a row of firs, 0...1.
static float firs(float x) {
    float top = 0;
    for (int k = -1; k <= 1; k++) {
        float cell = floor(x) + float(k), h = hash(float2(cell, 7.7));
        float d = abs(x - cell - 0.5 - 0.35 * (h - 0.5));
        float tall = 0.45 + 0.55 * h;
        float tooth = 0.10 * abs(fract(d * 7) - 0.5);
        top = max(top, tall - d * (1.75 + h) + tooth);
    }
    return max(top, 0.0);
}

// Mountains standing in fog, with a wood in front.
static float3 peaks(float2 uv, constant Uniforms &u, float px) {
    float t = u.time;
    float2 sun = float2(-0.34 + 0.55 * (dice(u, 1) + step(0.5, u.seed) * 0.6), 0.235 + 0.09 * dice(u, 2)) + u.parallax * 0.008;
    float r = length(uv - sun);
    float3 col = mix(u.c.rgb, u.b.rgb, smoothstep(-0.12, 0.55, uv.y));
    col += u.d.rgb * (0.30 * exp(-r * 4.5) + 0.85 * smoothstep(0.043 + px, 0.043 - px, r));
    float cloud = fbm(float2(uv.x * 1.6 + t * 0.004, uv.y * 7), 4);
    col = mix(col, u.d.rgb, 0.22 * smoothstep(0.5, 0.8, cloud) * smoothstep(0.0, 0.3, uv.y));
    const int count = 6;
    float2 qs[count];
    float shapes[count], grounds[count], ds[count];
    // Outlines first, from the front. Whatever stands behind a solid ridge is never worked out.
    int first = 0;
    for (int i = count - 1; i >= 0; i--) {
        float f = float(i) / float(count - 1);
        float2 q = uv + u.parallax * float2(mix(0.01, 0.11, f), mix(0.003, 0.03, f));
        float shape = crest(q.x * mix(1.25, 2.1, f) + float(i) * 11.37 + 31 * dice(u, 3), float(i) * 5.1);
        float ground = mix(-0.07, -0.47, pow(f, 0.8)) + mix(0.42, 0.20, f) * shape * shape - q.y;
        float d = ground;
        if (i == count - 1) d += 0.075 * firs(q.x * 27 + 40 * dice(u, 4));
        if (i == count - 2) d += 0.038 * firs(q.x * 52 + 9);
        qs[i] = q; shapes[i] = shape; grounds[i] = ground; ds[i] = d;
        if (d > px) { first = i; break; }
    }
    for (int i = first; i < count; i++) {
        float d = ds[i];
        if (d < -px) continue;
        float f = float(i) / float(count - 1), shape = shapes[i], ground = grounds[i];
        float2 q = qs[i];
        float x = q.x * mix(1.25, 2.1, f) + float(i) * 11.37 + 31 * dice(u, 3);
        // Which way the slope faces decides how much light it gets.
        float side = crest(x + 0.05, float(i) * 5.1) - shape;
        float grain = fbm(float2(q.x * 9 - q.y * 7, q.y * 15 + float(i) * 3), 3);
        float lit = smoothstep(-0.05, 0.05, side + (grain - 0.45) * 0.13);
        float3 rock = mix(u.a.rgb, mix(u.b.rgb, u.d.rgb, 0.35), lit * 0.55 * (1 - f));
        float3 fog = mix(u.c.rgb, u.b.rgb, 0.25);
        rock = mix(fog, rock, mix(0.34, 1.0, pow(f, 0.7)));
        float mist = smoothstep(0.0, mix(0.20, 0.42, f), max(ground, 0.0) + 0.05 * (fbm(float2(q.x * 3 + t * 0.012 * (1 + f), q.y * 8 + float(i)), 3) - 0.4));
        rock = mix(rock, fog, mist * (0.88 - 0.5 * f * f));
        col = mix(col, rock, smoothstep(-px, px, d));
    }
    return col;
}

// A low sun and its path across the water.
static float3 tide(float2 uv, constant Uniforms &u, float px) {
    float t = u.time;
    const float horizon = -0.03;
    const float2 drift = 13 * float2(dice(u, 3), dice(u, 4));
    float2 sun = float2(0.52 * dice(u, 1), horizon + 0.085 + 0.09 * dice(u, 2)) + u.parallax * float2(0.01, 0.004);
    float y = uv.y - horizon;
    float3 above = mix(u.c.rgb, u.b.rgb, smoothstep(0.0, 0.42, abs(y)));
    above = mix(above, u.a.rgb, 0.55 * smoothstep(0.28, 0.72, abs(y)));
    float3 col;
    if (y > 0) {
        float2 q = uv + u.parallax * 0.012;
        float r = length(uv - sun);
        col = above + u.d.rgb * 0.42 * exp(-r * 5.5);
        float bank = fbm(float2(q.x * 1.3 + t * 0.003, q.y * 8.5) + 3.1 + drift, 5);
        float cloud = smoothstep(0.46, 0.74, bank) * smoothstep(0.02, 0.14, y);
        float under = smoothstep(0.74, 0.46, fbm(float2(q.x * 1.3 + t * 0.003, q.y * 8.5 - 0.16) + 3.1 + drift, 4));
        col = mix(col, mix(u.b.rgb * 0.72, mix(u.c.rgb, u.d.rgb, 0.6), under * exp(-r * 1.7)), cloud * 0.72);
        col = mix(col, u.d.rgb * 1.08, smoothstep(0.068 + px, 0.068 - px, r) * (1 - 0.55 * cloud));
    } else {
        float depth = -y, far = 1 / (depth + 0.012);
        float2 q = float2((uv.x + u.parallax.x * depth * 0.3) * far, far * 1.9);
        // Waves get finer towards the horizon, until they are only shimmer.
        float wave = fbm(float2(q.x * 0.30, q.y * 0.50 + t * 0.20), 4);
        float fine = noise(float2(q.x * 1.1 + t * 0.1, q.y * 1.7 + t * 0.55));
        float lift = (wave - 0.47) * 1.6 + (fine - 0.5) * 0.35;
        col = mix(above * 0.86, u.a.rgb, smoothstep(0.0, 0.50, depth) * 0.72 + 0.12);
        col += (u.c.rgb * 0.30 - 0.05) * lift * smoothstep(0.0, 0.10, depth);
        float width = 0.050 + depth * 0.34;
        float path = exp(-pow((uv.x - sun.x) / width, 2.0));
        float spark = smoothstep(0.42, 0.80, 0.5 * wave + 0.62 * fine + 0.30 * path - 0.05);
        col += u.d.rgb * path * (spark * 1.05 + 0.14) * mix(1.0, 0.45, smoothstep(0.0, 0.5, depth));
        col += u.d.rgb * 0.20 * exp(-depth * 90) * exp(-pow((uv.x - sun.x) * 1.7, 2.0));
    }
    return col;
}

// MARK: Space

// The moon in front of the sun.
static float3 eclipse(float2 uv, constant Uniforms &u, float px) {
    float t = u.time;
    float2 p = uv - float2(0.42 * dice(u, 1), 0.02 + 0.10 * dice(u, 2)) + u.parallax * 0.022;
    const float size = 0.205 + 0.075 * dice(u, 3);
    float r = length(p), angle = atan2(p.y, p.x), out = max(r - size, 0.0);
    float2 ring = float2(cos(angle), sin(angle));
    float streak = fbm(ring * 2.6 + 9 * dice(u, 4) + float2(t * 0.012, -t * 0.009), 4);
    float fine = noise(ring * 21 + float2(r * 1.5 - t * 0.02, 0));
    float reach = mix(5.0, 13.0, 1 - smoothstep(0.25, 0.72, streak));
    float3 col = u.a.rgb + sky(uv, u, 0.30) * smoothstep(0.0, 0.35, out) * 0.8;
    col += u.b.rgb * exp(-out * reach * 0.62) * (0.62 + 0.38 * fine);
    col += u.c.rgb * exp(-out * reach * 2.3) * (0.7 + 0.3 * fine) * 0.95;
    col += u.d.rgb * exp(-out * 85) * 0.9;
    // Sunlight breaking past the edge.
    float beam = 0.785 + 3 * dice(u, 5);
    float2 gem = float2(cos(beam), sin(beam)) * size;
    float g = length(p - gem);
    float flare = exp(-g * 28) * 1.3 + 0.24 * exp(-g * 7);
    float2 s = turn(beam) * (p - gem);
    flare += 0.5 * exp(-abs(s.y) * 190) * exp(-abs(s.x) * 8) * smoothstep(size - 0.004, size + 0.004, r);
    float3 moon = u.a.rgb * 0.35 + u.b.rgb * 0.035 * smoothstep(0.35, 0.75, fbm(p * 13 + 4, 4)) + u.b.rgb * 0.10 * pow(saturate(r / size), 9.0);
    col = mix(moon, col, smoothstep(size - px, size + px, r));
    return col + mix(u.c.rgb, u.d.rgb, 0.7) * flare;
}

// Sunrise from orbit.
static float3 orbit(float2 uv, constant Uniforms &u, float px) {
    float t = u.time;
    // Which way up you float, and how close.
    float2 p = turn(0.20 + (u.seed == 0 ? 0 : u.seed * 1.9)) * uv + u.parallax * 0.03;
    const float size = 1.30 + 0.55 * dice(u, 1);
    float2 middle = float2(-0.04, -size - 0.14 + 0.12 * dice(u, 2));
    float2 q = p - middle;
    float r = length(q), h = r - size;
    float along = q.x / size;                         // -1...1 across the limb
    float dawn = exp(-pow((along - 0.13) * 2.5, 2.0));  // where the sun is about to rise
    float3 col = u.a.rgb * 0.7 + sky(uv, u, 0.34) * smoothstep(0.0, 0.25, h) * (1 - 0.55 * dawn);
    if (h < px) {
        // A sphere seen from just above it.
        float z = sqrt(max(size * size - r * r, 0.0));
        float2 ground = float2(q.x, z * 1.35) + float2(t * 0.0016, 0) + 6 * dice(u, 3);
        float warp = fbm(ground * 2.1, 4);
        float cloud = smoothstep(0.42, 0.78, fbm(ground * float2(3.6, 6.2) + warp * 2.4, 6));
        float land = smoothstep(0.46, 0.56, fbm(ground * 1.35 + 9.4, 5));
        float day = dawn * exp(h * 5.2) + 0.13 * exp(h * 3.4);
        float3 surface = mix(u.b.rgb * 0.52, mix(u.b.rgb, u.c.rgb, 0.35) * 0.45, land);
        surface = mix(surface, mix(u.c.rgb, u.d.rgb, 0.55), cloud * 0.86);
        surface = surface * day * 1.25 + u.a.rgb * 0.55;
        surface += mix(u.b.rgb, u.c.rgb, 0.5) * exp(h * 21) * (0.16 + 1.0 * dawn);
        col = mix(surface, col, smoothstep(-px, px, h));
    }
    float air = max(h, 0.0);
    col += u.b.rgb * exp(-air * 17) * (0.13 + 0.85 * dawn) * step(0.0, h);
    col += u.c.rgb * exp(-abs(h) * 88) * (0.16 + 1.05 * dawn);
    float2 sun = p - (middle + size * float2(0.13, 0.9915));
    float d = length(sun * float2(1, 1.35));
    col += u.d.rgb * (1.5 * exp(-d * 34) + 0.42 * exp(-d * 6.5));
    col += u.d.rgb * 0.45 * exp(-abs(h) * 260) * exp(-pow(sun.x * 5, 2.0));
    return col;
}

// Gas, dust and stars.
static float3 nebula(float2 uv, constant Uniforms &u) {
    float t = u.time * 0.006;
    float2 p = turn(-0.45) * uv * 1.55 + u.parallax * 0.035 + float2(1.7, 4.2) + 7 * float2(dice(u, 1), dice(u, 2));
    float2 w = float2(fbm(p + t, 5), fbm(p + float2(5.2, 1.3) - t, 5));
    float2 v = float2(fbm(p + 2.6 * w + float2(1.7, 9.2) + t * 0.6, 5), fbm(p + 2.6 * w + float2(8.3, 2.8), 5));
    float gas = fbm(p + 2.4 * v, 6);
    float band = exp(-pow((turn(-0.45) * uv).y * 2.1 + (w.x - 0.5) * 0.7, 2.0));
    float bright = smoothstep(0.24, 0.84, gas) * (0.36 + 0.82 * band);
    float3 col = u.a.rgb;
    col = mix(col, u.b.rgb, saturate(bright * 1.5));
    col = mix(col, u.c.rgb, saturate(pow(bright, 1.6) * smoothstep(0.32, 0.70, v.x) * 1.7));
    col = mix(col, u.d.rgb, 0.72 * saturate(pow(bright, 2.6) * smoothstep(0.35, 0.66, w.y) * 1.3));
    float dust = smoothstep(0.50, 0.78, fbm(p * 2.1 + 3.1 * w.yx + 6.6, 5)) * band;
    col *= 1 - 0.66 * dust;
    float2 q = uv + u.parallax * 0.014;
    float s = stars(q, 21, 0.13, u.time) * 1.5 + stars(q + 2.2, 47, 0.34, u.time) + 0.65 * stars(q + 7.9, 95, 0.42, u.time);
    return col + mix(float3(1), u.d.rgb, 0.3) * s * (1 - 0.55 * dust);
}

// MARK: Abstract

// Polished stone with metal in the cracks.
static float3 marble(float2 uv, constant Uniforms &u) {
    float t = u.time * 0.008;
    float2 p = turn(0.62 + 1.4 * dice(u, 1)) * uv * 1.75 + u.parallax * 0.045 + float2(2.4, 0.7) + 9 * float2(dice(u, 2), dice(u, 3));
    float2 w = float2(fbm(p * 0.9 + t, 4), fbm(p * 0.9 + float2(3.7, 8.1) - t, 4));
    float2 v = p + 1.75 * w;
    float body = fbm(v * 1.1 + 2.0, 5);
    float3 col = mix(u.a.rgb, u.b.rgb, smoothstep(0.22, 0.70, body));
    // Broad, smoky veins, then fine ones branching off them.
    float broad = abs(fbm(v * 1.15 + 11.0, 5) - 0.47);
    col = mix(col, u.c.rgb, 0.78 * exp(-broad * 21) * smoothstep(0.24, 0.62, w.x));
    float thin = abs(fbm(v * 2.0 + 5.5, 5) - 0.48);
    col = mix(col, u.c.rgb, 0.42 * exp(-thin * 85));
    float line = abs(fbm(v * 0.86 + 21.0, 5) - 0.485);
    float metal = exp(-pow(line * 155, 2.0)) * smoothstep(0.38, 0.60, w.y) + 0.45 * exp(-pow(line * 60, 2.0)) * smoothstep(0.56, 0.70, w.y);
    float glint = 0.55 + 0.75 * noise(v * 7.5 + u.parallax * 0.9);
    col = mix(col, u.d.rgb * glint, saturate(metal * u.d.a));
    // The polish: a wide reflection that slides as you move.
    float shine = exp(-pow(dot(uv - float2(-0.28, 0.25) - u.parallax * 0.12, float2(0.75, 0.66)) * 2.5, 2.0));
    return col + 0.07 * shine * mix(float3(1), u.c.rgb, 0.4);
}

/// Half a petal's width, from its root at 0 to its tip at 1.
static float petalWidth(float along) { return pow(max(4 * along * (1 - along) * (0.42 + 0.75 * along), 0.0), 0.62); }

// One large flower, unfolding from behind the corner.
static float3 petals(float2 uv, constant Uniforms &u, float px) {
    float t = u.time;
    float2 middle = float2(0.12 + 0.55 * dice(u, 1), -0.10 + 0.30 * dice(u, 2));
    float3 col = mix(u.a.rgb, u.b.rgb * 0.55, smoothstep(1.2, 0.0, length(uv - middle)));
    const int count = 26;
    for (int i = 0; i < count; i++) {
        float f = float(i) / float(count - 1);         // outer petals first
        float size = mix(1.02, 0.13, pow(f, 0.82));
        float2 q = uv - middle + u.parallax * mix(0.012, 0.085, f);
        float angle = float(i) * 2.39996 + 3 * dice(u, 3) + 0.035 * sin(t * 0.13 + float(i));
        q = turn(-angle) * q;
        // Too far away for even its shadow to reach.
        if (q.x < -0.3 * size || abs(q.y) > 0.85 * size || q.x > 1.35 * size) continue;
        // Along the petal 0...1, and how far to its side.
        float x = q.x / size, open = 1 + 0.02 * sin(t * 0.17 + float(i) * 1.7);
        float along = saturate(x);
        float wide = size * (0.41 + 0.08 * dice(u, 4)) * open, half_ = wide * petalWidth(along);
        // A true distance, also around the tip, where the outline turns sharply.
        float slope = (wide * petalWidth(along - 0.006) - half_) / (0.006 * size);
        float d = (half_ - abs(q.y)) / sqrt(1 + slope * slope);
        if (x > 1) d = -length(float2((x - 1) * size, q.y));
        d = min(d, q.x);
        // The shadow is a plain oval, so it fades to nothing without a seam.
        float near = length(float2((x - 0.56) / 0.46, q.y / wide));
        float shade = smoothstep(1.48, 0.88, near);
        col *= 1 - 0.62 * shade * shade * smoothstep(-0.05, 0.25, x);
        if (d < -px) continue;
        float side = q.y / max(half_, 0.001);
        float3 body = mix(u.a.rgb, u.b.rgb, smoothstep(-0.05, 0.62, along));
        body = mix(body, u.c.rgb, smoothstep(0.35, 1.05, along + 0.22 * side) * 0.92);
        body *= 0.80 + 0.26 * side * side + 0.16 * side;
        body *= 1 - 0.16 * exp(-pow(side * 9, 2.0)) * (1 - along);
        body *= 0.97 + 0.05 * sin(side * 24 + noise(float2(along * 5, float(i))) * 3);
        body += u.d.rgb * exp(-max(d, 0.0) * 120 / size) * 0.20 * smoothstep(0.3, 1.0, along);
        col = mix(col, body, smoothstep(-px, px, d));
    }
    float core = length(uv - middle + u.parallax * 0.085);
    return col + u.d.rgb * 0.22 * exp(-core * 13);
}

// MARK: Soft light

// Colours running into each other.
static float3 blend(float2 uv, constant Uniforms &u) {
    float t = u.time * 0.05;
    float2 p = turn(1.571 * u.seed + 0.6 * dice(u, 1)) * uv * (1 + 0.2 * dice(u, 2)) + u.parallax * 0.05;
    t += u.seed * 3.7;
    p += 0.16 * float2(sin(p.y * 3.1 + t), cos(p.x * 2.7 - t * 1.2));
    p += 0.07 * float2(sin(p.y * 6.3 - t * 1.4 + 1), cos(p.x * 5.6 + t));
    float3 colors[6] = {u.a.rgb, u.b.rgb, u.c.rgb, u.d.rgb, u.b.rgb, u.c.rgb};
    float2 at[6] = {
        float2(-0.78 + 0.10 * sin(t), 0.40), float2(0.56, 0.42 + 0.08 * cos(t * 0.9)), float2(-0.30 + 0.12 * cos(t * 0.7), -0.10),
        float2(0.30 + 0.10 * sin(t * 1.1), 0.02 + 0.08 * cos(t)), float2(-0.72, -0.48 + 0.08 * sin(t * 0.8)), float2(0.80, -0.42 + 0.10 * cos(t * 0.6))};
    // Weighted in linear light, where mixing two bright colours doesn't go through grey.
    float3 sum = 0;
    float weight = 0;
    for (int i = 0; i < 6; i++) {
        float2 q = p - at[i];
        float w = 1 / (0.012 + pow(dot(q, q), 1.45));
        sum += colors[i] * colors[i] * w;
        weight += w;
    }
    float3 col = sqrt(sum / weight);
    float fold = sin(p.x * 3.4 + p.y * 4.6 + 1.3 * sin(p.x * 2.2 - t * 1.3));
    col *= 0.965 + 0.05 * fold;
    return col + (hash(floor(uv * 900) + 0.5) - 0.5) * 0.022;
}

// City lights, out of focus.
static float3 bokeh(float2 uv, constant Uniforms &u, float px) {
    float t = u.time;
    float3 col = mix(u.a.rgb, u.b.rgb * 0.34, exp(-pow((uv.y + 0.10) * 2.6, 2.0)));
    for (int i = 0; i < 4; i++) {
        float f = float(i) / 3, scale = mix(7.5, 2.1, f), seed = float(i) * 19.7 + u.seed * 7;
        float2 p = (uv + u.parallax * mix(0.012, 0.11, f)) * scale + seed + float2(t * 0.006 * (1 + f), 0);
        float2 cell = floor(p);
        for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            float2 c = cell + float2(x, y);
            float h = hash(c + 1.3);
            if (h > 0.60) continue;
            float2 at = c + 0.5 + 0.7 * (float2(hash(c + 7.1), hash(c + 13.7)) - 0.5);
            float band = exp(-pow(((at.y - seed) / scale + 0.08 + 0.12 * dice(u, 1)) * mix(3.8, 2.0, f), 2.0));
            float size = mix(0.20, 0.46, hash(c + 23.3)), d = length(p - at) / size;
            float soft = mix(0.05, 0.14, f) + px * scale / size;
            float disc = smoothstep(1 + soft, 1 - soft, d);
            float edge = 0.62 + 0.38 * smoothstep(0.55, 0.97, d);
            float pick = hash(c + 31.9);
            float3 tint = pick < 0.42 ? u.b.rgb : pick < 0.78 ? u.c.rgb : u.d.rgb;
            float pulse = 0.82 + 0.18 * sin(t * (0.25 + h) + h * 60);
            col += tint * disc * edge * band * pulse * mix(0.62, 0.20, f);
        }
    }
    return col;
}

// MARK: Shapes

// Matt balls under one large lamp.
static float3 spheres(float2 uv, constant Uniforms &u, float px) {
    float t = u.time;
    float3 light = normalize(float3(-0.52 + 0.25 * u.parallax.x, 0.68 + 0.2 * u.parallax.y, 0.62));
    float3 col = mix(u.a.rgb, mix(u.a.rgb, u.b.rgb, 0.42), smoothstep(-0.6, 0.6, uv.y - uv.x * 0.35));
    const float4 balls[11] = {   // x, y, size, colour
        float4(-0.62, 0.30, 0.10, 1), float4(0.40, 0.36, 0.075, 2), float4(0.86, 0.10, 0.13, 0), float4(-0.90, -0.14, 0.16, 2),
        float4(0.08, 0.20, 0.13, 0), float4(-0.36, -0.36, 0.11, 0), float4(0.56, -0.08, 0.20, 1), float4(-0.30, 0.06, 0.225, 2),
        float4(0.20, -0.28, 0.165, 1), float4(0.88, -0.44, 0.21, 2), float4(-0.66, -0.50, 0.19, 1)};
    for (int i = 0; i < 11; i++) {
        float f = float(i) / 10, size = balls[i].z;
        float2 at = balls[i].xy + 0.012 * float2(sin(t * 0.21 + float(i) * 2.3), cos(t * 0.17 + float(i) * 1.1));
        at = turn(3.14159 * u.seed) * at * float2(fmod(u.seed, 4) < 1.5 ? 1 : -1, 1);
        float2 q = uv - at + u.parallax * mix(0.012, 0.10, f);
        // Shadow, thrown away from the lamp.
        float shade = length(q + float2(-0.30, 0.42) * size) / size;
        col *= 1 - 0.46 * smoothstep(1.55, 0.35, shade);
        float r = length(q) / size;
        if (r > 1 + px / size) continue;
        float3 n = float3(q / size, sqrt(max(1 - r * r, 0.0)));
        float pick = balls[i].w;
        float3 base = pick < 0.5 ? u.b.rgb : pick < 1.5 ? u.c.rgb : u.d.rgb;
        float lit = saturate(dot(n, light) * 0.62 + 0.38);
        float3 body = base * mix(0.20, 1.08, lit * lit) + u.a.rgb * 0.16 * (1 - lit);
        body += base * 0.20 * pow(1 - n.z, 3.0) * saturate(0.4 - n.y);
        body += 0.16 * pow(saturate(dot(n, normalize(light + float3(0, 0, 1)))), 22.0);
        col = mix(col, body, smoothstep(size + px, size - px, length(q)));
    }
    return col;
}

static float field(float2 p) {
    return 0.62 * noise(p * 1.25) + 0.27 * noise(p * 2.4 + 7.7) + 0.11 * noise(p * 4.6 + 3.3);
}

// Sheets of card cut into each other, going down.
static float3 paper(float2 uv, constant Uniforms &u, float px) {
    float t = u.time * 0.012;
    float2 p = turn(dice(u, 1)) * uv * (1.45 + 0.35 * dice(u, 2)) + float2(3.3, 1.2) + float2(11.3, 6.1) * u.seed;
    p += 0.35 * float2(noise(p * 1.1 + t), noise(p * 1.1 + float2(4.7, 9.1) - t));
    float3 col = u.a.rgb;
    const int count = 7;
    for (int i = 0; i < count; i++) {
        float f = float(i) / float(count - 1);
        float2 q = p + u.parallax * mix(0.0, 0.10, f);
        float cut = mix(0.31, 0.665, f);
        float n = field(q), high = field(q + float2(-0.034, 0.048));
        float edge = max(fwidth(n), px * 0.5);
        // The sheet above keeps the lamp off this one near its edge.
        col *= 1 - 0.50 * smoothstep(-0.055, 0.035, high - cut) * (1 - smoothstep(-edge, edge, n - cut));
        float3 card = f < 0.5 ? mix(u.a.rgb, u.b.rgb, f * 2 + 0.12) : mix(u.b.rgb, f < 0.8 ? u.c.rgb : mix(u.c.rgb, u.d.rgb, (f - 0.8) * 5), min((f - 0.5) * 3.2, 1.0));
        card *= 0.975 + 0.05 * noise(uv * 340 + float(i) * 9);
        card += 0.10 * smoothstep(0.022, 0.0, n - cut) * smoothstep(0.0, 0.02, n - high + 0.012);
        col = mix(col, card, smoothstep(-edge, edge, n - cut));
    }
    return col;
}

// Tiles of arcs, like a floor from the 1920s.
static float3 mosaic(float2 uv, constant Uniforms &u, float px) {
    float t = u.time;
    const float side = u.seed == 0 ? 0.25 : fmod(u.seed, 2) < 0.5 ? 0.3334 : 0.2;
    float2 p = (uv + u.parallax * 0.035) / side + float2(0.5, 0.0);
    float2 cell = floor(p) + float2(13, 7) * u.seed, q = fract(p);
    float h = hash(cell + 2.1), g = hash(cell + 17.7), k = hash(cell + 33.1);
    float3 colors[4] = {u.a.rgb, u.b.rgb, u.c.rgb, u.d.rgb};
    int first = int(g * 4) & 3, second = (first + 1 + int(k * 3)) & 3, third = (second + 1 + (first == ((second + 1) & 3) ? 1 : 0)) & 3;
    int way = int(hash(cell + 51.7) * 4) & 3;
    float2 o = way == 0 ? q : way == 1 ? float2(1 - q.x, q.y) : way == 2 ? 1 - q : float2(q.x, 1 - q.y);
    float aa = px / side * 1.1;
    float3 col = colors[first];
    float grow = 0.02 * sin(t * 0.22 + h * 40);
    float shade = 0;
    if (h < 0.34) {               // rings from a corner
        float r = length(o);
        for (int i = 0; i < 4; i++) {
            float edge = 1.0 - 0.25 * float(i) + (i == 0 ? 0 : grow);
            col = mix(col, colors[i % 2 == 0 ? second : first], smoothstep(edge + aa, edge - aa, r));
        }
        shade = r;
    } else if (h < 0.56) {        // a half circle on each of two edges
        float a = length(o - float2(0.5, 0)), b = length(o - float2(0.5, 1));
        col = mix(col, colors[second], smoothstep(0.5 + aa, 0.5 - aa, a));
        col = mix(col, colors[third], smoothstep(0.5 + aa, 0.5 - aa, b));
        col = mix(col, colors[first], smoothstep(0.2 + grow + aa, 0.2 + grow - aa, a));
        shade = min(a, b);
    } else if (h < 0.76) {        // a leaf between two corners
        float a = length(o), b = length(o - 1);
        col = mix(col, colors[second], smoothstep(1 + aa, 1 - aa, max(a, b)));
        float dot_ = length(o - 0.5);
        col = mix(col, colors[third], smoothstep(0.13 + grow + aa, 0.13 + grow - aa, dot_));
        shade = max(a, b);
    } else if (h < 0.90) {        // a circle in a square
        float r = length(o - 0.5);
        col = mix(col, colors[second], smoothstep(0.38 + grow + aa, 0.38 + grow - aa, r));
        col = mix(col, colors[third], smoothstep(0.17 + aa, 0.17 - aa, r) * step(0.5, k));
        shade = r;
    } else {                      // cut corner to corner
        col = mix(col, colors[second], smoothstep(-aa, aa, o.x - o.y));
        shade = o.x;
    }
    // Printed on something with a little tooth, under light from one side.
    col *= 0.965 + 0.06 * noise(uv * 420) - 0.035 * smoothstep(0.2, 1.0, shade);
    return col * (1 + 0.10 * (uv.y * 0.6 - uv.x * 0.35));
}

/// Set when the pipeline is made, so each scene gets a shader with nothing of the others in it.
constant int kind [[function_constant(0)]];

fragment float4 sceneFragment(Varying in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
    float2 uv = (in.position.xy - 0.5 * u.size) / u.size.y;
    uv.y = -uv.y;
    float px = 0.9 / u.size.y;
    float3 col;
    switch (kind) {
        case 0: col = fins(uv, u, px); break;
        case 1: col = silk(uv, u); break;
        case 2: col = dunes(uv, u, px); break;
        case 3: col = fluted(uv, u, px); break;
        case 4: col = aurora(uv, u, px); break;
        case 5: col = peaks(uv, u, px); break;
        case 6: col = tide(uv, u, px); break;
        case 7: col = eclipse(uv, u, px); break;
        case 8: col = orbit(uv, u, px); break;
        case 9: col = nebula(uv, u); break;
        case 10: col = marble(uv, u); break;
        case 11: col = petals(uv, u, px); break;
        case 12: col = blend(uv, u); break;
        case 13: col = bokeh(uv, u, px); break;
        case 14: col = spheres(uv, u, px); break;
        case 15: col = paper(uv, u, px); break;
        default: col = mosaic(uv, u, px); break;
    }
    col *= 1 - 0.16 * dot(uv, uv);
    col = saturate(col);
    // Sub-LSB noise: long gradients would otherwise band on large displays.
    col += (hash(in.position.xy * 0.731 + 0.17) - 0.5) / 400;
    return float4(col, 1);
}

// MARK: Sound glow

struct GlowUniforms {
    float2 size;
    float time;
    float strength;
    float4 color;
    float4 low;    // six levels, low notes first
    float4 high;
};

static float glowLevel(constant GlowUniforms &u, int i) {
    i = clamp(i, 0, 5);
    return i < 4 ? u.low[i] : u.high[i - 4];
}

// Six wide, soft bumps side by side, so the edge rolls and never spikes. Low notes in the middle.
static float hill(float x, constant GlowUniforms &u, float shift) {
    const int order[6] = {4, 2, 0, 1, 3, 5};
    float sum = 0, weight = 0;
    for (int k = 0; k < 6; k++) {
        float at = (float(k) + 0.5) / 6 + 0.035 * sin(u.time * 0.6 + shift + float(k) * 1.7);
        float w = exp(-pow((x - at) * 6.2, 2.0));
        sum += w * glowLevel(u, order[k]);
        weight += w;
    }
    return sum / weight;
}

// Light welling up from the bottom edge, moving with the music. Premultiplied, over anything.
fragment float4 glowFragment(Varying in [[stage_in]], constant GlowUniforms &u [[buffer(0)]]) {
    float2 uv = in.position.xy / u.size;
    float y = 1 - uv.y;
    float front = 0.06 + 0.62 * hill(uv.x, u, 0.0);
    float back = 0.16 + 0.80 * hill(uv.x, u, 2.1);
    float a = 0.44 * smoothstep(front + 0.10, front - 0.42, y) + 0.40 * smoothstep(back + 0.12, back - 0.60, y);
    float3 col = mix(u.color.rgb, float3(1), 0.16 * smoothstep(0.4, 0.0, y));
    a = saturate(a * u.strength) * smoothstep(1.0, 0.72, y);
    a += (hash(in.position.xy) - 0.5) / 255 * step(0.004, a);
    return float4(col * a, a);
}

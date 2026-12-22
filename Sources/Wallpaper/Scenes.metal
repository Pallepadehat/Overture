#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float2 size;
    float2 parallax;
    float time;
    int scene;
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

static float2x2 turn(float a) { return float2x2(cos(a), sin(a), -sin(a), cos(a)); }

// Overlapping polished blades. Each has its own depth, so parallax separates them.
static float3 fins(float2 uv, constant Uniforms &u, float px) {
    float t = u.time;
    float2 p = turn(-0.52) * uv;
    float3 col = mix(u.a.rgb, u.b.rgb, 0.25 + 0.3 * uv.y);
    const int count = 11;
    for (int i = 0; i < count; i++) {
        float f = float(i) / float(count - 1);
        float2 q = p + u.parallax * mix(0.015, 0.11, f);
        float phase = float(i) * 2.17;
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
    float2 p = turn(0.5) * uv * 1.25 + u.parallax * 0.06 + float2(3.1, 0.4);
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
    float2 sun = float2(0.36, 0.13) + u.parallax * 0.01;
    float r = length(uv - sun);
    float3 col = mix(u.c.rgb, u.b.rgb, smoothstep(-0.1, 0.62, uv.y));
    col += u.d.rgb * (0.55 * exp(-r * 3.6) + smoothstep(0.0555 + px, 0.0555 - px, r) * 0.75);
    const int count = 7;
    for (int i = 0; i < count; i++) {
        float f = float(i) / float(count - 1);
        float2 q = uv + u.parallax * float2(mix(0.01, 0.13, f), mix(0.004, 0.05, f));
        float x = q.x * mix(1.7, 0.75, f) + t * mix(0.0015, 0.007, f);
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

fragment float4 sceneFragment(Varying in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
    float2 uv = (in.position.xy - 0.5 * u.size) / u.size.y;
    uv.y = -uv.y;
    float px = 0.9 / u.size.y;
    float3 col;
    switch (u.scene) {
        case 0: col = fins(uv, u, px); break;
        case 1: col = silk(uv, u); break;
        case 2: col = dunes(uv, u, px); break;
        default: col = fluted(uv, u, px); break;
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

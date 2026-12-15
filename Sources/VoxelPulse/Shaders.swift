// The Metal source is compiled at launch with device.makeLibrary(source:),
// so the app builds with plain `swift build` (no Xcode project needed).

let shaderSource = #"""
#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float2 resolution;
    float  time;
    float  bass;
    float  mid;
    float  treble;
    float  level;
    float  beat;
    int    scene;
    float  hue;
    float  intensity;
    float  fade;
    float4 viewRect;   // this display's rect inside the canvas (points, y up)
    float2 canvas;     // size of the virtual canvas (all displays when spanning)
    float  dim;        // 0…1, darkens busy scenes while lyrics are on screen
    float  pad;
    float4 glowA;      // edge glow colours (linear rgb)
    float4 glowB;
    float4 glowParams; // brightness, width, speed, particles (0/1)
};

struct VOut {
    float4 pos [[position]];
    float2 uv;
};

vertex VOut vmain(uint vid [[vertex_id]]) {
    float2 p = float2(float((vid << 1) & 2), float(vid & 2));
    VOut o;
    o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = p;
    return o;
}

// ---------------------------------------------------------------- helpers

static float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

static float hash31(float3 p) {
    p = fract(p * float3(0.1031, 0.1030, 0.0973));
    p += dot(p, p.yxz + 33.33);
    return fract((p.x + p.y) * p.z);
}

static float vnoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + float2(1, 0));
    float c = hash21(i + float2(0, 1));
    float d = hash21(i + float2(1, 1));
    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// Cosine palette, squared into linear space so neons stay saturated after gamma.
static float3 pal(float t, float hue) {
    float3 c = 0.5 + 0.5 * cos(6.28318 * (t + hue + float3(0.0, 0.33, 0.67)));
    return c * c;
}

static float spec(constant float* s, int i) { return s[clamp(i, 0, 31)]; }

static int imod(int a, int m) { return ((a % m) + m) % m; }

struct Voxel {
    float3 col;
    float  emit;
};

// ---------------------------------------------------------------- scenes
// Each returns true when integer cell `ip` is solid, filling colour/emission.

// 0 · Neon Avenue — flying down a street; skyscrapers bounce to the spectrum.
static bool sceneCity(int3 ip, constant Uniforms& u, constant float* sp, thread Voxel& v) {
    float3 p = float3(ip);
    if (ip.y < 0) {
        bool lane = imod(ip.x, 4) == 3 && imod(ip.z, 6) < 3;
        v.col = float3(0.06, 0.06, 0.08);
        v.emit = 0.0;
        if (lane) { v.col = pal(0.15, u.hue) * 0.5; v.emit = 0.2 + 1.2 * u.bass * u.intensity; }
        return true;
    }
    int2 cell = int2(floor(p.xz / 4.0));
    if (cell.x == 0) return false;            // the avenue we fly along
    float2 lp = p.xz - float2(cell) * 4.0;
    if (lp.x > 2.5 || lp.y > 2.5) return false; // side streets
    float r = hash21(float2(cell));
    int band = int(r * 24.0) + (abs(cell.x) > 3 ? 6 : 0);
    float s = spec(sp, band);
    float h = floor(2.0 + r * r * 12.0 + s * 9.0 * u.intensity);
    if (p.y >= h) return false;
    v.col = mix(float3(0.03, 0.035, 0.05), float3(0.07, 0.075, 0.1), r);
    v.emit = 0.0;
    bool window = (imod(ip.y, 2) == 1) && hash31(p) > 0.62;
    if (window) {
        v.col = pal(r * 0.6 + p.y * 0.015, u.hue);
        v.emit = 0.35 + 1.6 * s * u.intensity;
    }
    if (p.y == h - 1.0) {                        // glowing roof line
        v.col = pal(r + 0.5, u.hue);
        v.emit = 0.6 + 2.0 * s * u.intensity;
    }
    return true;
}

// 1 · Pulse Terrain — voxel landscape breathing with the bass.
static bool sceneTerrain(int3 ip, constant Uniforms& u, constant float* sp, thread Voxel& v) {
    float3 p = float3(ip);
    if (ip.y < -2) { v.col = float3(0.05); v.emit = 0.0; return true; }
    float2 q = p.xz * 0.045;
    float n = vnoise(q) * 0.6 + vnoise(q * 2.1 + 7.0) * 0.3 + vnoise(q * 4.3 + 3.0) * 0.1;
    float h = floor(n * 22.0 - 4.0 + u.bass * 4.0 * u.intensity);
    float water = 4.0;
    if (p.y < h) {
        float k = p.y / 18.0;
        float3 grass = mix(float3(0.04, 0.12, 0.06), pal(0.35, u.hue) * 0.4, 0.35);
        float3 rock = float3(0.12, 0.11, 0.11);
        float3 snow = float3(0.7, 0.72, 0.8);
        v.col = k < 0.45 ? grass : (k < 0.75 ? rock : snow);
        v.col *= 0.85 + 0.15 * hash31(p);
        v.emit = 0.0;
        if (p.y == h - 1.0 && hash31(p * 1.7) > 0.975) {       // fireflies on the ground
            v.col = pal(hash31(p), u.hue);
            v.emit = 1.0 + 3.0 * u.treble * u.intensity;
        }
        return true;
    }
    if (p.y < water) {
        int band = int(fract(p.x * 0.02 + p.z * 0.013) * 31.0);
        float s = spec(sp, band);
        v.col = mix(float3(0.01, 0.04, 0.12), pal(0.6, u.hue), 0.3);
        v.emit = 0.15 + 1.2 * s * u.intensity * step(0.6, hash31(p + floor(u.time * 4.0)));
        return true;
    }
    return false;
}

// 2 · Spectrum Field — a 3D equaliser with ripples travelling outwards.
static bool sceneSpectrum(int3 ip, constant Uniforms& u, constant float* sp, thread Voxel& v) {
    float3 p = float3(ip);
    if (ip.y < 0) {
        bool grid = imod(ip.x, 2) == 1 || imod(ip.z, 2) == 1;
        v.col = grid ? float3(0.01, 0.01, 0.02) : float3(0.03, 0.03, 0.045);
        float d = length(p.xz);
        v.emit = grid ? 0.0 : u.beat * 0.8 * u.intensity * exp(-abs(d - 10.0) * 0.08);
        if (!grid) v.col = mix(v.col, pal(d * 0.02, u.hue), 0.3);
        return true;
    }
    int ix = ip.x + 32;
    if (ix < 0 || ix >= 64 || abs(ip.z) > 14) return false;
    if ((ix & 1) == 1 || (ip.z & 1) == 1) return false;
    int bar = ix / 2;
    float s = spec(sp, bar);
    float z = abs(p.z);
    float wave = 0.7 + 0.3 * cos(z * 0.45 - u.time * 5.0);
    float val = s * exp(-z * 0.09) * wave;
    float h = floor(1.0 + val * 26.0 * u.intensity);
    if (p.y >= h) return false;
    v.col = pal(float(bar) / 40.0 + p.y * 0.02, u.hue);
    v.emit = 0.25 + (p.y == h - 1.0 ? 2.0 : 0.6) * val;
    return true;
}

// 3 · Bass Tunnel — the walls squeeze in on every kick.
static bool sceneTunnel(int3 ip, constant Uniforms& u, constant float* sp, thread Voxel& v) {
    float3 p = float3(ip) + 0.5;
    float a = atan2(p.y, p.x);
    float an = a / 6.28318 + 0.5;               // 0..1 around the tunnel
    int band = int(abs(an * 2.0 - 1.0) * 31.0); // mirrored: bass at the floor
    float s = spec(sp, band);
    float R = 11.0 - s * 4.5 * u.intensity - u.bass * 1.5 * u.intensity;
    float r = length(p.xy);
    if (r < R) return false;
    float ring = float(imod(ip.z, 10));
    v.col = mix(float3(0.02, 0.02, 0.035), pal(an + p.z * 0.004, u.hue), 0.25);
    v.emit = 0.0;
    if (ring == 0.0) {
        v.col = pal(an + u.time * 0.05, u.hue);
        v.emit = 0.5 + 3.0 * u.bass * u.intensity;
    } else if (r < R + 1.0 && hash31(floor(float3(ip) * 0.5) + floor(u.time * 6.0)) > 0.9) {
        v.col = pal(an + 0.3, u.hue);
        v.emit = 1.5 * u.treble * u.intensity;
    }
    return true;
}

// 4 · Resonance Orb — a blob of voxels swelling with the music, orbited by a ring.
static bool sceneOrb(int3 ip, constant Uniforms& u, constant float* sp, thread Voxel& v) {
    float3 p = float3(ip) + 0.5;
    if (ip.y < -16) {
        float d = length(p.xz);
        bool tile = (imod(ip.x, 2) ^ imod(ip.z, 2)) == 0;
        v.col = tile ? float3(0.015, 0.015, 0.025) : float3(0.035, 0.035, 0.05);
        v.emit = (0.15 + u.beat * 1.2 * u.intensity) * exp(-d * 0.06);
        v.col = mix(v.col, pal(0.1, u.hue), 0.2);
        return true;
    }
    float d = length(p);
    if (d < 20.0) {
        float lon = atan2(p.z, p.x);
        float lat = p.y / max(d, 0.001);
        float n = vnoise(float2(lon * 2.0 + u.time * 0.4, lat * 4.0 - u.time * 0.3));
        int band = int((lat * 0.5 + 0.5) * 31.0);
        float R = 8.0 + u.bass * 3.5 * u.intensity + n * (2.0 + 5.0 * spec(sp, band) * u.intensity);
        if (d < R) {
            v.col = pal(d * 0.04 + n * 0.3, u.hue);
            v.emit = d > R - 1.5 ? 0.3 + 1.8 * u.mid * u.intensity : 0.0;
            return true;
        }
    }
    float rr = length(p.xz);
    if (rr > 17.0 && rr < 18.5) {
        float ang = atan2(p.z, p.x);
        float y = sin(ang * 3.0 + u.time * 0.8) * 3.0;
        if (abs(p.y - y) < 0.8 && fract(ang * 9.549 + u.time * 0.3) > 0.35) {
            int band = int(fract(ang / 6.28318 + 0.5) * 31.0);
            v.col = pal(ang / 6.28318 + 0.5, u.hue);
            v.emit = 0.6 + 2.5 * spec(sp, band) * u.intensity;
            return true;
        }
    }
    return false;
}

// 5 · Voxel Rain — glowing columns falling to the beat.
static bool sceneRain(int3 ip, constant Uniforms& u, constant float* sp, thread Voxel& v) {
    float3 p = float3(ip);
    if (ip.y < 0) {
        v.col = float3(0.015, 0.015, 0.025);
        bool line = imod(ip.x, 8) == 0 || imod(ip.z, 8) == 0;
        v.emit = line ? 0.05 + u.beat * 0.8 * u.intensity : 0.0;
        if (line) v.col = pal(0.55, u.hue);
        return true;
    }
    if (ip.y > 44) return false;
    if ((ip.x & 1) == 1 || (ip.z & 1) == 1) return false;
    float2 c = p.xz;
    float r = hash21(c);
    if (r < 0.8) return false;
    int band = int(hash21(c + 3.1) * 31.0);
    float s = spec(sp, band);
    float speed = 8.0 + r * 14.0;
    float len = 3.0 + hash21(c + 9.7) * 9.0 + s * 8.0 * u.intensity;
    float head = 44.0 - fmod(u.time * speed + r * 300.0, 80.0);
    if (p.y > head || p.y < head - len) return false;
    float k = (head - p.y) / len;
    v.col = pal(r * 0.5 + 0.1, u.hue);
    v.emit = (p.y > head - 1.0 ? 3.0 : 1.1 * (1.0 - k)) * (0.4 + s * u.intensity);
    return true;
}

// 15 · Ripple Planet — the top of a small world made of glowing voxels. A swell
// rolls out from the middle, every beat sends a bright ring racing across the
// surface, and a halo hovers above, breathing with the bass.
static bool scenePlanet(int3 ip, constant Uniforms& u, constant float* sp, thread Voxel& v) {
    float3 p = float3(ip) + 0.5;
    float r = length(p.xz);

    // The halo: a tilted ring of light above the surface.
    if (p.y > 12.0) {
        float3 q = p - float3(0.0, 19.0, 0.0);
        float ct = cos(0.42), st = sin(0.42);
        q = float3(q.x, q.y * ct - q.z * st, q.y * st + q.z * ct);
        float ringR = 9.0 + 3.0 * u.bass * u.intensity;
        float d = length(float2(length(q.xz) - ringR, q.y));
        if (d < 1.25) {
            float ang = atan2(q.z, q.x);
            v.col = mix(u.glowA.rgb, float3(1.0), 0.35);
            v.emit = 1.4 + 2.5 * spec(sp, int(fract(ang / 6.28318 + 0.5) * 31.0)) * u.intensity + 2.0 * u.beat;
            return true;
        }
        // A few motes of light drifting up.
        if (p.y < 40.0 && r < 54.0 && hash31(floor(p + float3(0.0, floor(u.time * 2.0), 0.0))) > 0.9996) {
            v.col = mix(u.glowB.rgb, float3(1.0), 0.5);
            v.emit = 2.5;
            return true;
        }
        return false;
    }
    if (r > 58.0) return false;

    // The dome: the cap of a large sphere, so the horizon falls away.
    float R = 120.0;
    float ground = sqrt(max(R * R - r * r, 0.0)) - R;
    // A steady swell plus a ring sent out by each beat.
    float sinceBeat = -log(max(u.beat, 0.002)) / 5.5;
    float k = (r - sinceBeat * 42.0) / 3.5;
    float ring = exp(-k * k) * u.beat * 6.0 * u.intensity;
    float swell = sin(r * 0.33 - u.time * 2.0) * (0.6 + 2.6 * u.bass * u.intensity) * exp(-r * 0.025);
    float band = spec(sp, int(r / 58.0 * 31.0));
    float n = vnoise(p.xz * 0.11 + float2(u.time * 0.05, 0.0)) * 3.0;
    float h = ground + 4.0 + swell + ring + band * 4.0 * u.intensity + n;

    if (p.y > h || p.y < ground - 30.0) return false;
    // A few gaps make the surface read as a field of particles.
    if (p.y > h - 1.0 && hash31(p) < 0.10) return false;

    // Dark ground; only the crests of the swell and the beat ring light up.
    float crest = clamp(swell / 3.0, 0.0, 1.0);
    float glow = clamp(ring / max(4.0 * u.intensity, 0.1), 0.0, 1.0);
    v.col = mix(u.glowB.rgb, u.glowA.rgb, clamp(crest + glow, 0.0, 1.0)) * 0.22;
    bool top = p.y > h - 1.0;
    v.emit = top ? 0.6 + 5.0 * crest * crest + 9.0 * glow + 1.5 * band * u.intensity : 0.0;
    return true;
}

static bool voxelAt(int3 ip, constant Uniforms& u, constant float* sp, thread Voxel& v) {
    switch (u.scene) {
        case 0: return sceneCity(ip, u, sp, v);
        case 1: return sceneTerrain(ip, u, sp, v);
        case 2: return sceneSpectrum(ip, u, sp, v);
        case 3: return sceneTunnel(ip, u, sp, v);
        case 4: return sceneOrb(ip, u, sp, v);
        case 15: return scenePlanet(ip, u, sp, v);
        default: return sceneRain(ip, u, sp, v);
    }
}

// Camera position, look-at target, ceiling above which rays may stop, fog density.
static void camera(constant Uniforms& u, thread float3& ro, thread float3& ta,
                   thread float& yMax, thread float& fog) {
    float t = u.time;
    switch (u.scene) {
        case 15: {
            float a = t * 0.045;
            ro = float3(cos(a) * 74.0, 30.0 + sin(t * 0.07) * 5.0, sin(a) * 74.0);
            ta = float3(0.0, -2.0, 0.0);
            yMax = 44.0; fog = 0.010; break;
        }
        case 0:
            ro = float3(2.0 + sin(t * 0.21) * 1.2, 7.0 + sin(t * 0.13) * 2.0, t * 7.0);
            ta = ro + float3(sin(t * 0.17) * 3.0, -3.5, 20.0);
            yMax = 32.0; fog = 0.018; break;
        case 1:
            ro = float3(t * 5.0, 26.0 + sin(t * 0.1) * 4.0, t * 3.0);
            ta = ro + float3(18.0, -12.0, 14.0);
            yMax = 30.0; fog = 0.012; break;
        case 2: {
            float a = t * 0.12;
            ro = float3(cos(a) * 46.0, 20.0 + sin(t * 0.2) * 6.0, sin(a) * 46.0);
            ta = float3(0.0, 5.0, 0.0);
            yMax = 30.0; fog = 0.008; break;
        }
        case 3:
            ro = float3(sin(t * 0.31) * 2.5, cos(t * 0.27) * 2.5, t * 14.0);
            ta = ro + float3(sin(t * 0.2) * 3.0, cos(t * 0.23) * 2.0, 12.0);
            yMax = 20.0; fog = 0.03; break;
        case 4: {
            float a = t * 0.15;
            ro = float3(cos(a) * 40.0, 6.0 + sin(t * 0.17) * 9.0, sin(a) * 40.0);
            ta = float3(0.0, -1.0, 0.0);
            yMax = 22.0; fog = 0.009; break;
        }
        default:
            ro = float3(t * 2.0, 22.0, t * 3.5);
            ta = ro + float3(10.0, -9.0, 22.0);
            yMax = 45.0; fog = 0.014; break;
    }
}

static float3 sky(float3 rd, constant Uniforms& u) {
    float h = clamp(rd.y * 0.5 + 0.5, 0.0, 1.0);
    float3 c = mix(pal(0.05, u.hue) * 0.02, float3(0.001, 0.001, 0.003), smoothstep(0.42, 0.85, h));
    c += pal(0.6, u.hue) * 0.008 * u.level;
    if (u.scene == 15) {   // stars behind the planet
        float star = hash31(floor(rd * 420.0));
        c += step(0.9975, star) * 0.05 * (0.6 + 0.4 * sin(u.time * 2.0 + star * 60.0));
    }
    return c;
}

// ---------------------------------------------------------------- 2D backdrops

// 6 · Aura — near-black with soft coloured light bleeding in from the edges.
static float3 aura(float2 uv, constant Uniforms& u, constant float* sp) {
    float aspect = u.canvas.x / u.canvas.y;
    float3 col = float3(0.002, 0.002, 0.005);
    for (int i = 0; i < 5; i++) {
        float fi = float(i);
        float a = fi * 1.2566 + u.time * (0.04 + 0.015 * fi) + sin(u.time * 0.11 + fi) * 0.6;
        float2 p = float2(cos(a) * 0.75 * aspect, sin(a) * 0.72);
        float r = 0.28 + 0.08 * sin(u.time * 0.3 + fi * 2.0) + 0.18 * spec(sp, i * 6) * u.intensity;
        float d = length(uv - p);
        // Light in the lyric / album colours.
        float3 tint = mix(u.glowA.rgb, u.glowB.rgb, fract(fi * 0.37));
        col += tint * exp(-d * d / (r * r)) * (0.03 + 0.22 * u.bass * u.intensity);
    }
    float c = length(uv / float2(aspect * 0.5, 0.5));
    col *= smoothstep(0.35, 1.1, c);                       // keep the middle dark for text
    col += (hash21(uv * 731.0 + fract(u.time * 7.0) * 91.0) - 0.5) * 0.003; // film grain
    return max(col, 0.0);
}

// ---------------------------------------------------------------- edge glow

// Light flowing around the edges of each display, breathing with the music.
static float3 edgeGlow(float2 q, constant Uniforms& u) {
    if (u.glowParams.x <= 0.0) return float3(0);
    float aspect = u.viewRect.z / max(u.viewRect.w, 1.0);
    float2 p = float2(q.x * aspect, q.y);
    // Smooth minimum of the four edge distances, so corners round off.
    float k = 30.0;
    float e = -log(exp(-k * p.x) + exp(-k * (aspect - p.x)) + exp(-k * p.y) + exp(-k * (1.0 - p.y))) / k;
    e = max(e, 0.0);
    float width = 0.03 * u.glowParams.y * (1.0 + 0.7 * u.bass * u.intensity);
    float g = exp(-e / max(width, 0.002));

    float a = atan2(q.y - 0.5, (q.x - 0.5) * aspect) / 6.28318 + 0.5;
    float flow = 0.5 + 0.5 * sin((a * 2.0 - u.time * 0.08 * u.glowParams.z) * 6.28318);
    float3 c = mix(u.glowA.rgb, u.glowB.rgb, flow);
    float breathe = 0.5 + 0.6 * u.level + 0.6 * u.beat * u.intensity;
    float3 col = c * g * u.glowParams.x * breathe * 0.7;

    if (u.glowParams.w > 0.5) {
        float2 pp = p * 70.0 + float2(0.0, u.time * 0.6 * u.glowParams.z);
        float2 cell = floor(pp);
        float h = hash21(cell);
        float2 f = fract(pp) - 0.5;
        float twinkle = 0.5 + 0.5 * sin(u.time * (2.0 + h * 5.0) + h * 40.0);
        float spark = step(0.965, h) * smoothstep(0.3, 0.0, length(f)) * twinkle;
        col += mix(c, float3(1.0), 0.4) * spark * exp(-e / (width * 1.4)) * 1.6 * u.glowParams.x;
    }
    return col;
}

// ---------------------------------------------------------------- voxel renderer

static float3 renderVoxels(float2 uv, constant Uniforms& u, constant float* sp) {
    float3 ro, ta; float yMax, fog;
    camera(u, ro, ta, yMax, fog);
    float3 fw = normalize(ta - ro);
    float3 rt = normalize(cross(float3(0, 1, 0), fw));
    float3 up = cross(fw, rt);
    float focal = 1.25 - 0.06 * u.beat * u.intensity;   // little zoom punch on beats
    focal *= max(1.0, (u.canvas.x / u.canvas.y) / 2.4);  // keep spans from going fish-eye
    float3 rd = normalize(uv.x * rt + uv.y * up + focal * fw);
    rd = select(rd, float3(1e-5), abs(rd) < 1e-5);

    // Amanatides–Woo voxel traversal.
    int3 mp = int3(floor(ro));
    float3 dd = abs(1.0 / rd);
    float3 sg = sign(rd);
    int3 rs = int3(sg);
    float3 sd = (sg * (float3(mp) - ro) + sg * 0.5 + 0.5) * dd;
    bool3 m = bool3(false);
    Voxel vox; vox.col = float3(0); vox.emit = 0.0;
    bool hit = false;
    for (int i = 0; i < 220; i++) {
        if (voxelAt(mp, u, sp, vox)) { hit = true; break; }
        m = sd.xyz <= min(sd.yzx, sd.zxy);
        sd += select(float3(0), dd, m);
        mp += select(int3(0), rs, m);
        if ((float(mp.y) > yMax && rd.y > 0.0) || mp.y < -64) break;
    }

    float3 bg = sky(rd, u);
    float3 col = bg;
    if (hit) {
        float3 mf = select(float3(0), float3(1), m);
        float t = dot(sd - dd, mf);
        float3 n = -sg * mf;
        float3 hp = ro + rd * t;

        // Voxel edge outlines.
        float3 f = abs(fract(hp) - 0.5) * 2.0 * (1.0 - mf);
        float edge = smoothstep(0.82, 0.97, max(f.x, max(f.y, f.z)));

        float3 L = normalize(float3(0.45, 0.85, 0.3));
        float dif = clamp(dot(n, L), 0.0, 1.0);
        float amb = 0.10 + 0.06 * n.y;
        float side = 0.85 + 0.15 * abs(n.x);
        col = vox.col * (amb + dif * 0.45) * side;
        col *= 1.0 - edge * 0.45;
        col += vox.col * vox.emit * (1.0 + edge * 0.6);

        float fogAmt = 1.0 - exp(-t * fog);
        col = mix(col, bg, fogAmt);
    }
    col += pal(0.1, u.hue) * u.beat * 0.05 * u.intensity;
    return col * (1.0 - 0.45 * u.dim);
}

// ---------------------------------------------------------------- smooth scenes

static float fbm2(float2 p) {
    float v = 0.0, a = 0.5;
    for (int i = 0; i < 5; i++) {
        v += a * vnoise(p);
        p = p * 2.03 + float2(1.7, 9.2);
        a *= 0.5;
    }
    return v;
}

// 8 · Silk — slow folds of coloured fabric, rippling with the mids.
static float3 silk(float2 uv, constant Uniforms& u, constant float* sp) {
    float t = u.time * 0.045;
    float2 p = uv * 1.1;
    float2 q = float2(fbm2(p + float2(0.0, t)), fbm2(p + float2(5.2, 1.3) - t));
    float2 r = float2(fbm2(p + 3.0 * q + float2(1.7, 9.2) + t * 1.5 + u.bass * 0.25 * u.intensity),
                      fbm2(p + 3.0 * q + float2(8.3, 2.8) - t));
    float f = fbm2(p + 3.0 * r);
    float3 col = mix(u.glowB.rgb, u.glowA.rgb, smoothstep(0.25, 0.75, r.x)) * (f * f * 0.55);
    float folds = pow(abs(sin(f * 11.0 + t * 5.0)), 16.0);
    col += mix(u.glowA.rgb, float3(1.0), 0.35) * folds * (0.04 + 0.22 * u.mid * u.intensity);
    col *= 0.45 + 0.55 * smoothstep(0.05, 0.8, length(uv));
    col += u.glowA.rgb * u.beat * 0.03 * u.intensity;
    return max(col, 0.0);
}

// 9 · Liquid — glossy blobs that merge and split, swelling with the music.
static float liquidMap(float3 p, constant Uniforms& u, constant float* sp) {
    float d = 1000.0;
    for (int i = 0; i < 4; i++) {
        float fi = float(i);
        float3 c = float3(sin(u.time * 0.29 + fi * 1.7) * 0.95,
                          cos(u.time * 0.23 + fi * 2.3) * 0.45,
                          sin(u.time * 0.17 + fi * 4.1) * 0.4);
        float rad = 0.4 + 0.12 * spec(sp, i * 7 + 2) * u.intensity + 0.05 * u.bass;
        float sd = length(p - c) - rad;
        float h = clamp(0.5 + 0.5 * (sd - d) / 0.5, 0.0, 1.0);
        d = mix(sd, d, h) - 0.5 * h * (1.0 - h);
    }
    return d;
}

static float3 liquid(float2 uv, constant Uniforms& u, constant float* sp) {
    float3 ro = float3(0.0, 0.0, 3.2);
    float3 rd = normalize(float3(uv, -1.6));
    float3 bg = mix(u.glowB.rgb, u.glowA.rgb, 0.5) * 0.012 * (1.2 - length(uv));
    float t = 0.0;
    bool hit = false;
    for (int i = 0; i < 72; i++) {
        float d = liquidMap(ro + rd * t, u, sp);
        if (d < 0.002) { hit = true; break; }
        t += d;
        if (t > 8.0) break;
    }
    if (!hit) return max(bg, 0.0);
    float3 p = ro + rd * t;
    float2 e = float2(0.002, 0.0);
    float3 n = normalize(float3(liquidMap(p + e.xyy, u, sp) - liquidMap(p - e.xyy, u, sp),
                                liquidMap(p + e.yxy, u, sp) - liquidMap(p - e.yxy, u, sp),
                                liquidMap(p + e.yyx, u, sp) - liquidMap(p - e.yyx, u, sp)));
    float3 rf = reflect(rd, n);
    float3 env = u.glowA.rgb * pow(max(0.0, dot(rf, normalize(float3(-0.6, 0.6, 0.5)))), 5.0) * 1.4
               + u.glowB.rgb * pow(max(0.0, dot(rf, normalize(float3(0.7, -0.3, 0.6)))), 4.0)
               + float3(1.0) * pow(max(0.0, rf.y), 20.0) * 0.7;
    float fres = pow(1.0 - max(0.0, dot(n, -rd)), 3.0);
    float3 body = mix(u.glowB.rgb, u.glowA.rgb, 0.5 + 0.5 * n.y) * 0.07;   // coloured glass
    float3 col = body + env * (0.55 + 0.9 * fres) + u.glowA.rgb * fres * 0.08;
    return col * (1.0 + 0.3 * u.beat * u.intensity);
}

// 10 · Bokeh — out-of-focus city lights drifting past, pulsing with the spectrum.
static float3 bokeh(float2 uv, constant Uniforms& u, constant float* sp) {
    float3 col = float3(0.003, 0.003, 0.006);
    for (int l = 0; l < 3; l++) {
        float fl = float(l);
        float2 p = uv * (2.5 + fl * 1.8) + float2(u.time * 0.025 * (1.0 + fl), -u.time * 0.04 * (1.0 + fl * 0.5)) + fl * 11.3;
        float2 id = floor(p);
        float2 f = fract(p) - 0.5;
        float h = hash21(id + fl * 17.0);
        if (h < 0.45) continue;
        float2 o = (float2(hash21(id + 3.1), hash21(id + 7.7)) - 0.5) * 0.3;
        float rad = (0.12 + 0.15 * hash21(id + 1.3)) * min(1.25, 1.0 + 0.25 * spec(sp, int(h * 31.0)) * u.intensity);
        float d = length(f - o);
        float disc = smoothstep(rad, rad * 0.88, d) * (0.65 + 0.35 * smoothstep(rad * 0.4, rad, d));
        float3 tint = mix(u.glowA.rgb, u.glowB.rgb, hash21(id + 9.0));
        col += tint * disc * (0.05 + 0.14 * u.bass * u.intensity) / (1.0 + fl * 0.5);
    }
    return col;
}

// 11 · Aurora — curtains of light waving over a starry sky.
static float3 aurora(float2 uv, constant Uniforms& u, constant float* sp) {
    float3 col = mix(float3(0.001, 0.002, 0.006), float3(0.004, 0.006, 0.02), clamp(uv.y + 0.5, 0.0, 1.0));
    float star = hash21(floor(uv * 320.0));
    col += step(0.997, star) * 0.03 * (0.6 + 0.4 * sin(u.time * 2.0 + star * 50.0));
    for (int i = 0; i < 4; i++) {
        float fi = float(i);
        float x = uv.x * (1.1 + fi * 0.3) + u.time * 0.03 * (1.0 + fi * 0.4);
        float wave = 0.14 * sin(x * 2.0 + fi * 1.3) + 0.12 * vnoise(float2(x * 1.4, fi * 3.0 + u.time * 0.08));
        float y = uv.y - (-0.05 + fi * 0.09) - wave;
        float band = exp(-max(y, 0.0) * 3.5 - max(-y, 0.0) * 35.0);
        float rays = 0.55 + 0.45 * vnoise(float2(x * 28.0, u.time * 0.35 + fi * 7.0));
        float3 tint = mix(u.glowA.rgb, u.glowB.rgb, fi / 3.0);
        col += tint * band * rays * (0.035 + 0.16 * spec(sp, 4 + i * 6) * u.intensity);
    }
    return col;
}

// 12 · Waves — glowing lines, each one riding a band of the spectrum.
static float3 waves(float2 uv, constant Uniforms& u, constant float* sp) {
    float3 col = float3(0.002, 0.002, 0.005);
    for (int i = 0; i < 7; i++) {
        float fi = float(i);
        float amp = 0.05 + 0.18 * spec(sp, 3 + i * 4) * u.intensity;
        float y = sin(uv.x * (2.0 + fi * 0.35) + u.time * (0.6 + fi * 0.13) + fi * 1.1) * amp
                + sin(uv.x * 5.3 - u.time * 0.9 + fi) * amp * 0.35
                + (fi - 3.0) * 0.06;
        float d = abs(uv.y - y);
        float3 tint = mix(u.glowA.rgb, u.glowB.rgb, fi / 6.0);
        col += tint * (0.004 / (d + 0.003)) * 0.16 * (0.6 + 0.6 * u.level);
    }
    return col;
}

// 13 · Nebula — slow coloured gas clouds in deep space.
static float3 nebula(float2 uv, constant Uniforms& u, constant float* sp) {
    float t = u.time * 0.015;
    float2 p = uv * 1.3 + float2(t, t * 0.4);
    float n = fbm2(p * 1.5 + fbm2(p * 2.0 - t) * 1.2);
    float n2 = fbm2(p * 3.0 + 7.0);
    float3 col = mix(u.glowB.rgb, u.glowA.rgb, n2) * pow(n, 2.4) * (0.6 + 0.6 * u.bass * u.intensity);
    float star = hash21(floor(uv * 400.0));
    col += step(0.996, star) * 0.05 * (0.5 + 0.5 * sin(u.time * 3.0 + star * 80.0));
    return col;
}

// 14 · Album Glow — the song's cover art, huge, blurred and slowly turning.
static float3 albumGlow(float2 uv, constant Uniforms& u, texture2d<float> art) {
    constexpr sampler sm(filter::linear, mip_filter::linear, address::mirrored_repeat);
    float a = u.time * 0.02;
    float2 p = float2(cos(a) * uv.x - sin(a) * uv.y, sin(a) * uv.x + cos(a) * uv.y);
    float zoom = 0.55 - 0.04 * u.bass * u.intensity;
    float3 soft = art.sample(sm, p * zoom + 0.5, level(5.0)).rgb;
    float3 mid = art.sample(sm, uv * 0.8 + 0.5, level(3.0)).rgb;
    float3 col = mix(soft, mid, 0.25);
    col = col * col * 0.45 * (0.85 + 0.3 * u.bass * u.intensity);
    col *= 0.55 + 0.45 * smoothstep(0.0, 0.8, length(uv));
    return col;
}

// 16 · Kaleidoscope — bands of slowly warping colour folded into a six-point
// star, like contour lines on a map. The bass pulls it in.
static float3 kaleido(float2 uv, constant Uniforms& u, constant float* sp) {
    float t = u.time * 0.05;
    float r = length(uv);
    float seg = 6.28318 / 6.0;
    float a = atan2(uv.y, uv.x) + t * 0.5;
    a = a - seg * floor(a / seg);
    a = abs(a - seg * 0.5);
    float2 p = float2(cos(a), sin(a)) * r * (1.6 - 0.3 * u.bass * u.intensity);
    float f = fbm2(p * 1.4 + float2(t, -t * 0.7) + fbm2(p * 2.1 - t) * 0.9) + r * 0.8;
    float x = f * 9.0 - u.time * 0.2;
    float stripe = fract(x);
    float edge = smoothstep(0.0, 0.07, stripe) * smoothstep(1.0, 0.93, stripe);
    float odd = abs(x - 2.0 * floor(x * 0.5)) >= 1.0 ? 1.0 : 0.0;
    float3 deep = u.glowA.rgb * 0.45 + 0.004;
    float3 light = mix(float3(0.85, 0.80, 0.74), u.glowB.rgb, 0.2) * 0.7;
    float3 col = mix(deep, light, odd);
    col *= 0.35 + 0.65 * edge;                                     // fine lines between bands
    col *= 0.85 + 0.3 * spec(sp, int(fract(f) * 31.0)) * u.intensity;
    col += u.glowA.rgb * u.beat * 0.06 * u.intensity;
    return col;
}

// 17 · Vortex — a whirlpool of colour pulled towards a dark eye.
static float3 vortex(float2 uv, constant Uniforms& u, constant float* sp) {
    float r = length(uv) + 1e-3;
    float t = u.time * 0.08;
    float twist = atan2(uv.y, uv.x) + 1.4 / (r + 0.25) + t * 2.0 + u.bass * 0.5 * u.intensity;
    float lr = log(r);
    float2 p = float2(cos(twist), sin(twist)) * 1.5 + float2(lr * 1.3 - t * 2.5, lr * 0.7);
    float n = fbm2(p * 1.4 + fbm2(p * 2.2 + t) * 0.9);
    float3 col = mix(u.glowB.rgb, u.glowA.rgb, smoothstep(0.3, 0.75, n)) * pow(n, 1.6) * 1.4;
    float streak = pow(abs(sin(twist * 3.0 + n * 6.0)), 18.0) * (0.15 + 0.6 * u.mid * u.intensity);
    col += mix(u.glowA.rgb, float3(1.0), 0.5) * streak * n;
    col *= smoothstep(0.02, 0.3, r);                               // the dark eye
    col += u.glowA.rgb * u.beat * 0.05 * u.intensity * exp(-r * 2.0);
    return max(col, 0.0);
}

fragment float4 fmain(VOut in [[stage_in]],
                      constant Uniforms& u [[buffer(0)]],
                      constant float* sp [[buffer(1)]],
                      texture2d<float> art [[texture(0)]]) {
    // Position on the (possibly multi-display) canvas.
    float2 g = u.viewRect.xy + in.uv * u.viewRect.zw;
    float2 uv = (g - 0.5 * u.canvas) / u.canvas.y;

    float3 col;
    if (u.scene == 6) col = aura(uv, u, sp);
    else if (u.scene == 8) col = silk(uv, u, sp);
    else if (u.scene == 9) col = liquid(uv, u, sp);
    else if (u.scene == 10) col = bokeh(uv, u, sp);
    else if (u.scene == 11) col = aurora(uv, u, sp);
    else if (u.scene == 12) col = waves(uv, u, sp);
    else if (u.scene == 13) col = nebula(uv, u, sp);
    else if (u.scene == 14) col = albumGlow(uv, u, art);
    else if (u.scene == 16) col = kaleido(uv, u, sp);
    else if (u.scene == 17) col = vortex(uv, u, sp);
    else col = renderVoxels(uv, u, sp);

    // Vignette, tonemap, gamma.
    float2 q = in.uv;
    bool voxels = u.scene < 6 || u.scene == 15;
    if (!voxels) col *= 1.0 - 0.3 * u.dim;        // a little darker behind lyrics
    col *= u.pad;                                 // background brightness setting
    if (voxels) col *= 0.55 + 0.45 * pow(16.0 * q.x * q.y * (1.0 - q.x) * (1.0 - q.y), 0.2);
    col += edgeGlow(q, u);
    col = 1.0 - exp(-col * 1.6);
    col = pow(max(col, 0.0), float3(1.0 / 2.2));
    col *= u.fade;
    return float4(col, 1.0);
}
"""#

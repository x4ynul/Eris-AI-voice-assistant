"""The same orb as Sources/OrbShader.swift, in GLSL. Compiled by the graphics driver when the app starts."""

VERTEX = """#version 330 core
out vec2 uv;
void main() {
    uv = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2) * 2.0 - 1.0;
    gl_Position = vec4(uv, 0.0, 1.0);
}
"""

FRAGMENT = """#version 330 core
uniform vec4 motion; // time, spin, energy, appear
uniform vec4 color;
in vec2 uv;
out vec4 result;

float hash(vec3 p) { p = fract(p * 0.3183 + 0.1); p *= 17.0; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }

float noise(vec3 p) {
    vec3 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(mix(hash(i), hash(i + vec3(1,0,0)), f.x), mix(hash(i + vec3(0,1,0)), hash(i + vec3(1,1,0)), f.x), f.y),
               mix(mix(hash(i + vec3(0,0,1)), hash(i + vec3(1,0,1)), f.x), mix(hash(i + vec3(0,1,1)), hash(i + vec3(1,1,1)), f.x), f.y), f.z);
}

mat2 turn(float a) { float c = cos(a), s = sin(a); return mat2(c, -s, s, c); }

// Gyroscope rings, each tumbling on its own axis.
vec3 toRing(vec3 p, int i, float spin) {
    if (i == 0) { p.yz = turn(1.05 + 0.25 * sin(spin * 0.31)) * p.yz; p.xz = turn(spin * 0.23) * p.xz; p.xy = turn(spin * 0.35) * p.xy; }
    else if (i == 1) { p.xz = turn(0.9 + spin * 0.41) * p.xz; p.yz = turn(0.5 + 0.3 * sin(spin * 0.27)) * p.yz; p.xy = turn(-spin * 0.6) * p.xy; }
    else { p.yz = turn(spin * 0.63) * p.yz; p.xz = turn(0.7 + spin * 0.2) * p.xz; p.xy = turn(spin * 0.9) * p.xy; }
    return p;
}

const float radii[3] = float[3](1.06, 0.86, 0.68);
const float widths[3] = float[3](0.085, 0.07, 0.055);
const float plates[3] = float[3](12.0, 9.0, 6.0);

float ring(vec3 q, int i, float appear) {
    float R = radii[i] * mix(0.35, 1.0, appear);
    float r = length(q.xy);
    // Far away, the distance to the whole band is enough and much cheaper.
    float band = length(max(abs(vec2(r - R, q.z)) - vec2(0.035, widths[i] + 0.01), 0.0));
    if (band > 0.05) return band;
    float a = atan(q.y, q.x);
    float cell = (fract(a / 6.28318 * plates[i]) - 0.5) * 6.28318 / plates[i] * r; // distance along a plate
    float edge = 3.14159 / plates[i] * R - 0.022;
    float inset = step(0.35, fract(a / 6.28318 * plates[i] * 2.0)) * 0.012;
    vec3 d = abs(vec3(r - R, q.z, cell)) - vec3(0.026 - inset * 0.6, widths[i] - inset, edge);
    float plate = length(max(d, 0.0)) + min(max(d.x, max(d.y, d.z)), 0.0) - 0.007;
    vec2 rail = vec2(r - R, abs(q.z) - widths[i] * 0.55);
    return min(plate, length(rail) - 0.011); // rails join the plates
}

mat3 rings[3]; // each ring's rotation, worked out once instead of at every step

vec2 scene(vec3 p, float appear) {
    vec2 best = vec2(10.0, 0.0);
    for (int i = 0; i < 3; i++) {
        float d = ring(rings[i] * p, i, appear);
        if (d < best.x) best = vec2(d, float(i));
    }
    return best;
}

void main() {
    float time = motion.x, spin = motion.y, energy = motion.z, appear = motion.w;
    vec3 tint = color.rgb;
    vec3 hot = mix(tint, vec3(1), 0.75);
    vec3 ro = vec3(0, 0, -4.4), rd = normalize(vec3(uv, 2.75));
    float nearest = length(cross(ro, rd)); // how close this ray passes to the centre

    for (int i = 0; i < 3; i++) rings[i] = mat3(toRing(vec3(1,0,0), i, spin), toRing(vec3(0,1,0), i, spin), toRing(vec3(0,0,1), i, spin));

    float t = 3.1, hit = 0.0; int id = 0;
    if (nearest < 1.25) {
        for (int i = 0; i < 72 && t < 5.8; i++) {
            vec2 s = scene(ro + rd * t, appear);
            if (s.x < 0.0025) { hit = 1.0; id = int(s.y); break; }
            t += s.x * 0.8;
        }
    }

    vec3 light = vec3(0);
    if (hit > 0.0) {
        vec3 p = ro + rd * t;
        vec2 e = vec2(0.002, 0);
        float base = scene(p, appear).x;
        vec3 n = normalize(vec3(scene(p + e.xyy, appear).x, scene(p + e.yxy, appear).x, scene(p + e.yyx, appear).x) - base);
        vec3 inward = -normalize(p), key = normalize(vec3(-0.5, 0.9, -0.8));
        float brushed = 0.8 + 0.4 * noise(rings[id] * p * vec3(18, 18, 140));
        vec3 metal = vec3(0.30, 0.33, 0.37) * brushed;
        light += metal * (0.10 + 0.55 * max(dot(n, key), 0.0));
        light += vec3(0.9, 0.95, 1) * pow(max(dot(reflect(rd, n), key), 0.0), 28.0) * 0.8;
        light += metal * tint * max(dot(n, inward), 0.0) * (2.2 + 5.0 * energy) / (0.4 + dot(p, p)); // lit by the core
        light += tint * pow(1.0 - max(dot(n, -rd), 0.0), 3.0) * 0.45;
        // Current running round the seam of each ring.
        vec3 q = rings[id] * p;
        float a = atan(q.y, q.x);
        float seam = smoothstep(0.011, 0.003, abs(q.z));
        float pulse = pow(0.5 + 0.5 * sin(a * (2.0 + float(id)) - time * (1.6 + float(id)) * 1.4), 5.0);
        light += hot * seam * (0.35 + 2.2 * pulse * (0.5 + energy));
    }

    // Plasma core: filaments inside a sphere that swells with the voice.
    float R = (0.40 + 0.13 * energy) * (0.4 + 0.6 * appear);
    vec3 plasma = vec3(0);
    if (nearest < R * 1.3) {
        float mid = -dot(ro, rd), reach = sqrt(max(R * R * 1.69 - nearest * nearest, 0.0));
        float stepSize = reach * 2.0 / 22.0, x = mid - reach + stepSize * hash(vec3(gl_FragCoord.xy, 1));
        for (int i = 0; i < 22 && (hit < 0.5 || x < t); i++, x += stepSize) {
            vec3 p = ro + rd * x;
            p.xz = turn(time * 0.35) * p.xz;
            vec3 w = p * 4.2 + vec3(0, -time * 0.5, time * 0.25);
            float n = noise(w + 1.6 * noise(w * 1.3 + time * 0.4)) * 0.65 + noise(w * 2.7 - time * 0.6) * 0.35;
            float filament = pow(1.0 - abs(2.0 * n - 1.0), 7.0);
            float d = length(p) / R;
            float shell = 1.0 - smoothstep(0.55, 1.0 + 0.3 * (n - 0.35), d);
            plasma += (tint * filament * 8.0 + tint * 0.4 + hot * 3.0 * exp(-d * d * 14.0)) * shell * stepSize * (1.0 + 1.4 * energy);
        }
    }
    light += plasma * 1.1;

    // Sparks drifting around the rings.
    for (int i = 0; i < 14; i++) {
        float k = float(i), a = k * 2.4 + time * (0.18 + 0.05 * mod(k, 4.0)) + spin * 0.15;
        vec3 s = vec3(cos(a), sin(a * 0.7 + k), sin(a)) * (0.95 + 0.28 * sin(k * 1.7 + time * 0.3)) * appear;
        vec2 q = uv - s.xy * 2.75 / (s.z + 4.4);
        light += hot * 0.00011 * (1.0 + energy * 2.0) / (dot(q, q) + 0.00006) * (hit > 0.0 && s.z > ro.z + t ? 0.0 : 0.5);
    }

    float breathe = 0.85 + 0.15 * sin(time * 1.3);
    float edge = 1.0 - smoothstep(0.72, 1.0, length(uv)); // fade out before the window's edge
    float halo = (0.30 * exp(-nearest * 1.7) + 0.5 * exp(-nearest * nearest * 5.0)) * (0.5 + 1.1 * energy) * breathe;
    light += tint * halo;
    light = 1.0 - exp(-light * 1.35);
    float shade = 0.62 * (1.0 - smoothstep(0.35, 1.35, nearest)); // darkens a bright desktop so the glow reads
    float alpha = max(max(hit, shade), max(light.r, max(light.g, light.b)));
    result = vec4(light, alpha) * edge * smoothstep(0.0, 0.25, appear);
}
"""

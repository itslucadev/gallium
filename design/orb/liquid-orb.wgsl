// Liquid Orb: 3D Spherical-Harmonic Displaced Droplet (raymarched SDF)
// Reproduces a cohesive viscous amber/honey liquid sphere with smooth rolling edge lobes,
// flat glowing golden-orange core, dark burnt-amber refractive rim folds,
// creamy top-left studio highlight + bottom caustic focus, and 2x2 RGSS antialiasing.

struct Uniforms {
    time: f32,
    resolution: vec2f,
    pulse: f32,
}
@group(0) @binding(0) var<uniform> u: Uniforms;

fn rotY(p: vec3f, a: f32) -> vec3f {
    let c = cos(a);
    let s = sin(a);
    return vec3f(c * p.x + s * p.z, p.y, -s * p.x + c * p.z);
}

fn rotX(p: vec3f, a: f32) -> vec3f {
    let c = cos(a);
    let s = sin(a);
    return vec3f(p.x, c * p.y - s * p.z, s * p.y + c * p.z);
}

// Single cohesive droplet with low-order spherical harmonic displacement (l=2, 3, 4)
// so it never pinches or splits, keeping a broad glowing center and 3-5 organic rolling edge lobes.
fn mapOrb(pos: vec3f, t: f32) -> f32 {
    let speed = 1.0 + u.pulse * 0.65;
    let time = t * speed;

    var q = rotY(pos, time * 0.54);
    q = rotX(q, sin(time * 0.42) * 0.36);

    let r = length(q);
    let n = q / max(r, 0.0001);

    // 5 non-collinear lobe directions on the unit sphere
    let d1 = vec3f( 0.57735,  0.57735,  0.57735);
    let d2 = vec3f(-0.68819,  0.52573, -0.50000);
    let d3 = vec3f( 0.30902, -0.80902,  0.50000);
    let d4 = vec3f(-0.42533, -0.30902, -0.85065);
    let d5 = vec3f( 0.85065, -0.16246, -0.50000);

    let w1 = sin(dot(n, d1) * 3.2 + time * 1.45);
    let w2 = cos(dot(n, d2) * 3.6 - time * 1.25);
    let w3 = sin(dot(n, d3) * 2.9 + time * 1.65 + 1.4);
    let w4 = cos(dot(n, d4) * 3.9 + time * 1.12 + 2.7);
    let w5 = sin(dot(n, d5) * 3.4 - time * 1.52 + 0.8);

    let amp = 1.0 + u.pulse * 0.25;
    let disp = (w1 * 0.068 + w2 * 0.060 + w3 * 0.056 + w4 * 0.046 + w5 * 0.044) * amp;

    return (r - (0.74 + disp)) * 0.78;
}

fn calcNormal(p: vec3f, t: f32) -> vec3f {
    let e = vec2f(0.0025, -0.0025);
    return normalize(
        e.xyy * mapOrb(p + e.xyy, t) +
        e.yyx * mapOrb(p + e.yyx, t) +
        e.yxy * mapOrb(p + e.yxy, t) +
        e.xxx * mapOrb(p + e.xxx, t)
    );
}

// Shade one supersampled ray in premultiplied RGBA
fn renderSample(uv: vec2f, t: f32) -> vec4f {
    let ro = vec3f(0.0, 0.0, 2.25);
    let rd = normalize(vec3f(uv * 1.18, -1.0));

    var dist = 0.8;
    var minDist = 100.0;
    var hit = false;

    for (var i = 0; i < 38; i = i + 1) {
        let p = ro + rd * dist;
        let d = mapOrb(p, t);
        minDist = min(minDist, d);
        if d < 0.0015 {
            hit = true;
            break;
        }
        dist += d;
        if dist > 3.5 {
            break;
        }
    }

    // Soft warm ambient halo right at the droplet boundary
    let outerGlow = exp(-max(minDist, 0.0) * 20.0) * 0.14;
    var col = vec3f(1.0, 0.60, 0.12) * outerGlow;
    var alpha = outerGlow * 0.40;

    if hit {
        let p = ro + rd * dist;
        let n = calcNormal(p, t);
        let v = -rd;
        let ndotv = clamp(dot(n, v), 0.0, 1.0);

        // Screen-space radial position on the droplet (0 at center, ~1 at silhouette)
        let r2d = clamp(length(p.xy) / 0.76, 0.0, 1.2);

        // 1. Deep, warm honey-amber core (rich dark-orange saturation)
        let centerGrad = clamp(n.y * 0.35 - n.x * 0.25 + 0.5, 0.0, 1.0);
        let coreColor = mix(vec3f(0.89, 0.38, 0.02), vec3f(0.97, 0.54, 0.08), centerGrad);
        var orbCol = coreColor;

        // 2. Rim zone mask: keeps the central 55% calm & translucent, concentrating refraction at the rim
        let rimZone = smoothstep(0.28, 0.75, r2d);
        let grazing = 1.0 - ndotv;

        // 3. Characteristic dark burnt-amber / deep honey refractive fold inside the rim lobes
        let foldBand = smoothstep(0.76, 0.22, ndotv) * smoothstep(0.02, 0.32, ndotv);
        let foldPattern = 0.5 + 0.5 * sin(dot(n, vec3f(4.4, 3.8, -3.0)) + t * 1.5);
        let topLeftAccent = clamp(-n.x * 0.35 + n.y * 0.65 + 0.4, 0.0, 1.0);
        let foldStrength = foldBand * rimZone * (0.40 + 0.60 * foldPattern) * (0.55 + 0.45 * topLeftAccent);
        orbCol = mix(orbCol, vec3f(0.44, 0.09, 0.005), clamp(foldStrength * 1.38, 0.0, 0.92));

        // 4. Subtle warm amber-gold internal caustic accent (preserves the deep honey-orange tone)
        let causticLower = clamp(-n.y * 0.65 + n.x * 0.25 + 0.45, 0.0, 1.0);
        let causticBand = smoothstep(0.22, 0.74, grazing) * (0.40 + 0.60 * causticLower);
        orbCol = mix(orbCol, vec3f(0.98, 0.64, 0.10), causticBand * rimZone * 0.32);

        // 5. Restrained top-left soft specular & subtle lower-center warm sheen
        let lKey = normalize(vec3f(-0.48, 0.62, 0.62));
        let hKey = normalize(lKey + v);
        let specKey = pow(max(dot(n, hKey), 0.0), 26.0) * (0.18 + 0.32 * rimZone);
        let specKeyTight = pow(max(dot(n, hKey), 0.0), 60.0) * 0.38;

        let lCaustic = normalize(vec3f(0.08, -0.74, 0.67));
        let hCaustic = normalize(lCaustic + v);
        let specCaustic = pow(max(dot(n, hCaustic), 0.0), 22.0) * (0.12 + 0.28 * rimZone);

        orbCol += vec3f(1.0, 0.90, 0.68) * (specKey + specKeyTight);
        orbCol += vec3f(1.0, 0.78, 0.32) * specCaustic;

        // 6. Outer glassy warm amber Fresnel edge highlight
        let fresnel = pow(grazing, 3.8);
        orbCol = mix(orbCol, vec3f(0.98, 0.68, 0.22), fresnel * 0.35);

        // Gentle filmic highlight roll-off
        orbCol = orbCol / (vec3f(1.0) + max(orbCol - vec3f(0.65), vec3f(0.0)) * 0.48);
        orbCol = clamp(orbCol, vec3f(0.0), vec3f(1.0));

        let edgeCov = smoothstep(0.0, 0.09, ndotv);
        col = mix(col, orbCol, edgeCov);
        alpha = max(alpha, edgeCov);
    }

    let a = clamp(alpha, 0.0, 1.0);
    return vec4f(col * a, a);
}

@fragment
fn main(@builtin(position) pixel: vec4f) -> @location(0) vec4f {
    let minRes = min(u.resolution.x, u.resolution.y);
    let t = u.time;

    // 2x2 rotated-grid supersampling (RGSS) for smooth edges
    let offsets = array<vec2f, 4>(
        vec2f(-0.375, -0.125),
        vec2f( 0.125, -0.375),
        vec2f(-0.125,  0.375),
        vec2f( 0.375,  0.125)
    );

    var acc = vec4f(0.0);
    for (var s = 0; s < 4; s = s + 1) {
        let p = pixel.xy + offsets[s];
        let uv = (vec2f(p.x, u.resolution.y - p.y) - 0.5 * u.resolution) / minRes;
        acc += renderSample(uv, t);
    }
    return acc * 0.25;
}

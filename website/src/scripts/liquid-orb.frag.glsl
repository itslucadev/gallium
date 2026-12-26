#version 300 es
// WebGL port of design/orb/liquid-orb.wgsl, the original orb. Same shape, colours and motion.
// Two changes save GPU time without changing the picture: the rotation is computed once per frame
// on the CPU, and rays that miss the droplet and its halo stop before the march. Two change it on
// purpose: rays march up to 96 steps instead of 38, which removes stray slivers at the rim, and the
// soft edge fades only against the page, not where a lobe overlaps the droplet itself.
precision highp float;

uniform float uTime;
uniform float uPhase;
uniform float uPulse;
uniform vec2 uResolution;
uniform mat3 uRotation;

out vec4 fragColor;

const vec3 D1 = vec3(0.57735, 0.57735, 0.57735);
const vec3 D2 = vec3(-0.68819, 0.52573, -0.50000);
const vec3 D3 = vec3(0.30902, -0.80902, 0.50000);
const vec3 D4 = vec3(-0.42533, -0.30902, -0.85065);
const vec3 D5 = vec3(0.85065, -0.16246, -0.50000);

// Farthest reach of droplet plus visible halo, squared.
const float BOUND_SQUARED = 1.96;

float mapOrb(vec3 pos) {
  vec3 q = uRotation * pos;
  float r = length(q);
  vec3 n = q / max(r, 0.0001);

  float w1 = sin(dot(n, D1) * 3.2 + uPhase * 1.45);
  float w2 = cos(dot(n, D2) * 3.6 - uPhase * 1.25);
  float w3 = sin(dot(n, D3) * 2.9 + uPhase * 1.65 + 1.4);
  float w4 = cos(dot(n, D4) * 3.9 + uPhase * 1.12 + 2.7);
  float w5 = sin(dot(n, D5) * 3.4 - uPhase * 1.52 + 0.8);

  float amp = 1.0 + uPulse * 0.25;
  float disp = (w1 * 0.068 + w2 * 0.060 + w3 * 0.056 + w4 * 0.046 + w5 * 0.044) * amp;

  return (r - (0.74 + disp)) * 0.78;
}

vec3 calcNormal(vec3 p) {
  vec2 e = vec2(0.0025, -0.0025);
  return normalize(
    e.xyy * mapOrb(p + e.xyy) +
    e.yyx * mapOrb(p + e.yyx) +
    e.yxy * mapOrb(p + e.yxy) +
    e.xxx * mapOrb(p + e.xxx)
  );
}

// Whether another lobe lies behind the one the ray has just grazed.
bool hitsAgain(vec3 ro, vec3 rd, float dist) {
  bool isOutside = false;
  for (int i = 0; i < 48; i++) {
    dist += 0.012;
    float d = mapOrb(ro + rd * dist);
    if (isOutside && d < 0.0015) {
      return true;
    }
    if (d > 0.004) {
      isOutside = true;
      dist += d;
    }
    if (dist > 3.5) {
      return false;
    }
  }
  return true;
}

vec4 renderSample(vec2 uv) {
  vec3 ro = vec3(0.0, 0.0, 2.25);
  vec3 rd = normalize(vec3(uv * 1.18, -1.0));

  float along = dot(ro, rd);
  if (dot(ro, ro) - along * along > BOUND_SQUARED) {
    return vec4(0.0);
  }

  float dist = 0.8;
  float minDist = 100.0;
  bool hit = false;

  for (int i = 0; i < 96; i++) {
    float d = mapOrb(ro + rd * dist);
    minDist = min(minDist, d);
    if (d < 0.0015) {
      hit = true;
      break;
    }
    dist += d;
    if (dist > 3.5) {
      break;
    }
  }

  // A ray that is still creeping along the surface after all steps has grazed it.
  hit = hit || (dist <= 3.5 && minDist < 0.01);

  float outerGlow = exp(-max(minDist, 0.0) * 20.0) * 0.14;
  vec3 col = vec3(1.0, 0.60, 0.12) * outerGlow;
  float alpha = outerGlow * 0.40;

  if (hit) {
    vec3 p = ro + rd * dist;
    vec3 n = calcNormal(p);
    vec3 v = -rd;
    float ndotv = clamp(dot(n, v), 0.0, 1.0);
    float r2d = clamp(length(p.xy) / 0.76, 0.0, 1.2);

    // Honey-amber core
    float centerGrad = clamp(n.y * 0.35 - n.x * 0.25 + 0.5, 0.0, 1.0);
    vec3 orbCol = mix(vec3(0.89, 0.38, 0.02), vec3(0.97, 0.54, 0.08), centerGrad);

    // Refraction gathers at the rim
    float rimZone = smoothstep(0.28, 0.75, r2d);
    float grazing = 1.0 - ndotv;

    // Dark burnt-amber fold inside the rim lobes. The original calls smoothstep with falling
    // edges, which GLSL leaves undefined, so the first one is written as its mirror image.
    float foldBand = (1.0 - smoothstep(0.22, 0.76, ndotv)) * smoothstep(0.02, 0.32, ndotv);
    float foldPattern = 0.5 + 0.5 * sin(dot(n, vec3(4.4, 3.8, -3.0)) + uTime * 1.5);
    float topLeftAccent = clamp(-n.x * 0.35 + n.y * 0.65 + 0.4, 0.0, 1.0);
    float foldStrength =
      foldBand * rimZone * (0.40 + 0.60 * foldPattern) * (0.55 + 0.45 * topLeftAccent);
    orbCol = mix(orbCol, vec3(0.44, 0.09, 0.005), clamp(foldStrength * 1.38, 0.0, 0.92));

    // Amber-gold caustic
    float causticLower = clamp(-n.y * 0.65 + n.x * 0.25 + 0.45, 0.0, 1.0);
    float causticBand = smoothstep(0.22, 0.74, grazing) * (0.40 + 0.60 * causticLower);
    orbCol = mix(orbCol, vec3(0.98, 0.64, 0.10), causticBand * rimZone * 0.32);

    // Studio highlight top left, warm sheen below
    vec3 hKey = normalize(normalize(vec3(-0.48, 0.62, 0.62)) + v);
    float key = max(dot(n, hKey), 0.0);
    float specKey = pow(key, 26.0) * (0.18 + 0.32 * rimZone);
    float specKeyTight = pow(key, 60.0) * 0.38;
    vec3 hCaustic = normalize(normalize(vec3(0.08, -0.74, 0.67)) + v);
    float specCaustic = pow(max(dot(n, hCaustic), 0.0), 22.0) * (0.12 + 0.28 * rimZone);
    orbCol += vec3(1.0, 0.90, 0.68) * (specKey + specKeyTight);
    orbCol += vec3(1.0, 0.78, 0.32) * specCaustic;

    // Glassy edge
    orbCol = mix(orbCol, vec3(0.98, 0.68, 0.22), pow(grazing, 3.8) * 0.35);

    // Filmic roll-off
    orbCol = orbCol / (vec3(1.0) + max(orbCol - vec3(0.65), vec3(0.0)) * 0.48);
    orbCol = clamp(orbCol, vec3(0.0), vec3(1.0));

    float edgeCov = smoothstep(0.0, 0.09, ndotv);
    if (edgeCov < 1.0 && hitsAgain(ro, rd, dist)) {
      edgeCov = 1.0;
    }
    col = mix(col, orbCol, edgeCov);
    alpha = max(alpha, edgeCov);
  }

  float a = clamp(alpha, 0.0, 1.0);
  return vec4(col * a, a);
}

void main() {
  float minRes = min(uResolution.x, uResolution.y);
  // Rotated-grid supersampling. WebGL counts y upwards, so the grid's y offsets are mirrored.
  vec2 offsets[4] = vec2[4](
    vec2(-0.375, 0.125),
    vec2(0.125, 0.375),
    vec2(-0.125, -0.375),
    vec2(0.375, -0.125)
  );

  vec4 acc = vec4(0.0);
  for (int s = 0; s < 4; s++) {
    vec2 uv = (gl_FragCoord.xy + offsets[s] - 0.5 * uResolution) / minRes;
    acc += renderSample(uv);
  }
  fragColor = acc * 0.25;
}

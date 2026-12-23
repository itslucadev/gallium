/// The Metal port of `design/orb/liquid-orb.wgsl`, compiled when the first orb is drawn, because compiling it during
/// the build needs a toolchain that Xcode does not install by itself.
///
/// Same droplet, light and halo as the original. As on the website, rays take up to 96 steps, which removes stray
/// slivers at the rim, and the soft edge fades only against the background, not where a lobe lies over the droplet.
enum OrbShader {
    static let source = """
        #include <metal_stdlib>
        using namespace metal;

        struct Orb {
            float4 rotationX, rotationY, rotationZ;   // rows
            float4 coreLow, coreHigh, fold, accent;
            float size, phase, time, lobes;
            float scale, ripple, gloss, halo;
        };

        struct Corner { float4 position [[position]]; };

        vertex Corner orbVertex(uint id [[vertex_id]]) {
            float2 corner = float2((id << 1) & 2, id & 2);
            return { float4(corner * 2 - 1, 0, 1) };
        }

        constant float3 d1 = float3( 0.57735,  0.57735,  0.57735);
        constant float3 d2 = float3(-0.68819,  0.52573, -0.50000);
        constant float3 d3 = float3( 0.30902, -0.80902,  0.50000);
        constant float3 d4 = float3(-0.42533, -0.30902, -0.85065);
        constant float3 d5 = float3( 0.85065, -0.16246, -0.50000);

        static float surface(float3 p, constant Orb& o) {
            float r = length(p);
            float3 q = float3(dot(o.rotationX.xyz, p), dot(o.rotationY.xyz, p), dot(o.rotationZ.xyz, p));
            float3 n = q / max(r, 0.0001);
            float w = sin(dot(n, d1) * 3.2 + o.phase * 1.45) * 0.068
                + cos(dot(n, d2) * 3.6 - o.phase * 1.25) * 0.060
                + sin(dot(n, d3) * 2.9 + o.phase * 1.65 + 1.4) * 0.056
                + cos(dot(n, d4) * 3.9 + o.phase * 1.12 + 2.7) * 0.046
                + sin(dot(n, d5) * 3.4 - o.phase * 1.52 + 0.8) * 0.044;
            // Rings that run outwards on the side facing the user.
            float side = p.z / max(r, 0.0001);
            float rings = o.ripple * 0.020 * sin(acos(clamp(side, -1.0, 1.0)) * 11.0 - o.time * 7.0)
                * smoothstep(0.15, 0.75, side) * (1 - smoothstep(0.94, 0.995, side));
            return (r - (0.74 + w * o.lobes + rings) * o.scale) * mix(0.78, 0.62, o.ripple);
        }

        static float3 normalAt(float3 p, constant Orb& o) {
            float2 e = float2(0.0025, -0.0025);
            return normalize(e.xyy * surface(p + e.xyy, o) + e.yyx * surface(p + e.yyx, o)
                + e.yxy * surface(p + e.yxy, o) + e.xxx * surface(p + e.xxx, o));
        }

        static bool hitsAgain(float3 origin, float3 ray, float dist, constant Orb& o) {
            bool isOutside = false;
            for (int i = 0; i < 48; i++) {
                dist += 0.012;
                float d = surface(origin + ray * dist, o);
                if (isOutside && d < 0.0015) { return true; }
                if (d > 0.004) { isOutside = true; dist += d; }
                if (dist > 3.5) { return false; }
            }
            return true;
        }

        static float4 shade(float2 uv, constant Orb& o) {
            float3 origin = float3(0, 0, 2.25);
            float3 ray = normalize(float3(uv * 1.18, -1));
            float along = dot(origin, ray);
            if (dot(origin, origin) - along * along > 1.96) { return 0; }

            float dist = 0.8, nearest = 100;
            bool hit = false;
            for (int i = 0; i < 96; i++) {
                float d = surface(origin + ray * dist, o);
                nearest = min(nearest, d);
                if (d < 0.0015) { hit = true; break; }
                dist += d;
                if (dist > 3.5) { break; }
            }
            hit = hit || (dist <= 3.5 && nearest < 0.01);

            float glow = exp(-max(nearest, 0.0) * 20) * 0.14 * o.halo;
            float3 color = o.accent.rgb * glow;
            float alpha = glow * 0.40;

            if (hit) {
                float3 p = origin + ray * dist;
                float3 n = normalAt(p, o);
                float3 v = -ray;
                float facing = clamp(dot(n, v), 0.0, 1.0);
                float grazing = 1 - facing;
                float rim = smoothstep(0.28, 0.75, clamp(length(p.xy) / (0.76 * o.scale), 0.0, 1.2));

                // Honey core, lighter towards the light
                float3 body = mix(o.coreLow.rgb, o.coreHigh.rgb, clamp(n.y * 0.35 - n.x * 0.25 + 0.5, 0.0, 1.0));

                // Dark fold inside the lobes at the rim
                float band = (1 - smoothstep(0.22, 0.76, facing)) * smoothstep(0.02, 0.32, facing);
                float pattern = 0.5 + 0.5 * sin(dot(n, float3(4.4, 3.8, -3.0)) + o.time * 1.5);
                float topLeft = clamp(-n.x * 0.35 + n.y * 0.65 + 0.4, 0.0, 1.0);
                float folded = band * rim * (0.40 + 0.60 * pattern) * (0.55 + 0.45 * topLeft);
                body = mix(body, o.fold.rgb, clamp(folded * 1.38, 0.0, 0.92));

                // Light collected at the lower edge
                float lower = clamp(-n.y * 0.65 + n.x * 0.25 + 0.45, 0.0, 1.0);
                body = mix(body, o.accent.rgb, smoothstep(0.22, 0.74, grazing) * (0.40 + 0.60 * lower) * rim * 0.32);

                // Studio light from the top left, warm sheen from below
                float key = max(dot(n, normalize(normalize(float3(-0.48, 0.62, 0.62)) + v)), 0.0);
                float sheen = max(dot(n, normalize(normalize(float3(0.08, -0.74, 0.67)) + v)), 0.0);
                body += float3(1.0, 0.90, 0.68) * o.gloss * (pow(key, 26) * (0.18 + 0.32 * rim) + pow(key, 60) * 0.38);
                body += mix(o.accent.rgb, float3(1), 0.12) * o.gloss * pow(sheen, 22) * (0.12 + 0.28 * rim);

                // Glassy edge and soft highlights
                body = mix(body, o.accent.rgb, pow(grazing, 3.8) * 0.35);
                body = clamp(body / (1 + max(body - 0.65, 0.0) * 0.48), 0.0, 1.0);

                float cover = smoothstep(0.0, 0.09, facing);
                if (cover < 1 && hitsAgain(origin, ray, dist, o)) { cover = 1; }
                color = mix(color, body, cover);
                alpha = max(alpha, cover);
            }
            alpha = clamp(alpha, 0.0, 1.0);
            return float4(color * alpha, alpha);
        }

        fragment float4 orbFragment(Corner in [[stage_in]], constant Orb& o [[buffer(0)]]) {
            constexpr float2 grid[4] = {
                float2(-0.375, -0.125), float2(0.125, -0.375), float2(-0.125, 0.375), float2(0.375, 0.125)
            };
            float4 sum = 0;
            for (int i = 0; i < 4; i++) {
                float2 p = in.position.xy + grid[i];
                sum += shade((float2(p.x, o.size - p.y) - 0.5 * o.size) / o.size, o);
            }
            return sum * 0.25;
        }
        """
}

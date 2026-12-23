# 0001: Orb and pill

- Status: **proposed** (Lucas has not picked yet; recommendation: variant C)
- Date: 23 Dec 2026
- Changed 23 Dec 2026: at rest only the orb is shown, without glass behind it. The switches appear left and right on hover, a text field on click. This replaces "Order" and "Status collapse" below.
- Ticket: GAL-3 (prototype P1). Blocks GAL-7.
- Changes to the founding decisions: none. It refines "Orb" and the pill in `docs/plans/v0.1.md` S1.

## Question

What do the orb and pill look like, and how do they move, so that all eight states can be told apart at pill size without reading the text, on light and dark backgrounds?

## Options

All three are ported from `design/orb/liquid-orb.wgsl` and were built in all eight states, with animated transitions, Reduce Motion and Reduce Transparency.

| | A Honey | B Gallium | C Signs (recommended) |
| --- | --- | --- | --- |
| Idea | One amber drop, the state changes its body | Bare liquid metal, the state changes its temper colour | The amber drop flows into a liquid sign |
| idle / listening | calm drop / drop with a dark pupil | silver / blue with a dimple | calm drop / ring |
| thinking / working | swirl / tear racing right | violet swirl / glowing orange tear | three orbiting drops / mouse pointer that clicks |
| speaking / paused | ripples / flat grey puddle | gold ripples / faceted grey crystal | sound bars / two bars |
| error / done | cracked red drop / sphere with halo | glowing cracks / green sphere with halo | exclamation mark / check mark |
| Pill | one capsule, 44 pt | slim bar with a 46 pt orb, status drops below | separate glass drops, status collapses at rest |
| Strength | closest to the original shader | most striking material | readable at a glance, also in greyscale |
| Weakness | states must be learned; speaking and thinking are close at 28 pt | leans on colour; loses the amber; takes the most height | the round mascot is only visible at rest |

## Recommendation

**Variant C, Signs**, with its separated glass pill.

- It is the only variant whose states need no learning: ring, bars, pause, exclamation mark and check mark are known signs. In greyscale at 30 pt each state still has its own outline (weakest: the red error sign on a dark background).
- `working` turns the orb into a pointer, which is what Gallium does at that moment: it moves its own pointer.
- `idle` is the original droplet in its original colours, only calmer (55 % of the lobe height, slower flow), so mascot, logo and app icon stay the original orb. Every sign is made of the same amber liquid and flows out of that drop.
- At rest the pill shrinks to orb and switches and stays out of the way.
- Under Reduce Motion nothing is lost, because the meaning is in the shape and not in the movement.

If Lucas prefers a mascot that always stays a ball, B is the runner-up.

## Specification (variant C)

Everything below was used in the prototype. Lengths in the shader are world units, positions in the pill are points.

### Shader frame

- Keep from the original: camera (`ro = (0, 0, 2.25)`, `rd = normalize(uv * 1.18, -1)`), four-sample RGSS antialiasing, premultiplied output, the five-lobe displacement and its rotation, and the amber shading.
- The resting drop has radius 0.74. The canvas shows 2.655 units, so a drop of `b` points needs a canvas of `1.794 * b` points. Give it a layout size of `b` and let the canvas overflow; do not clip it.
- March up to 72 steps, hit at 0.0015, stop beyond 3.6, step factor 0.78.
- `flow` replaces `time * speed`. Integrate it on the CPU, `flow += dt * flowSpeed`, and let `flowSpeed` approach its new value with a rate of 6 per second. Multiplying time by a changing speed makes the surface jump.

### Shape

A sign is six capsules `(a, b, r, w)` in the plane z = 0, joined by a normalised soft minimum:

```
p' = rotate(p.xy - offset, -tilt) / scale
d  = -k * ln( sum_i w_i * exp(-(distance(p', segment(a_i, b_i)) - r_i) / k) )
d  = d - lobes(rotated normalize(p'), flow) * amp        // lobes: the original displacement sum
return d * scale * 0.78
```

Clamp the sum to at least 1e-30 before the logarithm. Capsules that lie on top of each other share a total weight of 1, so stacking does not inflate them. Two states add one primitive:

- `listening`: blend `d` towards a true torus, `length(length(p'.xy) - R, p'.z) - r`, by a factor `bow` (1 in this state, else 0).
- `working`: add one more term with weight `fill` (1 in this state, else 0) for a rounded triangle through the corners T, L and R, `length(max(t, 0), p'.z) - r - 0.05 * smoothstep(0, 0.20, -t)`, where `t` is the signed 2D distance to the triangle.

`t` = seconds in the state, `l` = voice level 0 to 1 (microphone while listening, speech output while speaking), `osc(f) = sin(2 pi f t)`.

| State | flowSpeed | amp | k | Capsules (a to b, r, w) | Motion |
| --- | --- | --- | --- | --- | --- |
| idle | 0.35 | 0.55 | 0.045 | 6 x (0, 0), r 0.74, w 1/6 | scale 1 + 0.015 osc(0.2) |
| listening | 0.70 | 0.05 | 0.010 | hexagon with corners at 30 + 60 i degrees, radius R = 0.58 + 0.05 l, r = 0.15 + 0.09 l, w 1; bow 1 | ring thickens with the voice |
| thinking | 1.10 | 0.10 | 0.070 | 3 drops at 90, 210 and 330 degrees, 2 capsules each, r 0.30, w 1/2, distance R = 0.40 - 0.10 (0.5 + 0.5 osc(0.8)) | tilt = -3.6 t rad (clockwise) |
| working | 1.30 | 0.04 | 0.035 | T (-0.42, 0.62), L (-0.42, -0.40), R (0.40, -0.12): T-L, T-R, L-R, r 0.11, w 1; tail 3 x (-0.04, -0.20) to (0.14, -0.62), r 0.13, w 1/3; fill 1 | a click every 1.1 s: c = exp(-(((t mod 1.1) - 0.55) / 0.09)^2), scale 1.04 - 0.14 c, offset (-0.05 c, 0.05 c) |
| speaking | 0.90 | 0 | 0.020 | 5 vertical bars, x = 0.34 (i - 2), half height h_i = (0.18, 0.38, 0.56, 0.42, 0.22) * f_i, r 0.125, w 1; the middle bar is doubled, w 1/2 each | f_i = 0.45 + 0.85 l(t - 0.055 abs(i - 2) + 0.011 i) |
| paused | 0 | 0 | 0.045 | 2 bars, x = -0.30 and 0.30, y from 0.40 to -0.40, 3 capsules each, r 0.19, w 1/3 | none |
| error | 0.25 | 0.10 | 0.045 | 4 x (0, 0.62) to (0, 0.06), r 0.22, w 1/4; dot 2 x (0, -0.60), r 0.23, w 1/2 | one shake: offset x = 0.12 sin(38 t) exp(-7 t) |
| done | 0.30 | 0.10 | 0.045 | 3 x (-0.54, 0.02) to (-0.16, -0.40) and 3 x (0.58, 0.46) to (-0.16, -0.40), r 0.17, w 1/3 | none; the caller returns to idle after about 1.8 s |

Keep the order of a and b and of the capsules. The morphs depend on it: flipped ends make the capsules cross on the way.

### Colour and light

sRGB, 0 to 1. `core` is the original vertical gradient, `fold` the dark rim fold, `accent` the caustic, rim and halo colour.

| State | core low | core high | fold | accent | specular | gloss | halo |
| --- | --- | --- | --- | --- | --- | --- | --- |
| idle, working | 0.89 0.38 0.02 | 0.97 0.54 0.08 | 0.44 0.09 0.005 | 0.98 0.66 0.14 | 1 0.90 0.68 | 1 | 1 |
| listening | 0.96 0.47 0.03 | 1 0.64 0.12 | 0.36 0.07 0.005 | 0.98 0.66 0.14 | 1 0.90 0.68 | 1 | 1 |
| thinking | 0.88 0.36 0.02 | 0.97 0.54 0.08 | 0.30 0.05 0.01 | 0.98 0.66 0.14 | 1 0.90 0.68 | 1 | 1 |
| speaking | 0.98 0.50 0.05 | 1 0.70 0.18 | 0.44 0.09 0.005 | 0.98 0.66 0.14 | 1 0.90 0.68 | 1 | 1 |
| paused | 0.50 0.42 0.34 | 0.62 0.54 0.45 | 0.27 0.21 0.16 | 0.70 0.63 0.55 | 0.85 0.82 0.78 | 0.5 | 0 |
| error | 0.82 0.09 0.05 | 0.96 0.22 0.11 | 0.22 0 0.01 | 0.98 0.30 0.16 | 1 0.80 0.72 | 1 | 1 |
| done | 0.98 0.64 0.14 | 1 0.80 0.32 | 0.70 0.32 0.04 | 1 0.84 0.46 | 1 0.96 0.84 | 1 | 1 |

Changes to the original shading:

- Radial position is `sqrt(1 - ndotv^2)` instead of the screen distance from the centre, so every limb of a sign gets its own rim.
- `gloss` multiplies all three specular terms; the lower caustic highlight and the rim use `accent`.
- Halo: `g = 0.14 * halo * exp(-20 * max(minDistance, 0))`, colour `accent * g`, alpha `0.4 * g`, then clamp the premultiplied colour to alpha.

The same colours are used on light and dark backgrounds.

### Transitions

- Interpolate every parameter above, colours and capsule corners included. Never cross-fade two orbs.
- On a state change, store `offset = shown - target` for each parameter, then show `target(t) + offset * s(t)`. `s` runs from 1 to 0 as a spring with response 0.45 s and damping 0.80. This keeps the live voice movement free of lag and can be interrupted at any time.
- Capsule `i` starts `18 ms * i` later, which makes the liquid pull instead of scale.
- Wrap the `tilt` offset to the range -pi to pi. Do not spring `flow`.

### Pill

Order: orb, status, mic switch, voice switch. Separate `glassEffect(.regular)` shapes in one `GlassEffectContainer(spacing: 10)`, 6 pt apart, centred at the top of the screen below the menu bar.

| Part | Size | Content |
| --- | --- | --- |
| Orb | circle 46 | drop size 30 |
| Status | capsule, height 36, width = text + 28 | system 13 pt medium, one line |
| Switches | circle 36 | SF Symbol 12 pt semibold on a 28 pt disc |

- **Status collapse**: hidden in `idle`, it slides out of the orb in all other states. Width spring: response 0.38 s, damping 0.90. The text appears in the second half of the opening.
- **Text change**, 220 ms: the old text fades out in the first 40 %, the new one fades in from 35 %, both with a blur of up to 2 pt.
- **Switches**: on is a plain symbol (`mic.fill`, `speaker.wave.2.fill`) at 75 % primary. Off is the slashed symbol (`mic.slash.fill`, `speaker.slash.fill`) inverted on a solid disc: white symbol on grey 0.13 in light mode, black on grey 0.94 in dark mode. Off is therefore visible without colour. Pressing scales to 0.94 in 120 ms.
- The switches are flags beside the state and never change the orb.
- **Status text** (English / German): Ready / Bereit (VoiceOver only, since idle shows no text), Listening / Ich höre zu, Thinking / Ich überlege, Answering / Ich antworte, Paused / Pausiert, Done / Fertig. `working` names the step (Opening Safari / Öffne Safari), `error` the cause (No connection / Keine Verbindung).
- **VoiceOver**: hide the orb image, expose the status as the pill's value, label the switches Microphone / Mikrofon and Voice / Stimme with on or off as value.

### Reduce Motion

- `flow` fixed at 1.7, no tilt, clicks, shake or breathing. `thinking` rests at R = 0.37, `listening` at l = 0.45, `speaking` at f_i = 1.
- A state change is a 200 ms cross-fade of two still orbs, blended additively with weights that sum to 1. The pill width changes at once.
- The voice level shows as brightness only: add `accent * 0.10 * l * (0.25 + 0.75 * ndotv)`.

### Reduce Transparency

- No glass: solid fill, grey 0.97 in light mode and grey 0.13 in dark mode, with a 1 pt inner border at 28 % primary. Same sizes.
- Orb halo 0.

## Consequences

- GAL-7 can build S1 from this ADR; the prototype code stays out of the repo.
- Compiling a `.metal` file needs Xcode's separate Metal toolchain (`xcodebuild -downloadComponent MetalToolchain`). It was missing on the development Mac, so the prototype compiled the shader at runtime. Local builds and CI have to install it or compile at runtime as well.
- GPU cost, measured off-screen on an M2 Pro over all eight states: about 0.35 ms per frame (median) and 0.5 ms (95th percentile) for a 54 pt canvas at 2x. Power draw was not measured. Stop drawing while `paused` (after the transition) and under Reduce Motion whenever nothing changes.
- `ImageRenderer` can render Liquid Glass for snapshots without showing a window, once a glass view has been hosted in an off-screen window. It drops labels placed inside a glass view, so snapshots have to draw the glass as a background layer.
- Not yet judged: the glass over real desktop content, and the motion on a real display. Lucas does both when picking.

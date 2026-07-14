#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>

using namespace metal;

// The substrate a mind is drawn on.
//
// A slow field of light behind the graph, and it is not decoration: its agitation is the
// simulation's own `alpha` — the annealing temperature that decides how much of the forces still
// apply. While the layout is searching for its shape the ground under it moves; when the forces go
// cold it goes still. Pick a node up and the simulation reheats, so the ground stirs under your
// finger. The picture and the physics are the same fact, told twice.
//
// A `colorEffect` and not a `layerEffect`, because this reads no neighbouring pixels — it is a
// function of position and time, which is the cheapest of the three shader kinds and the only one
// this needs. Escalating past what the effect actually requires is how a polish layer becomes a
// frame budget problem.
//
// It is driven by the graph's existing `TimelineView`, which pauses when the layout settles — so a
// still mind costs no frames at all, rather than costing a GPU that is redrawing a still image.
//
// It lives in the app target and not in the package, because SwiftPM does not compile Metal: it
// copies the source into the resource bundle and there is no `default.metallib` at the other end
// (verified — the bundle contained the `.metal` file itself). Xcode's app target does compile it,
// which is what `ShaderLibrary.default` reads. So the view lives in the package and the shader it
// asks for is a resource of the thing that actually has a Metal pipeline.

// Two-dimensional value noise, smoothed. Cheap, and it is what keeps the field from reading as the
// plain interference pattern that stacked sine waves alone always give away.
static float hash(float2 cell) {
    return fract(sin(dot(cell, float2(41.3, 289.1))) * 43758.5453);
}

static float noise(float2 point) {
    float2 cell = floor(point);
    float2 offset = fract(point);
    // Smoothstep the interpolation, so the cell boundaries are not visible as creases.
    float2 weight = offset * offset * (3.0 - 2.0 * offset);

    float bottom = mix(hash(cell), hash(cell + float2(1.0, 0.0)), weight.x);
    float top = mix(hash(cell + float2(0.0, 1.0)), hash(cell + float2(1.0, 1.0)), weight.x);
    return mix(bottom, top, weight.y);
}

[[ stitchable ]] half4 substrate(
    float2 position,
    half4 current,
    float2 size,
    float time,
    float heat,
    half4 accent
) {
    // Work in the shorter dimension, so the field is not stretched on an iPad and squashed on a
    // phone — a circle drawn here is a circle on every screen.
    float2 uv = position / min(size.x, size.y);

    // Two layers drifting against each other at different speeds. One alone reads as a moving
    // texture; two reads as something turning over.
    float drift = time * 0.06;
    float field = noise(uv * 2.6 + float2(drift, drift * 0.6));
    field += 0.5 * noise(uv * 5.1 - float2(drift * 0.8, drift * 1.4));
    field /= 1.5;

    // Cold is not invisible: a settled mind keeps a faint ground, so the graph is never floating on
    // a flat rectangle. Heat is what makes it *move* and what makes it bloom.
    float glow = smoothstep(0.30, 0.85, field) * (0.06 + 0.40 * heat);

    // Away from the middle it fades, so the substrate reads as something the graph sits *in* rather
    // than as a texture laid over the whole screen.
    float2 centred = uv - 0.5 * size / min(size.x, size.y);
    float vignette = 1.0 - smoothstep(0.15, 0.85, length(centred));

    // A mix toward the accent, not light *added* to it — which is the version that survives light
    // mode. Adding to a white background is a no-op: white is already the most a channel can be, so
    // the field was mathematically present and visually absent (it showed up on screen as nothing at
    // all). Mixing tints a light surface and brightens a dark one, which is the same gesture in both.
    //
    // Alpha is untouched, and the mix is scaled by it, so the colour stays premultiplied — which is
    // the form every pixel here is in.
    half3 lit = mix(current.rgb, accent.rgb * current.a, half(glow * vignette));
    return half4(lit, current.a);
}

#include <metal_stdlib>
using namespace metal;

// MARK: - Passthrough YCbCr -> RGB

struct PassthroughVertexOut {
    float4 position [[position]];
    float2 texCoord;
};

struct PassthroughUniforms {
    float2 uvScale;
    float2 uvOffset;
};

vertex PassthroughVertexOut passthroughVertex(
    uint vertexID [[vertex_id]],
    constant PassthroughUniforms &uniforms [[buffer(0)]]
) {
    constexpr float2 positions[4] = {
        float2(-1.0, -1.0),
        float2( 1.0, -1.0),
        float2(-1.0,  1.0),
        float2( 1.0,  1.0)
    };
    constexpr float2 texCoords[4] = {
        float2(0.0, 1.0),
        float2(1.0, 1.0),
        float2(0.0, 0.0),
        float2(1.0, 0.0)
    };

    PassthroughVertexOut out;
    out.position = float4(positions[vertexID], 0.0, 1.0);
    out.texCoord = (texCoords[vertexID] - 0.5) * uniforms.uvScale + 0.5 + uniforms.uvOffset;
    return out;
}

fragment float4 passthroughFragment(
    PassthroughVertexOut in [[stage_in]],
    texture2d<float, access::sample> capturedImageTextureY [[texture(0)]],
    texture2d<float, access::sample> capturedImageTextureCbCr [[texture(1)]]
) {
    constexpr sampler colorSampler(mip_filter::linear, mag_filter::linear, min_filter::linear, address::clamp_to_edge);

    if (in.texCoord.x < 0.0 || in.texCoord.x > 1.0 || in.texCoord.y < 0.0 || in.texCoord.y > 1.0) {
        return float4(0.0, 0.0, 0.0, 1.0);
    }

    float y = capturedImageTextureY.sample(colorSampler, in.texCoord).r;
    float2 cbcr = capturedImageTextureCbCr.sample(colorSampler, in.texCoord).rg - float2(0.5, 0.5);

    float r = y + 1.402 * cbcr.y;
    float g = y - 0.344136 * cbcr.x - 0.714136 * cbcr.y;
    float b = y + 1.772 * cbcr.x;

    return float4(clamp(float3(r, g, b), 0.0, 1.0), 1.0);
}

// MARK: - 3D Colored Geometry (Test Cube, Cursors)

struct ColorVertexIn {
    float3 position;
    float4 color;
};

struct ColorVertexOut {
    float4 position [[position]];
    float4 color;
};

struct SceneUniforms {
    float4x4 mvp;
};

vertex ColorVertexOut color3DVertex(
    uint vertexID [[vertex_id]],
    const device ColorVertexIn *vertices [[buffer(0)]],
    constant SceneUniforms &uniforms [[buffer(1)]]
) {
    ColorVertexOut out;
    out.position = uniforms.mvp * float4(vertices[vertexID].position, 1.0);
    out.color = vertices[vertexID].color;
    return out;
}

fragment float4 color3DFragment(ColorVertexOut in [[stage_in]]) {
    return in.color;
}

// MARK: - 3D Textured Quads (Windows, Browser, Clock, Settings, Keyboard)

struct QuadVertexIn {
    float3 position;
    float2 texCoord;
};

struct QuadVertexOut {
    float4 position [[position]];
    float2 texCoord;
};

vertex QuadVertexOut quad3DVertex(
    uint vertexID [[vertex_id]],
    const device QuadVertexIn *vertices [[buffer(0)]],
    constant SceneUniforms &uniforms [[buffer(1)]]
) {
    QuadVertexOut out;
    out.position = uniforms.mvp * float4(vertices[vertexID].position, 1.0);
    out.texCoord = vertices[vertexID].texCoord;
    return out;
}

fragment float4 quad3DFragment(
    QuadVertexOut in [[stage_in]],
    texture2d<float, access::sample> tex [[texture(0)]]
) {
    constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    return tex.sample(s, in.texCoord);
}

// MARK: - 2D Hand Skeleton Overlay

struct OverlayVertexIn {
    float2 positionNDC;
    float4 color;
    float pointSize;
};

struct OverlayVertexOut {
    float4 position [[position]];
    float4 color;
    float pointSize [[point_size]];
};

vertex OverlayVertexOut overlayVertex(
    uint vertexID [[vertex_id]],
    const device OverlayVertexIn *vertices [[buffer(0)]]
) {
    OverlayVertexOut out;
    out.position = float4(vertices[vertexID].positionNDC, 0.0, 1.0);
    out.color = vertices[vertexID].color;
    out.pointSize = vertices[vertexID].pointSize;
    return out;
}

fragment float4 overlayPointFragment(
    OverlayVertexOut in [[stage_in]],
    float2 pointCoord [[point_coord]]
) {
    float dist = length(pointCoord - float2(0.5, 0.5));
    if (dist > 0.5) {
        discard_fragment();
    }
    return in.color;
}

fragment float4 overlayLineFragment(OverlayVertexOut in [[stage_in]]) {
    return in.color;
}

// MARK: - Barrel Lens Distortion Post-Pass

struct LensVertexOut {
    float4 position [[position]];
    float2 uv;
};

struct LensDistortionUniforms {
    float k1;
    float k2;
    float lensScale;
    float padding;
    float2 lensCenter;
    float eyeIndex;
    float padding2;
};

vertex LensVertexOut lensVertex(uint vertexID [[vertex_id]]) {
    constexpr float2 positions[4] = {
        float2(-1.0, -1.0),
        float2( 1.0, -1.0),
        float2(-1.0,  1.0),
        float2( 1.0,  1.0)
    };
    constexpr float2 uvs[4] = {
        float2(0.0, 1.0),
        float2(1.0, 1.0),
        float2(0.0, 0.0),
        float2(1.0, 0.0)
    };
    LensVertexOut out;
    out.position = float4(positions[vertexID], 0.0, 1.0);
    out.uv = uvs[vertexID];
    return out;
}

fragment float4 lensFragment(
    LensVertexOut in [[stage_in]],
    texture2d<float, access::sample> eyeAtlas [[texture(0)]],
    constant LensDistortionUniforms &u [[buffer(0)]]
) {
    constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    float2 d = (in.uv - u.lensCenter) / max(u.lensScale, 0.001);
    float r2 = dot(d, d);
    float factor = 1.0 + u.k1 * r2 + u.k2 * r2 * r2;
    float2 src = d * factor + u.lensCenter;

    if (src.x < 0.0 || src.x > 1.0 || src.y < 0.0 || src.y > 1.0) {
        return float4(0.0, 0.0, 0.0, 1.0);
    }

    // Left eye occupies [0, 0.5] of atlas width, right eye [0.5, 1.0].
    float atlasU = src.x * 0.5 + u.eyeIndex * 0.5;
    return eyeAtlas.sample(s, float2(atlasU, src.y));
}

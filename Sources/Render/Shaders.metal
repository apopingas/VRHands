#include <metal_stdlib>
using namespace metal;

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

    // BT.601 full-range YCbCr -> RGB conversion (matches ARKit capturedImage).
    float r = y + 1.402 * cbcr.y;
    float g = y - 0.344136 * cbcr.x - 0.714136 * cbcr.y;
    float b = y + 1.772 * cbcr.x;

    return float4(clamp(float3(r, g, b), 0.0, 1.0), 1.0);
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

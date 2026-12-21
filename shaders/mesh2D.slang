struct Instance {
    uint _;
    uint materialIndex;
    float2 screenPosition;
}

struct InstanceDrawInfo {
    float2 windowResolution;
    uint vertexOffset;
    uint indexOffset;
};

[[vk::push_constant]]
ConstantBuffer<InstanceDrawInfo> DrawInstance;
[[vk::binding(0, 0)]]
SamplerState Sampler;
[[vk::binding(0, 1)]]
Texture2D Textures[];
[[vk::binding(0, 2)]]
StructuredBuffer<Instance> InstanceBuf;

struct VertIn {
    float2 position;
    float2 uv;
}

struct VertOut {
    float4 position : SV_Position;
    float2 uv : TEXCOORD0;
    nointerpolation uint materialIdx : TEXCOORD4;
};

struct FragOut {
    float4 color : SV_Target0;
}

    // clang-format off
[shader("vertex")]
VertOut vertexMain(VertIn input, uint vertexID : SV_VertexID, uint instanceID : SV_VulkanInstanceID
 ) {
    // clang-format on
    VertOut output;
    Instance instance = InstanceBuf[instanceID];

    output.uv = input.uv;

    float2 res = DrawInstance.windowResolution;

    // mesh units are screen-fractions of the height
    float2 offsetPx = round(input.position * res.y);
    float2 centerPx = round(instance.screenPosition * res);
    float2 px = centerPx + offsetPx;

    float2 ndc;
    ndc.x = px.x / res.x * 2.0 - 1.0;
    ndc.y = -(px.y / res.y * 2.0 - 1.0);

    output.position = float4(ndc, 0.0, 1.0);
    output.materialIdx = instance.materialIndex;

    return output;
}

// clang-format off
[shader("fragment")]
FragOut fragmentMain(VertOut input) {
    // clang-format on
    FragOut output;
    output.color = sampleAlbedo(input.materialIdx, input.uv);
    return output;
}

float4 sampleAlbedo(uint materialIndex, float2 uv) {
    return Textures[NonUniformResourceIndex(materialIndex)].Sample(Sampler, uv);
}

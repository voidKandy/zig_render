struct CameraUniform {
    float4x4 view;
    float4x4 proj;
}

struct Instance {
    float3 position;
    uint entityId;
    float4 rotation;
    float3 scale;
    uint meshIndex;
    float4x4 inverseModelMatrix;
    uint materialIndex;
}

struct VertexData {
    float4 position;
    float4 normal;
    float4 color;
    float2 uv;
    float2 _;
}

struct MeshInstanceConstants {
    uint vertex_offset;
}

// clang-format off
[[vk::push_constant]]
ConstantBuffer<MeshInstanceConstants> InstanceConstants;

[[vk::binding(0,0)]]
ConstantBuffer<CameraUniform> Camera;

[[vk::binding(0, 1)]]
StructuredBuffer<uint> VertexIndices;

[[vk::binding(1, 1)]]
StructuredBuffer<VertexData> Vertices;

[[vk::binding(0, 2)]]
StructuredBuffer<uint> InstanceIndices;

[[vk::binding(1, 2)]]
StructuredBuffer<Instance> Instances;


[[vk::binding(0, 3)]]
SamplerState Sampler;

[[vk::binding(0, 4)]]
Texture2D Textures[];
// clang-format on
struct VertOut {
    float4 position : SV_Position;
    float3 worldPos : TEXCOORD0;
    float3 normal : TEXCOORD1;
    float2 uv : TEXCOORD2;
    float4 vertexColor : TEXCOORD3;
    nointerpolation uint meshEntity : TEXCOORD4;
    nointerpolation uint materialIdx : TEXCOORD5;
};

struct FragOut {
    float4 position : SV_Target0;
    float4 normal : SV_Target1;
    float4 albedo : SV_Target2;
    float4 entity : SV_Target3;
}

    // clang-format off
// Slang’s SV_VertexID and SV_InstanceID follow HLSL semantics on every target,
//  so when compiling to SPIR-V it emits gl_VertexIndex - gl_BaseVertex (and the same for
//  instances). That is what you saw: the IDs were relative to the draw. SV_VulkanVertexID and
//  SV_VulkanInstanceID skip
// that subtraction and give you the raw gl_VertexIndex / gl_InstanceIndex.
[shader("vertex")]
VertOut vertexMain(
  uint vertexID : SV_VulkanVertexID,
  uint instanceID : SV_VulkanInstanceID
) {
    // clang-format on
    VertOut output;
    uint instanceIndex = InstanceIndices[instanceID];
    Instance instance = Instances[instanceIndex];
    uint index = VertexIndices[vertexID];
    uint vertexDataIdx = index + InstanceConstants.vertex_offset;

    VertexData vtx = Vertices[vertexDataIdx];

    float4x4 model = buildModelMatrix(instance.position, instance.rotation, instance.scale);

    float4 worldPos = mul(model, float4(vtx.position.xyz, 1.0));

    float3x3 normalMatrix = transpose(float3x3(instance.inverseModelMatrix));

    output.position = mul(Camera.proj, mul(Camera.view, worldPos));
    output.worldPos = worldPos.xyz;
    output.normal = normalize(mul(normalMatrix, vtx.normal.xyz));
    output.uv = vtx.uv;
    output.vertexColor = vtx.color;
    output.materialIdx = instance.materialIndex;
    output.meshEntity = instance.entityId;

    return output;
}

// clang-format off
[shader("fragment")]
FragOut fragmentMain(VertOut input) {
    // clang-format on
    FragOut output;

    output.position = float4(input.worldPos, 1.0);
    output.normal = float4(normalize(input.normal), 1.0);
    output.albedo = sampleMaterial(input.materialIdx, input.uv) * input.vertexColor;

    uint id = input.meshEntity;
    output.entity = float4(id & 255, (id >> 8) & 255, (id >> 16) & 255, (id >> 24) & 255) / 255.0;
    return output;
}

float4 sampleMaterial(uint materialIndex, float2 uv) {
    return Textures[NonUniformResourceIndex(materialIndex)].Sample(Sampler, uv);
}

float4x4 buildModelMatrix(float3 pos, float4 rot, float3 scale) {
    float x = rot.x, y = rot.y, z = rot.z, w = rot.w;

    float xx = x * x, yy = y * y, zz = z * z;
    float xy = x * y, xz = x * z, yz = y * z;
    float wx = w * x, wy = w * y, wz = w * z;

    float3 col0 = float3(1.0 - 2.0 * (yy + zz), 2.0 * (xy + wz), 2.0 * (xz - wy)) * scale.x;
    float3 col1 = float3(2.0 * (xy - wz), 1.0 - 2.0 * (xx + zz), 2.0 * (yz + wx)) * scale.y;
    float3 col2 = float3(2.0 * (xz + wy), 2.0 * (yz - wx), 1.0 - 2.0 * (xx + yy)) * scale.z;

    // Rows here represent the GLSL column vectors.
    return transpose(
        float4x4(float4(col0, 0.0), float4(col1, 0.0), float4(col2, 0.0), float4(pos, 1.0)));
}

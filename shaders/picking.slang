
struct HoverState {
    uint hovered;
    uint previous;
}

struct HoverPush {
    int2 mouse; // attachment pixels, (-1,-1) = none
    int2 extent;
}

// clang-format off
[[vk::push_constant]]
ConstantBuffer<HoverPush>
    Pick;

[[vk::binding(0, 0)]]
Texture2D<float4> gEntity;

[[vk::binding(0, 1)]]
RWStructuredBuffer<HoverState> Hover;
// clang-format on

// clang-format off
[shader("compute")]
[numthreads(1, 1, 1)]
void main() {
    // clang-format on
    uint id = 0xFFFFFFFF;
    if (all(Pick.mouse >= 0) && all(Pick.mouse < Pick.extent)) {
        uint4 b = uint4(round(gEntity.Load(int3(Pick.mouse, 0)) * 255.0));
        if (b.a != 0)
            id = b.r | (b.g << 8) | (b.b << 16);
    }
    Hover[0].previous = Hover[0].hovered;
    Hover[0].hovered = id;
}

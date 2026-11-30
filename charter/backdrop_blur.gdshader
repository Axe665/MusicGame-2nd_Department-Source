shader_type canvas_item;

// 结算背景：封面先在 CPU 上缩到约 512px，再在这里做一次真正的二维高斯
// （核半径 8，一维权重由 GDScript 按屏幕上的目标模糊量算好）。
// 结果画进 SubViewport 后只渲染一次，屏幕上再拉伸，和 osu!lazer 的
// Background.BlurSigma 是同一个思路。
uniform vec2 texel = vec2(0.001953125, 0.00390625);
uniform float weights[17];

void fragment() {
	vec4 sum = vec4(0.0);
	for (int y = -8; y <= 8; y++) {
		float wy = weights[y + 8];
		for (int x = -8; x <= 8; x++) {
			float w = weights[x + 8] * wy;
			sum += texture(TEXTURE, UV + vec2(float(x), float(y)) * texel) * w;
		}
	}
	COLOR = sum;
}

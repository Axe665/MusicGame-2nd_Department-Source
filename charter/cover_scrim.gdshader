shader_type canvas_item;

// 结算环封面底部：用已经模糊过的封面做一条磨砂遮罩，向上渐隐，
// 让标题/作者/难度压在图上仍然清楚（lazer 结算背景的同款处理）。
uniform float fade_start = 0.46;
uniform float max_alpha = 0.96;
uniform vec3 tint : source_color = vec3(0.02, 0.03, 0.04);
uniform float tint_mix = 0.35;

void fragment() {
	vec4 c = texture(TEXTURE, UV);
	float a = smoothstep(fade_start, 0.98, UV.y);
	vec3 rgb = mix(c.rgb * 0.48, tint, tint_mix);
	COLOR = vec4(rgb, a * max_alpha * c.a);
}

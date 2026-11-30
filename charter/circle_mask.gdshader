shader_type canvas_item;

// 把封面裁成圆形：结算页环心的唱片。
void fragment() {
	float alpha = smoothstep(0.5, 0.496, length(UV - vec2(0.5)));
	vec4 source = texture(TEXTURE, UV);
	COLOR = vec4(source.rgb, source.a * alpha * COLOR.a);
}

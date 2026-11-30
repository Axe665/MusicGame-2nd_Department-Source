extends SceneTree

## 把内置的程序化音符贴图烘成外部皮肤 skins/sticker/（skin.json + 同名 PNG）。
## 用法：godot --headless --path . --script res://tools/bake_note_skin.gd
## 只在美术改了 NoteSkin 之后手动跑一次；运行时优先读这些 PNG，缺图才回退程序化。

const OUT := "res://skins/sticker"

## 剖面按一个代表性宽度烘：绘制时整条拉伸，色芯比例由 NoteSkin 从 alpha 量出来。
const SKIN := {"id": "sticker", "outline": 1.55, "gloss": 0.0}
## 图形的描边是定死像素宽，烘在这个半径上最接近常见音符尺寸（再缩放也只是轻微变粗变细）。
const GLYPH_RADIUS := 16.0


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	NoteSkin.use("")
	var baked := {
		"band_edge": NoteSkin.band_edge(SKIN, 28.0),
		"bent_edge": NoteSkin.bent_edge(13.0),
		"path_edge": NoteSkin.path_edge(18.0),
		"hold_cap_edge": NoteSkin.hold_cap_edge(22.0, 3.0),
		"hold_tail_glow": NoteSkin.hold_tail_glow(22.0),
		"hold_gradient": NoteSkin.hold_gradient(),
		"limit_body_outer": NoteSkin.limit_body_outer(),
		"limit_body_inner": NoteSkin.limit_body_inner(),
		"limit_stripe": NoteSkin.limit_stripe(),
		"chevron": NoteSkin.chevron(),
		"seek_arrow": NoteSkin.seek_arrow(),
		"dot_core": NoteSkin.dot_core(),
		"ring_line": NoteSkin.ring_line(),
		"soft_dot": NoteSkin.soft_dot(),
		"path_ball_base": NoteSkin.path_ball_base(),
		"path_ball_ring": NoteSkin.path_ball_ring(),
		"path_arrow": NoteSkin.path_arrow(),
		"star_fill": NoteSkin.star_fill(GLYPH_RADIUS),
		"star_shell": NoteSkin.star_shell(GLYPH_RADIUS),
		"star_outline": NoteSkin.star_outline(GLYPH_RADIUS),
		"diamond_fill": NoteSkin.diamond_fill(GLYPH_RADIUS),
		"diamond_shell": NoteSkin.diamond_shell(GLYPH_RADIUS),
		"diamond_outline": NoteSkin.diamond_outline(GLYPH_RADIUS),
		"hex_fill": NoteSkin.hex_fill(GLYPH_RADIUS),
		"hex_shell": NoteSkin.hex_shell(GLYPH_RADIUS, UITheme.BG, Color(1, 1, 1, 0.9)),
		"hex_outline": NoteSkin.hex_outline(GLYPH_RADIUS, UITheme.BG),
	}
	for name in baked:
		var image: Image = (baked[name] as Texture2D).get_image()
		if image == null:
			push_error("烘图失败：%s" % name)
			continue
		image.save_png(OUT.path_join(name + ".png"))
	var config := {
		"version": 1,
		"label": "街机贴纸",
		"scale": 1.28,
		"band": 1.20,
		"outline": 1.55,
		"glow": 0.15,
		"gloss": 0.0,
	}
	var file := FileAccess.open(OUT.path_join("skin.json"), FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(config, "\t") + "\n")
		file.close()
	print("baked %d textures into %s" % [baked.size(), OUT])
	quit(0)

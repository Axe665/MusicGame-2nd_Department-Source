# 音符皮肤（skins/）

一个皮肤一个文件夹：`skins/<id>/skin.json` 加若干同名 PNG。渲染时优先用这里的图，
找不到的组件回退到 `charter/note_skin.gd` 里程序化烘焙的同款贴图，所以删掉整张皮肤也能正常玩。

- 打包版：`skins/` 放在可执行文件同目录（`Tamaki3-ChartEditor-0.1beta.x86_64` / `.exe` 旁边）。
- 编辑器里：读项目根目录的 `skins/`。
- 生效时机：打开「设置 → 视图」（会重扫目录）或在试玩里按 `F6` 切皮肤；改完 json 不用重启。

## skin.json

```json
{
	"version": 1,
	"label": "街机贴纸",
	"scale": 1.28,
	"band": 1.20,
	"outline": 1.55,
	"glow": 0.15,
	"gloss": 0.0
}
```

| 字段 | 作用 | 范围 |
| --- | --- | --- |
| `label` | 设置页下拉里显示的名字 | 缺省用文件夹名 |
| `scale` | 音符整体放大 | 0.5–2.5 |
| `band` | 条带宽度倍率 | 0.5–2.0 |
| `outline` | 黑描边宽度倍率 | 0–3 |
| `glow` | 外发光强度 | 0–4 |
| `gloss` | 条带顶部高光 | 0–2 |

没有 `skin.json` 的文件夹会被跳过；数值越界会自动夹回范围，坏文件不会把音符画没。

## 贴图约定

- 文件名和 `NoteSkin` 的函数同名，见下表。缺哪张就用哪张的程序化版本。
- 颜色一律画成**白色/灰度 + alpha**，绘制时用音符颜色染色。彩色图会被乘上染色，请以白色为准。
- 图形类（星 / 菱形 / 六边形 / 圆点）会缩放到目标大小，按目标尺寸的方形画满即可。
- 剖面类（1×N 的条带横截面）会被纵向拉伸到条带宽度；**中间必须留透明色芯**，
  程序会从 alpha 里量出色芯宽度，再用它画染色条，换宽度也不会漏底色。

| 文件 | 用在 | 建议尺寸 |
| --- | --- | --- |
| `band_edge.png` | Tap / Hold / Seek 条带横截面（黑边 + 白边 + 透明色芯 + 高光） | 1×64 |
| `bent_edge.png` | 弯 Hold 细胶囊 | 1×64 |
| `path_edge.png` | Path 轨迹横截面 | 1×64 |
| `hold_cap_edge.png` | Hold 圆头条 / 弯 Hold 头端横杆 | 1×64 |
| `hold_tail_glow.png` | Hold 尾端柔光 | 1×64 |
| `hold_gradient.png` | Hold 身体径向渐变 | 1×64 |
| `limit_body_outer.png` | 红区墙外沿渐变 | 1×64 |
| `limit_body_inner.png` | 红区墙内沿渐变 | 1×64 |
| `limit_stripe.png` | 红区警示条纹 | 8×64 |
| `chevron.png` | Path 履带纹方向箭头 | 64×64 |
| `seek_arrow.png` | Seek 箭头外壳（空心给主题色） | 64×64 |
| `dot_core.png` | 圆头 / 球芯 / 中心点 | 64×64 |
| `ring_line.png` | 细圆环 | 64×64 |
| `soft_dot.png` | 柔光点 | 64×64 |
| `path_ball_base.png` | Path 头球暗底 | 64×64 |
| `path_ball_ring.png` | Path 头球亮环 | 64×64 |
| `path_arrow.png` | Path 头球方向箭头 | 64×64 |
| `star_fill.png` | 星形芯（Path 头） | 36×36 |
| `star_shell.png` | 星形外壳（描边 + 中心） | 44×44 |
| `star_outline.png` | 编辑器时间轴星形描边 | 38×38 |
| `diamond_fill.png` | Anchor 菱形芯 | 36×36 |
| `diamond_shell.png` | Anchor 菱形外壳 | 40×40 |
| `diamond_outline.png` | 编辑器时间轴菱形描边 | 38×38 |
| `hex_fill.png` | Bell 六边形芯 | 36×36 |
| `hex_shell.png` | Bell 六边形外壳 | 42×42 |
| `hex_outline.png` | 编辑器时间轴六边形描边 | 38×38 |

`skins/sticker/` 是随包皮肤，由 `tools/bake_note_skin.gd` 从程序化贴图烘出来：

```bash
godot --headless --path . --script res://tools/bake_note_skin.gd
```

改了 `charter/note_skin.gd` 的美术之后跑一次，再把 `skins/` 跟着安装包一起发出去。

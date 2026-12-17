# Tamaki Draw（原生几何）

Godot 4.7 GDExtension：把编辑器/试玩每帧重建的绘制几何和故事板状态从 GDScript 搬到原生层。
只算几何/数值，不碰材质、绘制顺序；GDScript 仍负责 `ArrayMesh` / canvas 提交。

## 为什么

- 环形 ribbon 和 Path 轨迹在环变形、镜头旋转时每帧重建。
- GDScript 每次 `surface_add_vertex` / `draw_*` 都是跨语言调用（约 0.25µs/次），
  三个环带一帧 3456 次，实测 0.24–0.28ms；纯算术只占很小一部分。
- 原生层把整段几何一次算完，返回 Packed 数组，GDScript 只做一次提交。

## API

`TamakiDraw` 是场景级单例，方法都是纯函数，只在主线程调用。

| 方法 | 返回 | 对应 GDScript |
|---|---|---|
| `ribbon(ring, normals, gaps, width, z)` | `[PackedVector3Array vertices, PackedVector2Array uvs]` | `Preview3D.ribbon_vertices` + `ribbon_uvs` |
| `strip(points, half, closed)` | `{points, uvs, indices}` | `NoteBand.build_strip` |
| `chevrons(points, spacing, min_gap, offset, full_total)` | `{fractions, points, directions}` | `Preview3D._chevron_samples` |
| `project_ring(ring, gaps, angles, scales, ring_xform, camera_xform, projection, viewport)` | `PackedVector2Array` 屏幕点（缺口为 `Vector2.INF`） | `Preview3D._fx_ring_point` + `project_design` |
| `project_points(points, ring_xform, camera_xform, projection, viewport)` | `PackedVector2Array` 屏幕点（非有限输入为 `Vector2.INF`） | `Preview3D.project_design` 逐点 |
| `sparks(ring, gaps, angles, radii, sizes, ages, lives, colors, octagon, ring_xform, camera_xform, projection, viewport)` | `{points, colors, indices}` | `Preview3D._draw_track_sparks` |
| `TamakiStoryboardSampler.setup(sprites, texture_index)` / `.sample(ms)` | `{count, indices, pos, scale, rotation, alpha, colour, frame, additive}` | `Storyboard.sample_flat()` 的逐帧状态求值 |
| `.update_sprite(index, sprite, texture_index)` / `.sample_sprite(index, ms)` | 单只 sprite 的增量更新/采样（拖动时用） | 编辑器/预览的增量求值 |
| `.counts(ms, hidden_mask)` / `.visible_texture_indices(ms, hidden_mask)` | 可见计数与去重贴图槽 | 编辑器读数与贴图保活 |
| `.pick(point, ms, layer_mask)` / `.pick_rect(rect, ms, layer_mask)` | 原生命中/框选 | 编辑器画布拾取 |
| `.set_textures(textures, sizes, boost, version)` / `.draw_layer(canvas, indices, ms, ...)` | 直接向 CanvasItem 提交一层故事板 | `Preview3D._draw_storyboard_layers` 的原生直绘 |
| `.set_atlas_uv(uv_rects, version)` / `.fill_multimesh(indices, ms, field_scale, field_offset, additive_only, view_size, capacity, skip_background)` | `{count, needed, overflow, buffer}`：`TRANSFORM_2D + COLOR + CUSTOM_DATA`（图集 UV `u0,v0,du,dv`）16 float/实例直写 MultiMesh 缓冲 | `Preview3D` 的 opt-in 多贴图图集 MultiMesh 故事板路径（`use_native_multimesh_storyboard`） |
| `.fill_caps(mesh_shell, mesh_core, pos, rad, col, alpha)` | 把本帧音符圆头两点一起写进两个 `TRANSFORM_2D + COLOR` MultiMesh 缓冲；扩展缺失时返回 false 回退逐实例写 | `Preview3D._flush_caps` |
| `.set_multimesh_passes(indices_list, additive_flags)` / `.fill_multimeshes(meshes, ms, field_scale, field_offset, view_size, skip_background)` | 一次求值填完所有 pass 并直接写回 MultiMesh，返回 `[count..., fill_us, apply_us]`（失败返回空数组）；旧 `fill_multimesh` 仍保留 | `Preview3D._update_storyboard_mm` 的批量热路径 |
| `local_points(ring, gaps, locals, ring_xform, camera_xform, projection, viewport)` | `PackedVector2Array` 屏幕点（Path 本地极坐标 → 设计 → 相机） | `Preview3D._path_local_design` + `project_design` 逐点 |
| `arc_runs(ring, gaps, start_deg, span_deg, steps, scale, pull, split, ring_xform, camera_xform, projection, viewport)` | `Array[PackedVector2Array]`，按缺口切段（`split=false` 时跳过缺口保持一段） | `Preview3D._arc_point_scaled` 循环 + 屏幕中心 lerp |
| `arc_runs_layer(ring, gaps, starts, spans, steps, scales, pulls, split, ...)` | `{points, offsets, runs}`：整层一次采样，offsets 是每段起止，runs 把段映射回元素 | Tap/Hold 层一次取完所有弧 |
| `circle_points(radius, start_rad, span_rad, steps, ring_xform, camera_xform, projection, viewport)` | `PackedVector2Array` 理想圆屏幕点 | `Preview3D._draw_seek_warning_arc` |
| `affine_arc(center, x_axis, y_axis, radius, start_rad, span_rad, steps)` | `PackedVector2Array` 屏幕仿射弧 | `Preview3D._draw_affine_arcs` / `_draw_bezel` |
| `pairs(inner, outer)` | `{points, uvs, indices}` | `NoteBand.draw_pairs` |
| `spiky(center, spin, outer, inner, count)` | `PackedVector2Array` 2×count 个尖角点 | `Preview3D._star_polygon` / 爆点四角星 |
| `chevron(tip, direction, depth)` | `PackedVector2Array` 6 个角点 | `Preview3D._draw_seek_chevron` |
| `chevron_quads(points, directions, size)` | `PackedVector2Array` 4N 个四边形角点 | `Preview3D._chevron_quad_points` |
| `path_metrics(points, erased)` | `{distances, runs, starts}` | `Preview3D._path_stroke_runs` 的弧长/分段 |
| `scale_points(points, center, factor)` | `PackedVector2Array` | 命中爆点的整条音符放大 |
| `arc_grid(ring, gaps, bases, half_span, steps, scales, ring_xform, camera_xform, projection, viewport)` | `PackedVector2Array`（lights × bands × steps+1） | `Preview3D._draw_glow_bands` 的网格投影 |
| `glow_lines(projected, steps, light_alpha, light_colors, band_lighten, band_alpha)` | `[{band, points, colors}]` | 轨道光带的逐点余弦包络 |
| `wedges(ring, gaps, base_deg, span_deg, samples, scale, inner, color, alpha, ring_xform, camera_xform, projection, viewport)` | `[{points, colors}]` 外缘 + 内缘多边形 | `Preview3D._track_fill_soft_wedge` |
| `rects(rects, colors)` | `{points, colors, indices}` 实心矩形整批三角化（每矩形 4 顶点 / 6 索引） | 时间轴逐条 `draw_rect`；实测比引擎的 rect 合批慢，时间轴没有启用 |
| `circles(centers, radii, colors)` | `{points, colors, indices}` 一批实心圆：每圆 65 个边点（第 65 个是接缝重复点）+ 圆心存最后，索引 `(圆心, i, i+1)` | `Preview3D._draw_note_pops` 里逐圆 `draw_circle`（命中爆点的圆头/中心） |
| `aa_batch(points, offsets, widths, colors)` | `{points, colors, uvs, indices}` 一批抗锯齿折线 | 逐条 `draw_polyline(..., true)` |
| `aa_stack(points, widths, colors)` | 同上，所有描边共用同一串点 | 同一段弧上的描边/芯/高光 |
| `glow_lines_aa(projected, steps, light_alpha, light_colors, band_lighten, band_alpha, band_widths)` | `{points, colors, indices}` 轨道光带的 AA 合批 | `NativeDraw.glow_lines` + 逐条 `draw_polyline_colors` |
| `band_merge(points, core_half, edge_half, core_color, edge_color, core_u, edge_u, glow_width, glow_color)` | `{points, colors, uvs, indices}` 音符条带的底光 + 色芯 + 白边 | `NoteBand.draw` 的两次提交 + 一条底光折线 |
| `draw_batch(ops, uv_u, uv_v)` | `{points, colors, uvs, indices}` 一层 2D 图元按顺序整批；`ops` 见下 | 一层里几十次 `draw_polyline` / `draw_arc` / `draw_circle` / `draw_colored_polygon` / `draw_texture_rect` / `NoteBand.*`（参考实现，测试用） |
| `TamakiDrawBatch`（`NativeDraw.new_batch()`） | 有状态批次：每个图元一次调用、只传 Packed 数组，`submit(canvas_item, texture)` 在原生层直接提交 | `DrawSink` 里的逐图元 Dictionary + 一次 `draw_batch` |
| `.polyline(points, color, width, aa)` / `.polyline_colors(...)` / `.polyline_stack(points, widths, colors)` | 折线（AA 三带）追加进批次 | `draw_polyline` / `draw_polyline_colors` / 逐条 `aa_stack` |
| `.band(points, half, u, v0, v1, color)` / `.pairs(inner, outer, u, v0, v1, color)` / `.strip(points, uvs, indices, u, v0, v1, color)` | 横截面带 / 成对条带 / 已缓存条带 | `NoteBand.draw` / `draw_pairs` / `draw_strip` |
| `.band_runs(...)` / `.band_merged_runs(...)` / `.pairs_runs(...)` | 整层条带：每段从 points 直接建 strip，不再逐段回传 uvs/indices | Path 轨迹、Hold 身体、Tap 条带 |
| `.polylines_runs(...)` / `.lines(...)` / `.arcs(...)` / `.quads_spans(...)` | 整层折线 / 线段 / 弧 / 每组一色的四边形 | Path 外描边、Hold 边线、光标 |
| `.note_layer(...)` | 整层音符：采样条带 + 双押线 + 菱形；返回 MultiMesh 圆头参数 | Tap/Anchor/Bell 层 |
| `.hold_body_layer(...)` / `.hold_cap_layer(...)` | 整层 Hold 身体 / 头尾（白边+色芯+盘环+高光） | Hold 层 |
| `.pops_layer(...)` / `.star(...)` | 命中爆点胶囊 / Path 星头三层星形 | FX 爆点、Path 星头 |
| `.quads(points, colors, uv_min, uv_max)` / `.quad(points, uvs, color)` / `.quad_transformed(center, size, angle, uv, color)` | 四边形贴图片 / 单个四边形 / 旋转四边形（Path 箭头） | `draw_quads_flat*` / `draw_texture_rect` / `draw_set_transform`+`draw_texture_rect` |
| `.polygon(points, color)` / `.circles(centers, radii, colors)` / `.arc(center, r, a0, a1, n, w, color, aa)` / `.chevrons(points, directions, sizes, colors, uv_min, uv_max)` | 多边形 / 一批圆 / 弧 / 一小组箭头（角点在原生层展开） | `draw_colored_polygon` / 逐圆 `draw_circle` / `draw_arc` / `draw_set_transform`+`draw_texture_rect` |
| `.set_white_uv(u, v)` / `.clear()` / `.size()` / `.to_arrays()` | 纯色图元采样点 / 清空 / 已生成三角形数 / 取数组（测试用） | — |

### 图元批（`draw_batch`）

一层（Path / Hold / Notes / 爆点）里每个图元各自提交时，引擎的 canvas 批处理只在贴图相同、
且是四边形命令时才合并；折线、弧、圆、多边形都是 triangle strip / 独立命令，几十个就是几十个
draw call。`draw_batch` 把这些图元按提交顺序展开成**一份**索引三角形，最后一次
`canvas_item_add_triangle_array` 提交。每种图元的顶点、颜色、uv、索引都和对应的引擎命令
逐位相同：

| op | 对应引擎命令 |
|---|---|
| `{"t":"poly","p","c","w","aa"}` | `draw_polyline`（AA 三带与 `aa_stack` 同一份公式） |
| `{"t":"polyc","p","c"(数组),"w","aa"}` | `draw_polyline_colors` |
| `{"t":"band","p","half","vm","vp","u","c"}` | `NoteBand.strip` + 指定的 v 区间（图集列） |
| `{"t":"pairs","a","b","u","vm","vp","c"}` | `NoteBand.draw_pairs` |
| `{"t":"strip","p","uvs","i","u","vm","vp","c"}` | 已缓存的条带，v 从 0..1 重映射到图集行区间 |
| `{"t":"quads","p","c","uvmin","uvmax"}` | `NoteBand.draw_quads_flat_groups` |
| `{"t":"quad","p"(4),"uv"(4),"c"}` | `draw_texture_rect`（整张图） |
| `{"t":"polygon","p","c"}` | `draw_colored_polygon`（用引擎自己的 `Geometry2D::triangulate_polygon`） |
| `{"t":"circle","at","r","c"}` | `draw_circle`（`canvas_item_add_ellipse`，64 段 + 圆心） |
| `{"t":"arc","at","r","a0","a1","n","w","c","aa"}` | `draw_arc`（`draw_ellipse_arc` 的点 + `draw_polyline`） |

`uv_u`/`uv_v` 是纯色图元（折线/圆/多边形）采样的白色纹素位置，必须是图集里的纯白点。
`test_native_draw_batch` 逐元素比较 band=strip、circle=circles、poly=aa_stack；
`test_native_draw_batch_object` 逐元素比较 `TamakiDrawBatch` 与 `draw_batch(ops)` 的
顶点/颜色/uv/索引，并验证 `quad_transformed` 的四个角点等于 `Transform2D` 作用在方块上。

`TamakiDrawBatch` 的 `submit()` 在原生层调 `canvas_item_add_triangle_array`，几何数组不再
回传 GDScript（省掉每层一次的大数组往返）。`DrawSink.flush()` 只调用一次 `submit`。

### 一层一张图集（`NoteSkin.draw_atlas`）

一层的图元要进同一份 triangle array，就必须共用一张贴图。`draw_atlas` 把 5 个横截面
（`band_edge` / `path_edge` / `hold_gradient` / `hold_cap_edge` / 纯白，按列铺满 64 列）和
7 个字形（`dot_core` / `ring_line` / `soft_dot` / `path_ball_base` / `path_ball_ring` /
`path_arrow` / `chevron`）以及两个菱形（`diamond_fill` / `diamond_shell`）并排放在一张
64 行高的图里：

- 每个图块**底部对齐**、上/左/右各补 1 纹素复制边，所以 v 区间
  `(64-h)/64..1` 采样到的行和单独一张 h 行贴图**逐行相同**，越过边界的采样采到复制纹素
  （等价 clamp）；
- 横向按整数纹素偏移，u 区间同样逐纹素对齐。

这两条保证「同一份顶点、颜色、混合顺序」下逐像素不变。`tests/test_runner.gd` 的
`test_native_draw_batch` 与离屏逐像素对比都守这条约束。

### 抗锯齿折线合批

`draw_polyline(..., antialiased=true)` 在引擎里是 **3 个 draw**（中间带 + 左羽化 + 右羽化，
`RendererCanvasCull::canvas_item_add_polyline`）。`aa_batch` / `aa_stack` 把这 3 个
triangle strip 按引擎的顶点、颜色、三角形顺序展开成索引三角形，把一帧里几十条折线合成
**1 个** `canvas_item_add_triangle_array`。像素逐位相同：顶点值、三角形顺序、混合顺序都没变，
所以 `tests/test_runner.gd` 的 `test_native_aa_batch_diff`（GDScript 逐行移植的引擎公式，
顶点误差 < 0.001px、颜色/索引完全相等）和离屏逐像素对比都守得住。

### 音符条带合批（`band_merge`）

色芯（1×1 白图）和白边（1×64 横截面）原本是两次提交。`NoteSkin.band_atlas()` 把它们
**按列**拼成一张 8×64 图集：0..3 列纯白、4..7 列是横截面，两段各取自己列中心的 u，
**v 不变**（仍是 0..1），所以白边每个像素采到的纹素和单独一张 1×64 贴图完全相同。
按行拼（横截面 0..63 行 + 纯白行）试过，会因为多出半纹素偏差让边缘一行亮 ~2%；
按列拼逐像素为 0 差异。

输出与 GDScript 版**逐元素完全相等**（float32 运算顺序一致，double 中间量也照搬），
`tests/test_runner.gd` 的 `test_native_ribbon_diff` / `test_native_path_geometry_diff` /
`test_native_fx_geometry_diff` / `test_native_render_geometry_diff` /
`test_native_aa_batch_diff` / `test_native_band_merge` 守着这条约束。

## 回退

故事板的原生求值器从 `NativeDraw.storyboard_sampler()` 获取；旧库没有
`TamakiStoryboardSampler` 时返回 null，`Storyboard` 自动回退到 GDScript 采样。

GDScript 侧统一走 `core/native_draw.gd`（`NativeDraw`）：

```gdscript
if NativeDraw.available():
    var native := NativeDraw.ribbon(ring, normals, gaps, width)   # 空数组 = 不可用
```

爆点的小圆用 `NativeDraw.circles()` 攒成一批、用 `RenderingServer.canvas_item_add_triangle_array`
提交。不要改用 `draw_polygon`：它会把每个圆的扇形当成一个多边形重新三角化，多个圆互相重叠时
三角化失败、画面会坏。

`available()` 用 `Engine.has_singleton("TamakiDraw")` + `has_method` 探测。库没加载、
符号缺失、或平台没有预编译库时返回 false，调用点回退到原来的 GDScript 实现，游戏不崩。
不要直接写 `TamakiDraw.xxx`：扩展缺失时那是脚本解析错误，轮不到回退。

## 文件

- `src/tamaki_draw.h/.cpp`：单例与全部几何函数。
- `src/storyboard_sampler.h/.cpp`：故事板逐帧状态求值（`TamakiStoryboardSampler`）。
- `src/register_types.cpp`：注册入口（`MODULE_INITIALIZATION_LEVEL_SCENE`）。
- `SConstruct`：godot-cpp 构建脚本。
- `bin/`：Linux/Windows 预编译库（release/debug）。CI 不编译原生库，所以必须提交。

## 构建

```bash
# 一次性：把 godot-cpp 放到 addons/tamaki_draw/godot-cpp（不提交）
git clone --depth 1 https://github.com/godotengine/godot-cpp.git addons/tamaki_draw/godot-cpp

# Linux
scons -C addons/tamaki_draw platform=linux target=template_release arch=x86_64
scons -C addons/tamaki_draw platform=linux target=template_debug arch=x86_64

# Windows（需要 mingw-w64；先 update-alternatives 到 posix 线程版）
scons -C addons/tamaki_draw platform=windows target=template_release arch=x86_64 use_mingw=yes
scons -C addons/tamaki_draw platform=windows target=template_debug arch=x86_64 use_mingw=yes
```

Windows 交叉编译在 `node:22-bookworm-slim` 容器里验证过：

```bash
docker run --rm -v "$PWD/addons/tamaki_draw":/work -v /path/to/godot-cpp:/work/godot-cpp-host -w /work \
  node:22-bookworm-slim bash -lc '
    apt-get update -qq && apt-get install -y -qq python3 scons g++-mingw-w64-x86-64-posix &&
    update-alternatives --set x86_64-w64-mingw32-g++ /usr/bin/x86_64-w64-mingw32-g++-posix &&
    ln -sfn /work/godot-cpp-host godot-cpp &&
    scons platform=windows target=template_release arch=x86_64 use_mingw=yes -j8'
```

### 多贴图图集 MultiMesh 故事板

`Preview3D.use_native_multimesh_storyboard` 默认开启：整份故事板的贴图在后台
`WorkerThreadPool` 从磁盘解码并合成一张 1024/2048/4096 的 RGBA8 图集（每块外圈 2px 复制边，
等价 clamp；货架打包），主线程只做图集纹理上传；C++ `set_multimesh_passes`/`fill_multimeshes`
按图层顺序一次求值并直接写 5 个绘制 pass 的 16-float MultiMesh 缓冲（变换 + 颜色 + 图集 UV
custom data），每个 pass 一个 `MultiMeshInstance2D` 挂在原有裁剪层下，保留绘制顺序、加色层、
透明度/白点规则、剔除和 500ms 分桶。图集只随故事板素材构建一次（不随贴图 LRU 代次重建）；
后台构建期间继续走旧原生 canvas 渲染，超过 4096 装不下或扩展不支持时自动回退原有 canvas 路径。
逐帧像素与旧路径一致（差异集中在图集双线性边缘的个位数像素）。

## 已知边界

- 所有新函数都只消费 `BoundaryFrame.sample_ring()` 烘好的 360 点环表：边界形状 / 形变 /
  缺口仍只在 `core/` 算一次，C++ 不重建边界数学，避免两套实现漂移。
- 只搬纯几何：顶点/索引/颜色包络/分段都在原生层；状态、颜色选择、CanvasItem 提交、
  字体排版和判定逻辑仍留在 GDScript。
- `strip` / `chevrons` 只在 Path 重新投影（环变形、镜头旋转/缩放）时被调用；静止时沿用
  `PathStroke` 的缓存，原生层不参与。
- `draw_batch` 的图元顺序就是绘制顺序；调用方在切换到「引擎直接绘制」的图元（文字、
  带旋转的贴图）之前必须先 `flush()`，否则顺序会变。
- 合批图集按皮肤/缩放取整缓存；横截面宽度变化超出图集宽度时会退回逐条绘制
  （例如 Seek 条的厚度动画）。
- MultiMesh 故事板图集上限 4096×4096（全部贴图需装进同一张图集，按去重后的素材
  槽位总像素估算）；超限/缺素材时退回原生 canvas 路径，不做分页或流式图集。
  图集重建为整张重打包（首次加载会卡顿一次），尚未做增量更新。
- 这些函数按主线程设计，没有锁，也不要从工作线程调用。
- 每次 Godot 升级 minor 版本都要重新编译扩展；Linux 二进制要求 glibc ≥ 2.34。

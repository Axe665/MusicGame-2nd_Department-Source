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
| `.set_textures(textures, sizes, boost, version)` / `.draw_layer(canvas, indices, ms, ...)` | 直接向 CanvasItem 提交一层故事板 | `Preview3D._draw_storyboard_layers` 的原生直绘 |
| `local_points(ring, gaps, locals, ring_xform, camera_xform, projection, viewport)` | `PackedVector2Array` 屏幕点（Path 本地极坐标 → 设计 → 相机） | `Preview3D._path_local_design` + `project_design` 逐点 |
| `arc_runs(ring, gaps, start_deg, span_deg, steps, scale, pull, split, ring_xform, camera_xform, projection, viewport)` | `Array[PackedVector2Array]`，按缺口切段（`split=false` 时跳过缺口保持一段） | `Preview3D._arc_point_scaled` 循环 + 屏幕中心 lerp |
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

输出与 GDScript 版**逐元素完全相等**（float32 运算顺序一致，double 中间量也照搬），
`tests/test_runner.gd` 的 `test_native_ribbon_diff` / `test_native_path_geometry_diff` /
`test_native_fx_geometry_diff` / `test_native_render_geometry_diff` 守着这条约束。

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

## 已知边界

- 所有新函数都只消费 `BoundaryFrame.sample_ring()` 烘好的 360 点环表：边界形状 / 形变 /
  缺口仍只在 `core/` 算一次，C++ 不重建边界数学，避免两套实现漂移。
- 只搬纯几何：顶点/索引/颜色包络/分段都在原生层；状态、颜色选择、CanvasItem 提交、
  字体排版和判定逻辑仍留在 GDScript。
- `strip` / `chevrons` 只在 Path 重新投影（环变形、镜头旋转/缩放）时被调用；静止时沿用
  `PathStroke` 的缓存，原生层不参与。
- 这些函数按主线程设计，没有锁，也不要从工作线程调用。
- 每次 Godot 升级 minor 版本都要重新编译扩展；Linux 二进制要求 glibc ≥ 2.34。

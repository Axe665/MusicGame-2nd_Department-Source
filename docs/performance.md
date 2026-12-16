# 性能对照：Estella / WACCA

这份笔记记录 2026-12 对 Estella（同引擎的商业参考）和 WACCA（Lily 开源重实现）的对照结果，以及对我们自己热路径的实测。结论先行：**核心判定/逻辑 CPU 没有一处 ≥0.5ms 的低风险改动可拿**；渲染/特效侧的合批（PERFECT 光扇采样表、火花单次提交）是已落地的例外。真正的架构差异在 3D MultiMesh，照搬不划算。

## Estella（已用 REA 验证出货文件）

对象：`Estella Demo/data_ESTELLA_windows_x86_64/ESTELLA.dll`，sha256 `ffc1c90925d41f7b6daa7093a6fc961101f6a95f44d8767411c442b6070f2d3a`，.NET 8，引擎 Godot 4.7.2（和我们同版本）。

- **音符渲染**：每种材质一个 `MultiMeshInstance3D`。`NoteRenderer` 持有预分配的 `float[]`，容量按 16 → 翻倍增长；每帧把整个 `Capacity * stride` 缓冲用 `RenderingServer.MultimeshSetBuffer` 提交一次（**没有 dirty 检查**，未用槽位也照传），`VisibleInstanceCount` 只在数量变化时写。draw call 等于音符场景里的网格层数，与音符数无关。
- **可见性**：`NoteVisualManager` 把音符按 1 秒分桶（`NoteChunks`），`ScanRange` 只给当前时间窗内的桶算可见性；`ActiveNotesList` 在插入时二分保持有序，**不每帧排序**；热路径复用 `List`/`HashSet`，基本零分配。
- **生成与预热**：`LoadChartSystem` 每帧最多花 3ms 生成音符，并用 `SpawnScanWindowNow` 先铺当前窗口；`GameplayPipelineWarmup` / `PrewarmProbe` 在进谱前把 MultiMesh 和管线跑一遍；`GameScenePreprocessor` 还在 `Task.Run` 里预实例化游戏场景，主线程只做粒子缓冲重同步。
- **质量档**：0–4 档的 3D 缩放为 1.0/0.8/0.72/0.62/0.55（forward_plus 非 Apple 时用 FSR1）；≥3 关音符阴影、环境粒子降到 50%；=4 再降到 25%、关辉光并丢 HDR2D；≥3 的 Screenlight 改单环。

## 我们的试玩（10k 音符 / 200 关键帧压力谱）

测量方式：`godot --headless --path . res://tests/perf_harness.tscn -- --scenario=playtest_fx --notes=10000 --keys=200 --frames=40 --warmup=15`。headless 仍会录制 `_draw` 命令（不做 GPU 光栅化），所以 `sections` 可用；需要 `draw_calls_2d` 时才用 `xvfb-run`/真机。当前分层耗时：

| 层 | ms/场景帧 |
|---|---|
| path | 1.54 |
| notes | 0.99 |
| hud | 0.16 |
| hold | 0.20 |
| track | 2.13 |
| cursor | 0.02 |

这张表是修正采样时间推进后的真实每帧平均。之前 `perf_harness` 的采样 lambda 按值捕获 `beat`，`beat += 1/60` 每次调用都从 400.0 重算，画面实际停在 400.0167；120 帧只重绘一两次，`sections` 被分母稀释。现在用 `index` 驱动时间，所有场景层每帧重绘。

单条 Path 的 0.41ms 拆分是旧测量：`_path_stroke_runs`（缓存命中）0.12、两条 `NoteBand` 条带 0.08、履带纹 0.05、箭头 0.04、星头/尾环/等待环约 0.11。路径仍是几何录制成本，不是某一处浪费。

## 不限帧下的主线程提交成本（2026-12）

试玩真实谱、1920×1080、`--bench-unlimited`（vsync off）时 GPU 只占 0.28–0.44ms，
帧率由主线程决定。用 `frame_pre_draw`/`frame_post_draw` 把一帧拆成
`_process` / `RenderingServer.sync()`（canvas `_draw`）/ `draw`（提交+present）三段测出：

| 项 | 改法 | 前 | 后 |
|---|---|---|---|
| 环形 ribbon 网格 | 三个环带不再每帧 `ImmediateMesh.new()` + 逐顶点 `surface_add_vertex`；顶点写进复用的 Packed 数组，拓扑不变时 `surface_update_vertex_region` 原地刷新 | mesh 0.77ms | 0.38ms |
| 环上采样 | `BoundaryFrame`/`BoundaryShape` 的 `sample_ring()` 直接给 `PackedVector2Array` + `PackedByteArray`，热路径不再每帧造 192×3 个 `Dictionary` | sync 1.67ms | 1.56ms |
| 红区预读窗口 | `_draw_red_regions` 先在拍号上挡掉还没进预读窗口的区域，不再为全部 350 个红区每帧算一次 `approach` | limit 0.95ms | 0.02ms |
| Path 轨迹几何 | `NoteBand.build_strip` 的三角网格与箭头/履带纹采样按 run 缓存到 `PathStroke`，重新投影/裁切才作废 | path 0.34ms（静态环段） | 0.21ms |
| 小节线 | 144 点设计坐标采样按形状键缓存，键不变就跳过 | bar 0.16ms | 0.05ms |

示例谱（环在形变）`proc` p50 **1.00 → 0.66ms**，帧时间 p50 **2.57 → 2.27ms**；
1029 音符真实谱（静态环）`sync` p50 **1.67 → 1.44ms**，帧时间 p50 **2.79 → 2.31ms**。

环上采样这行在 HUD/FX 恢复同帧重画（`91acb34`）之后重测：1029 音符真实谱
（1920×1080、`--bench-unlimited`、3 次取 p50）`sync` **1.67 → 1.56ms**，
帧时间 **2.56 → 2.44ms**，`proc`/`draw` 不变。`pair_at()` 在不形变时也返回
`from == to`，所以这 192 点以前每帧都要走一遍「字典→lerp→字典」；现在只走 Packed 数组。
字典版 `sample_points()` 保留给判定/校验/测试，内部改为由 `sample_ring()` 生成。

> HUD / FX 层**不做**降频或按输入签名跳过重画：游戏内元素必须和场景保持同一刷新节奏。
> 实测该项能省 0.16ms，但会让 HUD 与音符不同步，已按此约定回退。
> 2026-12 补充：这里的「不跳过」指**不降频**——HUD 仍然按显示值签名重画（见下节），
> 数值改变的当帧就画，不做定时门限；连击在单独的 combo 层，和音符同帧。

## 帧率上限 / 垂直同步（2026-12）

`App.apply_frame_cap()` 是唯一写帧率档位的地方，档位和 vsync 成对写，否则设置会静默失效：
`60/120/144/240` → `Engine.max_fps` = 该值且 **vsync 关**（60Hz 屏上开 vsync 的话 120/144
只会跑 60，等于没设）；「垂直同步」→ `max_fps = 0` 且 vsync 开（跟随显示器）；「不限」→
`max_fps = 0` 且 vsync 关。视频导出（`core/video_export.gd`）和 `--bench-unlimited` 用同一对语义：
导出期间 `max_fps = 0` + vsync 关保证逐帧确定性，结束用 `restore_frame_cap`（即
`apply_frame_cap`）整套恢复；主界面/试玩的静止降帧只临时改 `Engine.max_fps`（60/30），
恢复时同样回调 `apply_frame_cap`，不会把 vsync 留在导出或降帧的档位上。

## 试玩：3D 子视口与 HUD 的惰性重画（2026-12）

`Preview3D` 的 3D 子视口以前在 `playtest_mode` 下恒为 `UPDATE_ALWAYS`：1029 音符真实谱、
静态环、静态镜头的 40 帧里 40 帧都在重渲染。实际上这个子视口里只有环网格（形变时变）、
镜头（view 关键帧 + 鼠标倾斜）和环材质/画质，音符、HUD、轨道光、故事板、BGA 全在 2D 层。
现在只在 `view_changed` 或 `_force_3d_frame`（显隐切换、改分辨率/抗锯齿）时渲染：
同一场景 40 帧 **40 → 0** 次渲染，`playtest.work_p50` **1.79 → 1.62ms**（3 次 p50），
`draw_p50` **1.48 → 1.30ms**。

HUD 两层同样按显示值重画（`Preview3D.invalidate_hud_if_changed()`，判定结果一落地就在同一帧
调用）：进度带 0.1% 量化（弧长 1/1000 圈，只有仪表弧上的抗锯齿像素会差 ≤35/255）、准度按
0.01%、评级/曲名/难度/用时按秒、选项串入签名；值变的那一帧就画，静止帧跳过。连击仍在 combo
层与场景同帧。`hud` 分层耗时 0.07–0.08 → 0.00–0.01ms。编辑器预览的 `hud_live` 还画洋葱皮/
边界手柄，保持每帧重画。

红区这行是 `91acb34` 之后最大的一笔：真实谱有 350 个 `red(...)` 区域，但每一帧只有
1–3 个真的在判定窗口里；旧实现每帧对全部 350 个区域算一次 `approach`（343 个还离得
很远、`state.z == 0` 什么都没画），`limit` 层 0.95ms 全花在这上面。现在先按拍号
（`t >= end_beat` 结束、`start_ms > now_ms + travel_ms` 还没进窗口）挡掉，
进度公式和 `TimingMap.approach` 逐点一致（`test_red_region_approach_window` 守着）。
改后 1029 音符真实谱（1920×1080、`--bench-unlimited`、3 次取 p50）帧时间 p50
**2.44 → 1.73ms**，`sync` **1.56 → 0.88ms**，`proc`/`draw` 不变；`limit` 层 0.95 → 0.02ms。
同一拍号（28.1 拍，红区激活）冻结截图 A/B：改前/改后逐像素差异 0.29–0.59%，
与同代码重跑两次的 0.21–0.46% 同量级。

**Path 跨条合批没有做**：这份真实谱只有 4 条 path（67–79 拍），`path` 层实测
0.15–0.25ms（不是 1.14ms 的压力谱）；条带本身已按 run 缓存，跨条合批要把不同贴图的
提交拆成两遍、并改变多条 path 重叠时的绘制次序，收益 <0.1ms 而像素一致性无法保证，
所以按「收益不足就回退」处理。同理未做：整帧一次 `add_surface_from_arrays` 需要贴图图集，
现在 edge/core 是两张不同的贴图。

## 原生几何模块（2026-12）

`addons/tamaki_draw/` 是一个 C++ GDExtension 单例，把环带和 Path 的**纯几何**搬出 GDScript。
一次跨语言调用返回整段 Packed 数组，替代原来的逐顶点 `surface_add_vertex`（一帧 3456 次、
约 0.25µs/次）。材质、颜色、透明度、绘制顺序不动；边界/相机数学仍只在 `core/` 里实现一次。

| 项 | 改法 | 前 | 后 |
|---|---|---|---|
| 环形 ribbon 顶点/UV | `TamakiDraw.ribbon()` 一次算完三个环带，`surface_update_vertex_region` 原地写 | `[perf] mesh` 0.24–0.28ms | 0.09–0.13ms |
| Path 条带三角网格 | `TamakiDraw.strip()` 替代 `NoteBand.build_strip`（只在重投影时调用） | 每条 96 点 0.058ms | 0.013ms |
| Path 箭头/履带采样 | `TamakiDraw.chevrons()` 替代 `_chevron_samples`（只在重投影时调用） | 每条 0.082ms | 0.019ms |

示例谱（环在形变，1920×1080、Vulkan、`--bench-unlimited`、3 次取 p50，同机还有别的 agent 在跑）：

| | proc | sync | draw | frame | fps p50 |
|---|---|---|---|---|---|
| 改前 | 0.57 | 0.90 | 0.28 | 2.02 | 436 |
| 改后 | 0.44 | 0.89 | 0.28 | 1.91 | 456 |

`sync`/`draw` 不变是预期：这次只减少 `_process` 里的几何生成，不减绘制提交。
上一节记录的 1.73ms 是安静机器上的数字，和这里的 2.02ms 不能直接相减。

1029 音符真实谱（静态环）**没有变化**：`proc` 0.43 → 0.43，帧时间 1.72 → 1.73ms。
环不形变、镜头不动时 ribbon 本来就不重建，Path 也命中缓存，原生层没有活干。
原生几何的收益只在「每帧重建」时兑现：单独测形状过渡段（12.0→13.0 拍逐帧推进，4 条可见 path，
60 帧 ×3 次）`path` 0.44 → 0.38ms、`mesh` 0.28 → 0.13ms。

一致性：`test_native_ribbon_diff` / `test_native_path_geometry_diff` 把原生输出与 GDScript
实现逐元素比较（普通环、带 gap、宽度变化、零长度退化段、全 gap、开/闭条带、重复点、
箭头 offset/间距/过短轨迹），全部 `==` 相等，没有容差。同拍点冻结截图 A/B 逐像素差异 0。

回退：`core/native_draw.gd` 的 `NativeDraw.available()` 探测单例；库没加载、符号缺失或
平台没有预编译库时自动走原 GDScript 实现。`bin/` 里的四个库（Linux/Windows × debug/release）
必须提交，因为 CI 不编译原生库。

**不要**在 GDScript 里直接写 `TamakiDraw.xxx`：扩展缺失时那是解析错误，回退代码根本跑不到。

### 2D 图元批（2026-12，Path / Hold / Notes / 爆点 / HUD 仪表）

第二批（phase 2）：逐图元的 `Dictionary` 换成原生 `TamakiDrawBatch`（Packed 数组入参、
`submit()` 在 C++ 里直接提交），圆的扇形/弧采样/箭头展开都在原生层；旋转贴图块
（Path 箭头）不再 `draw_set_transform`，改成把仿射算进 4 个角点；HUD 的进度/准度四条 AA 弧
+ 两个圆合成一次提交。`--scenario=playtest` 的 draw call 35 → 23，`playtest_fx` 81 → 69。

同一个问题在 2D 侧更严重：引擎的 canvas 批处理只合并相邻的**同贴图四边形**命令，
折线 / 弧 / 圆 / 多边形各自是独立命令或 triangle strip，一层里几十个图元就是几十个 draw call。
`DrawSink`（`charter/draw_sink.gd`）把一层的绘制按顺序攒成一份几何，`flush()` 时一次
`canvas_item_add_triangle_array`；合批图集（`NoteSkin.draw_atlas`）让横截面、字形、菱形共用
一张贴图。方法名和签名与 `CanvasItem.draw_*` 一致，所以层里的绘制代码只是把 `canvas`
换成 sink；原生批次不可用时 sink 逐个转发给 CanvasItem，等同旧路径。

`perf_harness --gpu` 的 `draw_calls_2d`（同一台机器，`--scenario=playtest` / `playtest_fx`）：

| 层 | 改前 | 改后 |
|---|---|---|
| paths | 43 | 2 |
| holds | 24 | 1 |
| notes（含字形/菱形） | 13 | 6 |
| 爆点（fx） | ~100（14 个爆点） | 2 |
| HUD 文字 | 16 | 16（`TextLine` 逐行，未动） |
| **playtest 合计** | **112** | **52** |
| **playtest_fx 合计** | **211** | **92** |

sections 每帧（`--scenario=playtest`）：paths 0.28ms、holds 0.05ms、notes 0.17ms（改前
paths 6.39ms、holds 0.97ms、notes 2.35ms —— 差值主要来自逐条 `canvas_item_add_*` 的跨语言
与命令分配开销）。

逐像素：合批图集把横截面按列铺满、字形/菱形底部对齐并四周补 1 纹素复制边，v 区间映射到
图块自己的行，所以采样与单独贴图逐行对齐；`test_native_draw_batch` 逐元素比较 band=strip、
circle=circles、poly=aa_stack。同拍离屏 A/B（1600×900、`--fixed-fps 60`、24 帧覆盖
Path/Hold/字形/爆点，基线连跑两次逐位相同）：

| 渲染后端 | 24 帧差异像素 | 单帧最多 | 最大通道差 |
|---|---|---|---|
| Vulkan（默认 Forward Mobile） | 2036 / 34.6M（0.0059 %） | 168 | 90（路径箭头四边形边缘） |
| OpenGL（`--rendering-driver opengl3`） | 3 | 3 | 8 |

回退（`NativeDraw._backend = null`，纯 GDScript）与基线 **逐位相同（0 像素）**。
差距全部落在两张「按图块采样」的图元上：关掉 `quads`（箭头/履带纹四边形）后 24 帧差异
归零（0 像素）；关掉贴图四边形（字形）后剩 1757。同样的四边形在离屏单测里与单独贴图逐位一致、图集图块
与原贴图逐像素一致、uv 也是整数纹素对齐，所以这是 Vulkan 采样一张约 1000×64 贴图里
64×64 图块时的过滤精度差异（同一帧 OpenGL 只差 3 像素），把箭头放回独立贴图能归零但要
多 44 个 draw call（39 → 83），因此保留合批、记录为已知差异。测量时基线要与待测版本
在**同一负载下背靠背渲染**：预览的取帧相位会随机器负载轻微漂移（同一棵树不同负载下也能差
整屏），不是本改动引入的。

**不要**再按「小节线只在拍线上变化」去缓存它的几何：`TimingMap.approach()` 按毫秒连续推进，
小节线每帧都在从圆心往外飞，能缓存的只有环的设计坐标采样。
`MultiMesh.buffer` 整缓冲提交在本项目实测比逐实例写入慢约 23%（见下节），也不要用。
`ArrayMesh.surface_update_*` 只写 GPU 缓冲，`surface_get_arrays()` 回读仍是旧数据，
所以 `tests/test_runner.gd` 的 `test_ribbon_arrays` 只校验几何，像素一致性靠同拍点截图 A/B。

## 差异与可借鉴性

- **MultiMesh 不平移**：我们的音符和 Path 是 2D 条带，已经按贴图合批（1k / 10k 音符都是 120 个 2D draw call）。再上 MultiMesh 在 #202 失败过，实测也没有收益。4096 实例微基准里，逐实例写入 0.402ms，整缓冲构建 + `set_buffer` 0.493ms，GDScript 反而慢约 23%。
- **扫描窗口已有等价物**：`_notes_in_range` 对按拍排序的数组二分，`_visible_paths` 用前缀表 + 二分；不需要 Estella 的 1 秒分桶。
- **可借鉴但收益不够**：
  - 排序缓存：`_notes_in_range` 按 `chart._note_stamp()` 失效；拖动音符时不再整谱过滤 + 排序，而是拿拍号快照逐颗比对，只把拍号变了的几颗从缓存里摘出来插回正确位置（1 万音符、每帧 5 次窗口：约 7ms → 约 1.1ms），松手后一次性重建。`_draw_notes`/`_draw_holds` 改成反向遍历这份排序缓存，不再每帧对窗口 `sort_custom`；同拍叠放次序仍是 Anchor 压底、Bell 最上，逐像素对比一致。notes + holds 合计约 0.8ms，所以 `perf_harness` 的 playtest 场景里这些改动低于噪声（<0.05ms），收益在拖动那条路径上。
  - 条带法线复用：同一条 Path 的黑边和色芯各跑一次 `NoteBand.build_strip`，共享法线/斜接可以省约 0.04ms/条；不够阈值。
  - 轨道光每条光带原来要建 outer/inner/两个颜色数组再拼一次；现在只建一个多边形（外缘正向 + 内缘反向），火花索引也写进预分配数组。顶点顺序不变，逐像素对比一致；`playtest_fx` 的 track 层从 2.17–2.21ms 降到 2.12–2.14ms（40 帧 A/B，约 2%）。
  - 采样数 96 → 64：能省约 0.1ms/条，但会牺牲长 Path 的圆滑度。
  - 进试玩预热一帧：只影响第一帧，不是每帧成本。
- **不值得做**：把 2D 条带改成 3D 实例网格；我们的环边界是可变形的，Path 几何必须逐帧重建，Estella 的“固定网格 + 实例变换”前提不成立。

## WACCA 轨道光

`Lily/crates/wacca-render/src/effects.rs` 里的 2D 光带是**没有特效数据时的 fallback**。真实街机是 Cascade 粒子 `vo_ftap000_00`（材质 `vMX_2_Tap_000`，半径 188，判定环处留缝，松手 0.17s 后和环白边一起直接消失，没有淡出）。

我们的轨道光现在按 WACCA 的连续传感器模型走：悬停弱光、按住强光都直接跟随光标角度，不再吸附轨道或做 100ms 换轨缓动；每次判定输入单独闪一下并爆一簇火花。线处最亮、向内到 0.45、悬停 0.10、按住 0.30、固定 30°；实验粒子层默认关。

快速划动基准：`godot --headless --path . res://tests/perf_harness.tscn -- --scenario=playtest_swipe --notes=2000 --keys=200`，RX 7600M XT / OpenGL3。按住 + 粒子全开、每帧约 12°：

| | frame p95 | track 层 |
|---|---|---|
| 吸附 + 单点粒子 | 4.28ms | 0.44ms |
| 连续跟随 + 跟随粒子 | 4.04ms | 0.40ms |

表里的 frame p95 是帧间隔（含引擎地板）。当时另记的 `process_ms`（`Performance.TIME_PROCESS`）在 headless 下读数不可靠，已从 harness 移除；现在看帧内计时的 `work_*`。

## PERFECT 光扇与粒子

粒子层和命中光以前每个火花、每条光带各自调 `BoundaryFrame.point_at()` 求一次环上位置。
密集段落一帧几百次，每次都带一次字典分配，帧时间就是这么尖出去的。

现在特效走一张「环上每度一个点」的采样表：`BoundaryFrame.sample_points(360)` 每帧只算一次，
火花、命中光带、悬停光带都从表里线性插值（1° 的弦高误差在 300px 半径上约 0.01px）。
火花也从逐个 `draw_circle` 改成一次 `canvas_item_add_triangle_array` 提交。

压力场景：`--scenario=playtest_fx --notes=10000 --keys=200`，每帧都有命中，光扇/爆点/火花预算打满。
headless 只能量 CPU（引擎地板约 6.9ms）：

| | frame p50 | frame p95 | frame max | 火花绘制 | 命中光扇 | track 层 |
|---|---|---|---|---|---|---|
| 改前（旧基线） | 12.50ms | 13.83ms | 14.99ms | 1.44ms | 1.46ms | 1.96ms |
| 改后（旧基线） | 10.05ms | 11.37ms | 11.87ms | 0.96ms | 1.10ms | 1.39ms |

这组是 2026-11 的历史测量，引擎版本/场景已变；当前 HEAD 的 `playtest_fx` 是 **p50 8.66–9.01ms / p95 9.99–10.40ms**（40 帧，headless，含引擎地板），不要和上表直接相减。

## 度量注意

- `PERF playtest.sections` 在 headless 下仍有意义：`_draw` 会录制绘制命令，只是不做 GPU 光栅化；`draw_calls_2d` 才是 0。要看真实 GPU/绘制调用必须用 `xvfb-run` 或真机。
- `bench_preview` 现在按引擎帧（`bench_frames`）做分母，并在采样前 `reset_bench()` 清掉 warmup；之前用 `_perf_frames`，它每 2 秒会被调试打印清零，慢场景会变成累计值。
- CI 的 `perf` job 比的是帧内 CPU（`work_p50/p90`：节点 `_process` + 绘制阶段），不跑 GPU；它不阻塞合并。
- 换机器或换 runner 后，用 `--write-baseline=res://tests/perf_baseline.json` 重记基线；`calibration_ms` 只按算力缩放容差，不能替代重记。

## Path 几何缓存（2026-12）

1294 音符谱（`chart.lbp`）的 path 段实测：`path` 层 1.0–1.3ms，其中大部分是 GDScript
每帧重建轨迹几何和装饰，不是 draw call。图集/合批已验证无收益：Godot 4.7 的
`TYPE_POLYGON` 本身不参与合批，纹理换成图集 draw call 不会减少；把多条三角带合成一次
`triangle_array` 的收益也被额外的 Packed 数组拼接抵消。本次只保留纯 CPU 的缓存/减少中间数组：

| 项 | 改法 | 前 | 后 |
|---|---|---|---|
| 轨迹端点 | `_path_screen_point(0/total)` 每帧各算一次，改为复用 `PathStroke.points` 的首尾采样 | 0.09ms | ~0 |
| Path 静态设置 | 组透明度、BPM、spawn/fall 拍每帧重算 `beat_to_chart_ms`；改为按 `chart.version + flow_scale` 缓存到 `PathStroke` | 0.06ms | 0.02ms |
| BoundaryFrame | 形状不变时（`from == to`）仍每拍新建；改为按 `_mesh_key` 复用 frame 和 `point_at` 缓存 | 0.03ms | ~0 |
| 箭头/履带四边形 | 每帧每只重新 `normalize` + 写 4 个角点；采样重建时烘成扁平 `PackedVector2Array`，每帧只重填颜色 | 0.10ms | 0.03ms |
| 箭头颜色 | 每只 4 次 `colors.append`；改为按颜色分段，用 `PackedColorArray.fill`/缓存段拼接 | 0.08ms | 0.02ms |
| 箭头采样 | `miter`/避让逻辑不变，仍按 run 缓存（投影不变时不重算） | — | — |
| 贝塞尔/圆头装饰 | 圆头已是 MultiMesh；`draw_circle`/`draw_arc` 保留原样（换贴图会改变 AA 且高 DPI 会糊） | — | — |

受控基准（`Preview3D.draw_layer("path")` 连跑 240 帧，1294 音符谱 74.0→78.0 拍，
headless，同一台机器同负载）：`path` p50 **1.56ms → 0.82ms**（约 −47%）。
真机 `--bench` 的 path 活跃帧同一段从 0.49–0.59ms 降到 0.34–0.38ms（约 −35%，机器负载会放大波动）。

逐像素一致性：1294 音符谱在 76.5 / 77.5 / 79.0 / 80.5 拍冻结截图，改前改后差异 **0**（3D 环、
path、hold、notes 全开，关闭鼠标倾斜与 HUD 动画）。示例谱同样的封顶测试差异 0。

未采用：通用纹理图集、跨 run/跨 Path 的一次 `canvas_item_add_triangle_array`。前者不减少
Polygon 批次，后者在 4 个可见 Path 的实测里因为 GDScript 逐顶点拼接比原绘制更慢。
装饰层的 `draw_arc`/`draw_circle` 也没有换成三角形：几何能省，但 AA 边缘会变，达不到逐像素一致。

## Path 可读性预算（2026-12）

- 采样：`_path_sample_rels` 在原有 28/40–64/96 点数预算内，按本地设计坐标的转弯角把
  采样点挪向弯处、直段留稀；直线与等曲率圆弧保持均匀。结果缓存在 `PathStroke.sample_rel`，
  只有 `count`/时长变化才重算；裁切按这份采样二分求精确切口，几何与判定不变。
- 密集方向提示：`visible_count > 24` 不再整条关掉箭头；活跃 Path 保持密间距，其余把
  箭头间距放大到 3–7×，履带纹理仍只在非密集时画，箭头仍按 Path 合批提交。
- 重叠：每条 Path 在 `PathStroke` 上缓存 8 档稳定明度，按叠放顺序单调加深；活跃 Path
  固定最亮、最后绘制；非活跃再压到 `0.82 × PATH_RELAY_DIM`。
- 擦除前沿：`set_path_erased_to` 的量化从 1/128 提到 1/256，`path_cuts` 版本号和
  `visual_fraction` 缓动不变。
- 真机回归（Vulkan - Forward Mobile - RADV NAVI33，`playtest_fx --notes=1000 --keys=200
  --warmup=600`，重复运行）：`path` 层 1.16/0.90（中位 1.03ms）→ 0.96/0.95/0.97
  （中位 0.96ms）；帧 p50 11.1–12.8 → 11.3ms，p95 12.7–15.0 → 12.4–12.8ms；
  2D draw calls 全层 421–467 → 448–461。路径层没有超过 15% 的回归。


## 2026-12-06：边界缓存 + 原生 FX 合批

上一版把「环上每度一个点」的表建好了，但每次查表仍会经过
`_fx_ring_point() -> _fx_ring_table() -> _frame_for() -> _mesh_key()`：
`_mesh_key()` 每次都要用 `%s>%s:%.4f` 拼一个新字符串。一帧 2000+ 次采样、
每颗音符/光带/火花都查一次，字符串和 `_pair_at()` 成了所有渲染层共同的隐形成本。

### 改动

- `_frame_for()` 先按 `chart` 身份 + 拍号直接返回缓存 frame；形状键没变时也把当前拍号
  记回去，避免别的调用者插进来一次就污染整帧的快速路径。
- `NoteBand.draw()` 的条带几何改走 `TamakiDraw.strip()`（此前只有 Path 条带走原生）。
- `_draw_glow_bands()` 一次把所有灯的「角度 + 半径缩放」铺平，交给
  `TamakiDraw.project_ring()` 批量查表 + 透视投影；缺口仍是 `Vector2.INF`。
- `_draw_track_sparks()` 把角度/半径/尺寸/寿命/颜色交给 `TamakiDraw.sparks()`，
  原生层一次生成顶点、颜色、索引；后端缺失时自动回退原来的 GDScript 循环。

### 实测（`perf_harness`，10k 音符 / 200 关键帧，headless，同一台机器）

`playtest_fx`（每帧都有命中，光扇/爆点/粒子打满）：

| | frame p95 | work p95 | path | hold | notes | track |
|---|---|---|---|---|---|---|
| 改前 | 12.68ms | 5.78ms | 0.99 | 0.30 | 1.15 | 3.43 |
| 改后 | 6.92ms | 0.01ms | 0.87 | 0.23 | 0.66 | 1.02 |

`playtest`（正常命中率）：

| | path | hold | notes | track |
|---|---|---|---|---|
| 改前 | 0.98 | 0.16 | 0.59 | 0.12 |
| 改后 | 0.84 | 0.13 | 0.37 | 0.07 |

### 设置矩阵（120 帧，`high` / `ultra` / `mid` / `low` 与单项开关）

- `note_detail_fine` 对 60° 音符没有成本差（`steps` 下限 16 吃掉了 4°/6° 的差别）；
  它只对更宽的音符生效，保留为空档位而不是制造视觉差。
- `note_glow`、`cursor_trail`、`show_perfect_fx` 的 CPU 成本都 <0.05ms，属于纯视觉项。
- 真正影响 CPU 的是 `track_glow` / `fx_budget` / `track_particles`：
  `track_particles` 关掉时 `playtest_fx` 的 track 层从 1.02 降到 0.57ms；
  `fx_budget=light` 把命中光带减到一条，`band` 从 1.25 降到 0.44ms。
- 3D 环的开销不在这些 `sections` 里：`use_3d_ring=false` 时 llvmpipe 帧时间
  13.0 → 9.6ms；`ring_3d_scale` / `msaa_3d` 需要先 `apply_ring_quality()` 才生效。
- 2D MSAA 在 llvmpipe 上 0/2×/4×/8× 的帧时间差 <0.4ms，不作为 CPU 优化项；
  真机弱 GPU 仍建议低档关掉。

### 逐像素一致性

冻结同一拍、关闭鼠标倾斜与墙钟动画，用同一份场景分别跑改前/改后：

| 场景 | 最大通道差 | >1/255 像素 | PSNR |
|---|---|---|---|
| high（3D 环） | 3 | 7 | 91.1dB |
| low（3D 环） | 1 | 0 | 104.1dB |
| ribbon 画法 | 18 | 5164（全在 AA 边缘） | 53.7dB |
| 1920×1080 | 118 | 11308（同代码重跑也在 36/13403 量级） | 58.3dB |

high / low 基本逐像素相同；ribbon 的差异是绘制合批顺序变化带来的 1px 抗锯齿边缘，
几何位置没有移动；flat / 1080p 的差异小于同代码两次启动的噪声。原生几何本身由
`test_native_fx_geometry_diff` 按 0.001px 卡住（240 个采样点、120 个火花）。

## 2026-12-06 第二轮：原生投影 + 设置矩阵

### 新增原生投影

`TamakiDraw.project_points(points, ring_xform, camera_xform, projection, viewport)`：
把任意设计坐标点整批投到屏幕，和 `Camera3D.unproject_position` 同一条公式。
GDScript 包装在 `core/native_draw.gd`，缺失时回退到逐点 `project_design`。

- `_draw_length_band()`：先把条带采样点算成设计坐标，再一次性投影；不再每点跨语言。
- `_path_screen_points()`：Path 的 28–96 个采样点一次投影；`PathStrokeProbe` 仍可覆盖这个 seam。
- `_track_fill_soft_wedge()`：轨道柔光楔形用现有 `project_ring` 一次投影，替代逐点
  `_fx_ring_point` + `project_design`。

`test_native_fx_geometry_diff` 增加 `project_points` 的 0.001px 对照。

### 本轮数字（headless，60 帧）

| 场景 | paths | holds | notes | fx（hits / pops / pulses） | hud | track |
|---|---|---|---|---|---|---|
| `playtest` | 0.72 | 0.17 | 0.33 | 0.01 | 0.15 | 0.05 |
| `playtest_fx` | 0.95 | 0.32 | 0.67 | 1.52（0.55 / 0.56 / 0.42） | 0.23 | 1.02 |

- 轨道柔光楔形改用原生 `project_ring` 后，`playtest_fx` 的 track 从约 1.10ms 降到约 0.86ms（同机重复运行有 ±0.1ms 抖动）。
- Path 采样整批投影后，paths 从约 0.80ms 降到约 0.72–0.76ms；notes 从约 0.29ms 降到约 0.27ms。
- `fx` 层是“每帧都有命中”的压力场景；正常 `playtest` 的 fx 接近 0。
- `playtest_fx` 的 fx 拆分为 hits / pops / pulses，便于后续单独优化。

### 设置矩阵

`tests/perf_harness.gd` 新增：

```bash
# 预设：ultra / high / mid / low
... -- --scenario=playtest_fx --preset=mid
# 单项覆盖，可重复
... -- --scenario=playtest_fx --preset=high \
    --set=fx_budget=off --set=track_particles=off --set=use_3d_ring=off
```

支持 `fx_budget`、`track_glow`、`track_particles`、`note_glow`、`note_detail_fine`、
`cursor_trail`、`path_style`、`show_hud`、`show_perfect_fx`、`bar_lines`、
`ring_3d_scale`、`msaa_3d`、`use_3d_ring`、`aa_2d`。输出会回显 `preset` / `overrides`。

llvmpipe（Xvfb，`playtest`，60 帧）：

| 设置 | frame p50 |
|---|---|
| high | 10.98ms |
| high + 3D 环关 | 7.31ms |
| high + msaa_3d=0 + ring_3d_scale=low | 8.67ms |

CPU 侧的 `fx_budget=off` / `track_particles=off` / `track_glow=off` 已在本轮用同一套
`--set` 复测；低档预设不会自动关 3D 环，弱机仍建议手动关或后续把 `low` 预设切到 flat。

## 2026-12-07：渲染几何整体下沉原生层

这一轮把 `Preview3D` 里剩下的逐帧几何循环全部搬进 `TamakiDraw`，GDScript 只保留状态、
颜色选择、CanvasItem 提交和判定/拍号逻辑。所有函数都消费 `BoundaryFrame.sample_ring()`
烘好的 360 点环表，边界数学仍然只有 `core/` 一份。

### 新增原生 API

| 函数 | 替代的 GDScript |
|---|---|
| `local_points` | Path 本地极坐标 → 设计坐标 → 屏幕，逐点 |
| `arc_runs` | Tap/Hold/Limit/Seek 的 `_arc_point_scaled` 循环、屏幕中心 lerp、缺口分段 |
| `circle_points` | Seek 预警弧的理想圆投影 |
| `affine_arc` | Bezel 刻度圆环、屏幕仿射弧 |
| `pairs` | `NoteBand.draw_pairs`（Hold 身体、Limit 墙）的顶点/UV/索引 |
| `spiky` | 星形 + 命中四角星 |
| `chevron` / `chevron_quads` | Seek 箭形、Arrow/Tread 四边形 |
| `path_metrics` | Path 累计弧长 + 擦除分段 |
| `scale_points` | 命中爆点的整条音符放大 |
| `arc_grid` / `glow_lines` | 轨道光带网格投影 + 逐点余弦包络/颜色 |
| `wedges` | 轨道柔光楔形（外缘 + 透明内缘多边形） |

### 本轮数字（headless，60 帧）

| 场景 | paths | holds | notes | fx（hits / pops / pulses） | hud | track |
|---|---|---|---|---|---|---|
| `playtest` | 0.43 | 0.11 | 0.21 | 0.00 | 0.11 | 0.03 |
| `playtest_fx` | 0.61 | 0.22 | 0.39 | 1.01（0.21 / 0.49 / 0.31） | 0.16 | 0.86 |

对比上一轮：`playtest` 的 paths 0.72 → 0.43、notes 0.33 → 0.21、holds 0.17 → 0.11；
`playtest_fx` 的 paths 0.95 → 0.61、notes 0.67 → 0.39、fx 1.52 → 1.01（hits 0.55 → 0.21）。

### 视觉一致性

同一帧、同一场景分别跑原生与强制 GDScript 回退（`NativeDraw._backend = null`）：

| 场景 | 最大通道差 | >1/255 像素 | PSNR |
|---|---|---|---|
| 混合音符 + Path + 轨道光 + 爆点 | 228（AA 边缘） | 88 / 921600 | 50.6dB |
| 整圈 Seek | 228（AA 边缘） | 4502 / 921600 | 40.8dB |
| Limit 墙 | 1 | 0 | 112.5dB |

差异全部落在 1° 环表插值与精确边界求值的亚像素 AA 边缘上，肉眼不可见。

## 2026-12-07：渲染最优解调查与 Mobile 渲染器

### 先量清楚瓶颈

在 10000 音符压力谱、`playtest` 场景、1280×720、Xvfb + llvmpipe 下读取真实计数器：

| 场景 | Canvas draw calls | 图元 | 对象 |
|---|---|---|---|
| `playtest`（正常命中） | 113 | 5.8k | 14.1k |
| `playtest_fx`（每帧命中 + 爆点） | 420 | 19–21k | 14.3k |

结论：**不是 draw call 瓶颈**。ppy/osu 的 #3252 报告过 lazer 峰值 7k+ draw calls
反而拖慢 CPU；我们即使特效全开也只有 420。几何已经在 C++ 批量生成，GDScript 剩下的是
状态、颜色和 CanvasItem 提交，继续做纹理图集/实例化合批的收益低于风险。

真正的 GPU 成本来自透明填充（3D 环的 ring/glow/shadow 三层、轨道加法光带、爆点柔光），
以及渲染器本身的开销。

### 渲染器对比

同一场景、同一份代码，只切 `rendering_method`（Vulkan，llvmpipe，1280×720）：

| 渲染方法 | fps | frame p50 | p95 |
|---|---|---|---|
| Forward+（改前默认） | 63.2 | 15.76ms | 16.78ms |
| Mobile（改后默认） | 80.5 | 12.35ms | 13.22ms |
| OpenGL Compatibility | 80.8 | 12.24ms | 13.59ms |

draw calls / 图元完全一致（122 / 5.8k），差异来自引擎渲染管线开销。这个项目只有
无光照 3D 环和 2D Canvas，不使用 SSAO/SDFGI/体积雾等 Forward+ 特性，Mobile 是更合适的默认。

### 视觉差异

Mobile vs Forward+：

- 2D 覆盖层（音符、Path、Seek、Limit、HUD）逐像素相同；右侧 HUD、四角背景差值为 0。
- 3D 舞台/环有约 1/255 的平均通道差，集中在半透明表面排序和抗锯齿边缘；PSNR 42–43dB。
- Web 仍用 `gl_compatibility`，桌面保留 `自动 / Vulkan / OpenGL 兼容` 后端切换和崩溃回退。

### 改了什么

`project.godot`：

```ini
renderer/rendering_method="mobile"
renderer/rendering_method.mobile="mobile"
renderer/rendering_method.web="gl_compatibility"
```

`tests/perf_harness.gd` 原本就会在有渲染器时输出 `draw_calls_2d` / `objects`；本轮没有新增计数器。
游戏内调试叠层（`show_debug`）增加一行 `canvas draw calls`，方便在真机直接看批次数量。

## 2026-12-07：命中特效圆点实例化

`draw_circle` 在 Godot 的 2D 批处理里能合一部分，但不是全部。把命中特效的白闪、
光斑和中心点收进一张 64×64 的硬边圆点贴图 + `MultiMesh`，每实例一个颜色：

| 场景（1280×720，Xvfb） | Canvas draw calls |
|---|---|
| `playtest_fx`（改前） | 404 |
| `playtest_fx`（圆点实例化） | 367 |

- 约 −9%；`playtest`（正常命中）几乎不变，因为同一帧只有一两个爆点。
- 视觉：4 个爆点同屏逐像素对照，只有 75 个像素（占 0.008%）差 >8/255，全部落在
  一个爆点的核心环外缘——圆点贴图的抗锯齿比 `draw_circle` 略软。判定字不受影响。
- 圆点在 `fx` 层末尾统一提交，所以会盖在同一层自己的环上；都是同一色系的半透明，
  0.24s 的闪一下看不出来。
- 回退：`MultiMesh` 不可用时仍走 `draw_circle`。
- 注意：这降的是 CPU 提交，不是 GPU 利用率。continue 做纹理图集能再压一截，但会碰
  NoteSkin 的每宽度贴图缓存和透明排序，视觉风险大于收益。

### 试玩开局那一帧的卡顿

`--hitch-log` 在真机（RX 7600M XT / 240Hz / 无帧率上限）抓到的问题不是偶发，而是**每局开局必现**：

| 位置 | gap | 脚本 |
|---|---|---|
| 进局瞬间（countdown 结束） | 55–93ms | `_process` < 2ms |

根因是统一混音的**起播前同步预读**：`_wait_music_prefill()` 在 `_start_play()` 里忙等解码线程把 0.25s
源帧推进原生环（最多等 1s，实测 50–90ms）。这段时间画面完全不动，而音频线程不受影响，
所以表现为「只有画面卡」。

改法：把「开环 + 预读」提前到准备层（`_prepare_audio()` 结束时），起播时如果位置没变就直接复用，
不再重建环、不再阻塞。测量：`_start_audio()` 从 ~90ms 降到 **2.1ms**，开局那一帧的 gap 从 93ms 降到 42ms。

剩下的 ~40ms 不在脚本里（`_process` 全程 < 8ms，也没有 video 依赖：关掉视频同样有），
目前怀疑是引擎/驱动的首帧提交，继续用 `--hitch-log` 跟踪。

## 2026-12-09：真机 hitch 复现与两个误报/真阻塞

用户在 RX 7600M XT / 2560×1440@240Hz 上带 `--hitch-log` 跑了 5 局（Apollo 谱 1029 音符）。

### 开局 GO 帧（每局必现）

| 位置 | gap | process | draw | underruns |
|---|---|---|---|---|
| 倒计时结束、第一颗可打之前（beat ≈ −3） | 78–91ms | 0.9–1.5ms | 0–2.4ms | 0 |

脚本里没有这 80ms：`tex_pending=0`、`tex_cache=235`、`pipeline` 和下一帧完全相同。READY 层只是 `visible=false`，没有 free；首次懒创建（音符贴图、判定字字形、管线）都已经在 READY 阶段付过。剩下的时间是首帧 present/合成器重配/3D 子视口首帧，和上面「试玩开局那一帧的卡顿」是同一处，GDScript 侧没有可改的路径。

### 中段 953ms 阻塞

`gap_ms=953` 而 `frame_ms=270` 不矛盾：引擎把 `delta` 截到 `max_physics_steps_per_frame / physics_ticks_per_second`（默认 8 / 30 ≈ 267ms），所以 270 已经是封顶值，说明这是一次 ≥267ms 的真实阻塞。阻塞期间没有 `_process`，`_perf_frames` 不增长；该 2s 窗口里的 116 帧是阻塞前后的帧，`sections_ms[5]=8.36` 是「阻塞总时长 ÷ 116」摊到最后一层（hud）上的结果，不是 HUD 每帧 8ms（基准 0.16ms/帧）。结论：同样是 canvas 提交/RS/驱动级阻塞，不是脚本。

### 修掉的两处

- `_draw_boundary_controls` 的开关原来是 `show_debug or _app.boundary_mode`：环编辑器开着边界模式时，试玩的 `hud_live` 会每帧画每个顶点句柄和选中段高亮（几百个 `draw_rect`）。现在试玩只认 `show_debug`。
- `_frame_budget_ms()` 每个统计窗口重读 `screen_get_refresh_rate()`；VRR 会把瞬时刷新率报到 40/125Hz，预算就在 25ms ↔ 8ms 之间跳。现在一局内取见过的最高刷新率，阈值稳定。

### 判定与渲染帧解耦

详见 [playtest.md#时钟](playtest.md#时钟)：判定几何改用音频拍号，判定按 ≤4.17ms 子步补算，按键区间来自音频时钟（上限 200ms）；画面时钟在落后超过 200ms 时直接落回音频。

## 2026-12-09：选中查询的每帧 O(n) 扫描

`f7ba06a` 给 `Preview3D._process` 加了「选中单段 Path 时循环预览球」，每帧调一次
`_selected_path_note()` → `App.get_selected_note()` → `get_selected_notes()`。后者原来的
循环是 `for note in chart.notes: if selected_notes.has(note.id)`：**空选也照样扫全谱**。

10k 音符谱上，`ring_playback` / `ring_all_zoom` 每帧还会各触发一次场景层重画，
`draw_layer("preview")` 又调两次同一个查询，等于每帧 3 次 O(n)。表现是 p50 不动、
p95 抬高——基线 0.1/0.2ms 的场景被顶到 2–3ms，CI `perf` 一直红。

修法：`get_selected_notes()` 空选直接返回；有选中时走 `Chart.notes_by_id()` 的
id→音符缓存（O(选中数)），不再遍历 `chart.notes`。同机对照：

| 场景（10k 音符，headless） | main p95 | 修前 p95 | 修后 p95 |
|---|---|---|---|
| `ring_playback` | 0.03–0.09ms | 1.95–3.28ms | 0.06–0.07ms |
| `ring_all_zoom` | 0.04–0.07ms | 0.20–0.79ms | 0.02–0.03ms |

修后 `perf_harness --scenario=all` 第一次 `PERF_TOTAL ok=1 scenarios=9 failed=0`。

**不要**在每帧路径上手写 `for note in chart.notes: if selected.has(note.id)`；
需要按 id 取音符时用 `Chart.notes_by_id()`（带版本缓存）。空选必须先返回，别让
"没有选中"也付一次全谱扫描。

## 环编辑器时间轴：draw call 合批（2026-12-10）

真机（RX 7600M XT、Vulkan Mobile、1600×900、vsync off）上，环工作区的性能开销
几乎全在时间轴：一屏 200 个形状关键帧 + 200 个镜头关键帧时，拖一个关键帧
**25.7ms / 2685 个 draw call**，3D 预览本身只有 0.5ms。

根因是每帧在命令类型之间来回切换，把 `TYPE_RECT` 的合批打断：

- `draw_rect(..., false)` 在引擎里是**一条闭合 polyline**，每个关键帧的边框都是一次
  独立的 draw call；
- `draw_polyline` / `draw_colored_polygon` 永远不参与合批（每个缓动曲线、每个方向
  三角各一次）；
- 文字夹在矩形之间，同样会断开批次。

修法（`charter/ring_timeline.gd`）：

- 每轨先攒后画：段填充/过渡/边框、缓动曲线、方向三角、关键帧方块、分隔线、文字
  各自成组提交；
- 空心矩形改成 4 条同宽实心细条（向外各扩 w/2），覆盖范围与原来的闭合 polyline 一致；
- 方向三角合成一次 `RenderingServer.canvas_item_add_triangle_array`；
- 屏幕标尺、公共网格、音符轨同样按类型分组；音符轨的长条线走
  `draw_multiline_colors`（一条命令画完全部音符）。

实测（同机、同一份 10k 音符 / 200 关键帧压力谱）：

| 场景 | 改前 p50 | 改后 p50 | draw call |
|---|---|---|---|
| `ring_key_drag` | 25.7ms | **9.0ms** | 2677 → 440 |
| `ring_all_zoom` | 11.4ms | **7.1ms** | 2203 → 309 |
| `ring_scrub` | 5.4ms | **3.9ms** | 2724 → 487 |
| `ring_playback` | 5.0ms | **3.7ms** | 2712 → 475 |
| `ring_idle` | 3.9ms | **2.6ms** | 2692 → 455 |

像素对照：同一帧拖动状态截图逐像素比较，99.3% 完全一致；剩余差异是折线端点/拐角
1px 的抗锯齿接缝（最大通道差 122），来自 polyline 的 miter 接缝改成逐段对接，
不是元素缺失或位移。缓动曲线本身保留 `draw_polyline`，没有改成逐段线。

试玩侧的正常游玩在同一台机器上是 2.0–2.3ms（130 draw call），不需要改；`playtest_fx`
压力场景的 14.5ms 是每帧人为塞 1 个命中特效造成的，真实命中率下不成立。

### 轨道柔光楔形合批（2026-12-10）

命中密集时一帧有 8–10 条柔光带，每条都走一次 `draw_polygon`（引擎里每次都会
重新耳切三角化，且 `TYPE_POLYGON` 不参与合批）。现在按“外缘正向 + 内缘反向”的
条带直接生成三角形，整帧所有光带合成一次 `canvas_item_add_triangle_array`。

- 特效压力场景：`track` 层 5.31 → 4.71ms，canvas draw call 522 → 513。
- 滑动场景：`track` 0.34 → 0.14ms。
- 固定一帧截屏逐像素对比：0 像素差异。

剩余 4.7ms 是大面积半透明填充本身的带宽成本（多条光带互相重叠），不是提交次数；
要继续降只能减少重叠面积，属于可见改动，没有做。

## 2026-12-10：时间轴矩形改走原生整批 —— 实测更慢，没有启用

想法：把 `charter/ring_timeline.gd` 每帧的数千条 `draw_rect` 攒成
`PackedVector4Array` + 颜色，交给 `TamakiDraw.rects()` 一次生成
`{points, colors, indices}`（每矩形 4 顶点 / 6 索引，坐标与颜色逐位等于
`CanvasItem.draw_rect` 的四边形），每轨提交一次 `canvas_item_add_triangle_array`。

实测（10k 音符 / 200 关键帧，1600×900，DISPLAY=:1，同一台机、同一份截图状态）：

| 场景（`perf_harness`，40 帧） | 改前 p50 | 改后 p50 | draw_calls_2d |
|---|---|---|---|
| `ring_key_drag` | 4.8ms | 6.1ms | 458 → 460 |
| `ring_all_zoom` | 7.0ms | 7.9ms | 325 → 327 |
| `ring_scrub` | 3.9ms | 3.9ms | 501 → 505 |

固定状态截图（idle / 拖动中 / 全部适配）逐像素对比：0 差异（627200 像素 × 3）。

慢在哪（拖动循环里的分项计时，每帧约 7000 个矩形）：原生构造顶点/索引 386µs，
`canvas_item_add_triangle_array` 581µs，GDScript 攒数组 ~640µs；而引擎的
`TYPE_RECT` 本来就会把连续矩形合成一个批次，7000 条 `draw_rect` 约 1.4ms。
也就是说瓶颈不是「提交次数」，而是每帧重建几何本身；任何在 GDScript 侧逐矩形
攒数据的方案都要付和 `draw_rect` 同一量级的开销。要再降只能把整条轨的布局
（分段、边框、关键帧方块）搬进原生层，属于重写，没有做。

`TamakiDraw.rects()` 仍然保留（`tests/test_runner.gd` 的 `test_native_rects`
守着坐标/索引），留给真正的整批场景；时间轴继续用 `draw_rect`。

顺带记录（2026-12 更正）：以前按 `draw_calls_2d` 458 ≈ 全量重画（`ring_all_zoom` 的 325）+
拖动层约 130 推断「整个静态内容层仍在每帧重画」，这个推断是错的：它统计的是**提交**次数，
缓存住的 CanvasItem 命令每帧照样提交，所以数不出重画——`ring_idle` 反而是 474 条，比拖动的
461 还多。计数器直接量：40 帧拖动里 `_draw_content` 只跑 **2** 次（`_content_invalidations`
80 次，其中只有拖动开始那一次真的 `queue_redraw`），静态层本来就是缓存的。拖动的时间花在
`_draw_drag_lane` 上（4.09ms = 被拖轨 3.53 + 图层头 0.51 + 页脚 0.05）。图层头/页脚是静态的，
已搬到拖动层上面的 `ChromeLayer`，拖动开始和窗口/缩放变化时各画一次：`ring_key_drag.work_p50`
**4.34 → 3.82ms**（3 次 p50：3.71/3.82/3.97），`drag` 层 4.09 → 3.37ms，`draw_calls_2d` 不变（缓存命令照旧提交）。
被拖的那条轨本身必须整条重画（关键帧一动，它和相邻帧之间的保持/过渡段都变），再拆要按段做
局部覆盖，半透明填充会叠在网格线上，像素一致性保不住，没做。

### 命中爆点圆：原生 64 段圆扇（2026-12-11）

`draw_circle` 在 Godot 4.7 里是 64 段扇形（65 个外缘点 + 中心，`(center,i,i+1)`），
且从不合批。每个 pop 9 个圆，GDScript 里自己铺顶点反而更慢（≈1800 次 append/pop），
所以下沉到 `tamaki_draw.circles()`：C++ 出一份顶点/索引，GDScript 一次
`canvas_item_add_triangle_array` 提交。

- 必须**每个 pop 一批**，不能整帧一批：整帧批会让 pop 的圆盖到别的 pop 的闪光
  polyline 上，实测 1347 像素不同。
- 不能用 `draw_polygon`：它会对重叠圆重新三角化并失败（696–3714 像素差异）；
  显式索引的 `canvas_item_add_triangle_array` 才逐字节一致。

| 场景 | 改前 | 改后 |
|---|---|---|
| 真实命中率 8 pops/s，p50 | 4.15–4.27ms | **3.45–3.55ms** |
| 同上 p95 | 7.06–7.61ms | **5.90–6.13ms** |
| `playtest_fx` p50 | 14.34–14.69ms | **11.66–11.98ms** |

冻结帧（1 / 8 / 16 个 pop，三种 age，四种音符）逐像素 0 差异。

## 2026-12-14：启动惰性化（弹窗 / 环编辑器 / 试玩）

`Godot --benchmark --quit-after 3` 的 `Load Autoloads`+`Load Game` 这两格**不含**
`main.gd:_ready` 本身（`_ready` 在表格打印之后才跑），所以别只看 `Main::Start`：
本机实测 `main._ready` 单独就是 3.09s，比表格里两格加起来还大。

慢的不是 `App._ready`（settings 0.2ms + 音频设备 0.0ms + 轮询 0.4ms + 载入示例谱 3.3ms），
而是每个 `Window`（`FileDialog`/`AcceptDialog`）都自带子视口：6 个 FileDialog 约 400ms，
`OsuBrowser` 682ms、`NewChartDialog` 251ms、`SongImportDialog` 152ms、`ChartBrowser` 124ms、
`RingWorkspace` 590ms。这些面板第一帧根本看不见，改成第一次打开时再建
（`_ensure_*()`，幂等，调用点同步拿到实例），并把它们的 `preload`/类型标注换成
`load()`，否则开机照样白编译脚本（`playtest.gd` 246ms、`storyboard_editor.gd` 111ms）。

| 探针 | 改前 | 改后 |
|---|---|---|
| `main._ready` 体（3 次） | 3106 / 3078 / 3088ms | 768 / 788 / 783ms |
| 到 `_ready` 入口（脚本编译完） | 1757–1794ms | 1353–1381ms |
| 进程墙钟 `--quit-after 3` | 5.15–5.20s | 2.41–2.42s |
| `Load Game`（场景 + 脚本编译） | 749–768ms | 327–340ms |
| `Main::Start` | 1430–1463ms | 997–1024ms |

`Load Autoloads` 仍是 660–690ms，但那是 `app.gd` 的依赖图编译，主界面第一帧同样要用；
把 autoload 换成空脚本后这一格降到 0.8ms、`Load Game` 反而涨到 1313ms，`Main::Start` 不变。
第一帧就要用的东西（工具栏、检查器当前页、画布、3D 预览、`.user://charts` 目录、校验浮层、
4ms 的 `App._ready`）一律没动；减少的只是看不见的节点（`editor_idle.nodes` 2050 → 687）。

## Windows 原生扩展的运行时验证（2026-12-14）

CI 的 `native-windows` job 只用 mingw 编 release 并上传 artifact，不启动 Windows 进程；
提交进仓库的 `.dll` 因此补了一次运行时冒烟：用 4.7.2 导出 Windows 包（`--export-release "Windows"`），
在 Wine 里以 `--headless --quit-after 30` 启动，`App._ready` 打印
`[native-probe] draw=true batch=true hitmix=true` —— `tamaki_draw`、`TamakiDrawBatch`、
`tamaki_hitmix`/`tamaki_storyboard_sampler` 全部加载成功，日志无 GDExtension 报错。
这条只覆盖「扩展能否被 Windows 版 Godot 加载」，不覆盖真实 Windows 上的渲染与音频设备行为。

## 2026-12-14：再试一次矩形批与原生 beat line —— 仍然更慢

在 playtest 全面原生化之后重测了这条线，并先试了**复用现有接口**（`TamakiDrawBatch.quads()` 配白色纹素
画实心矩形、`lines()` 画拍线），最后才加最小的 `rects(PackedFloat32Array, PackedColorArray)`：

| 候选 | 落点 | 结果 |
|---|---|---|
| 引擎 `draw_rect`（基线） | 环 shape lane 的 key 方块/边框 | `ring_all_zoom` 2.46ms / 306 调用 |
| 现有 `quads()` | 同上 | 2.51ms —— GDScript 打包成本，回退 |
| 现有 `lines()` | 画布拍线 | `editor_zoom` 1.92ms，网格 0.26→0.32ms —— 回退 |
| 新 `rects()` | 同上 | 2.44ms，与引擎打平，**没有接线** |
| `rects()` + 跳过 <2px 段落的 4 条边框（可见 LOD） | 同上 | 2.32ms，画面差 0.47%（Δ159）——未采用 |

分项计时：1400 条 `draw_rect` 只要 **0.054ms**；200 条 15 点抗锯齿折线要 **3.58ms**。
所以 `ring_all_zoom` 的成本是**每个 key 的 GDScript 状态与文字/AA 几何**，不是矩形提交。
`ring_all_zoom` 的实测下限约 2.43ms（不含可见 LOD），要到 2.0 只能把整段布局搬进原生层或隐藏边框/刻度。

`rects()` 与 `test_native_rects` 属于 2026-12-10 就在的 API，这次没有新增调用点；
树的其余部分与 2.46ms 基线一致（像素 0 差）。

## 2026-12-16：试玩不限帧主线程瓶颈（test.tmc / 2560×1440）

桌面 `test.tmc`（ReDIVE NEURON，SING'S NEURAL，3936 个故事板 sprite，峰值 512 个同屏）
在 RX 7600M XT / RADV / Vulkan Mobile 上用 `--bench --bench-unlimited --hitch-log` 实测：
改前帧间隔 p50 约 1.95–2.03ms（约 500fps），主线程单核 90% 左右，GPU busy 约 50–58%；
瓶颈在 CPU 逐帧提交而不是 GPU 光栅化。

本轮改动与实测：

| 项 | 说明 |
|---|---|
| 独立渲染线程 | `project.godot` 设 `rendering/driver/threads/thread_model=2`（Separate）：RenderingServer 的剔除/RD 提交搬到 Worker 线程（实测 22–30% 第二个核心），主线程 p50 降到 1.2–1.3ms |
| 故事板采样间隔 | 不再每帧查 `DisplayServer.screen_get_refresh_rate()`（X11 往返实测 >0.1ms/帧），缓存 2 秒 |
| 鼠标查询 | `_process` 只取一次本地鼠标位置，同时给倾斜和 `playtest.mouse_screen` |
| `_mesh_key` | 按 chart/beat/ring_version 缓存，避免每帧拼 3–4 次字符串 |
| HUD 刷新 | 试玩由 `Playtest._update_hud_state` 统一刷新，`Preview3D._process` 不再重复算一份键 |

改后（同机同谱）：p50 **1.19–1.30ms（约 770–840fps）**，p95 **1.8–1.9ms**，主线程仍约
93–95% 单核，渲染线程 22–30%，GPU busy **75–87%**。`test.tmc` 关闭故事板时 p50 1.19ms，
开启 1.43ms（旧采样器），故事板本身约增加 0.24ms 帧时间。

尝试过但**回退**：把 `TamakiStoryboardSampler.draw_layer` 的逐 sprite
`set_transform + texture_rect` 改成连续同贴图合并的 `canvas_item_add_triangle_array`
（72 个 batch 替代约 1018 条命令，截图仅 3 个像素差 1/255）。实测反而从 p50 1.43ms 退化到
1.97–2.03ms：Godot 的 `CommandRect` 已经按同贴图做实例批处理，draw call 数都是 79，
而每帧构造/拷贝 72 组 Packed 数组和 polygon 命令更贵。不要重复这条路线；要再降故事板成本
只能减少每帧求值/提交或走更低层的自建渲染通道。

注意：`thread_model=2` 在 Godot 4.7 仍是 experimental（启动会打印警告）；关闭 / 回退只需
删掉 `project.godot` 的 `driver/threads/thread_model=2`。

### 2026-12-16 第二轮：Estella REA 复核 + 绘制层原生下沉

对 Steam 库 `Estella Demo/data_ESTELLA_windows_x86_64/ESTELLA.dll`
（sha256 `ffc1c909…`，.NET 8，ILSpy 反编译 679 个 .cs）做 REA 复核：Estella 的游戏逻辑、
场景处理、`RenderingServer`/`MultiMeshSetBuffer` 命令录制**全部在主线程**，`Task.Run`/
专用线程只服务音频、文件解析、资源预热、缓存编码等非逐帧工作；它快在预建的
MultiMesh 持久数组、着色器/场景预热、按值签名跳过重绘和关闭空闲节点，而不是多核渲染。
可借鉴的是“持久缓冲 + 减少每帧提交/求值”；不能借鉴的是它在 `Task.Run` 里实例化场景/上传贴图
及整容量无脏区上传。

据此落地：
- `_draw_atlas()` 不再每次拼字符串键；按层池化 `DrawSink`/原生 batch，保留 vector 容量
- `bar_instances`：小节线 145 点缩放/投影/Transform2D/颜色打包一次进 MultiMesh 缓冲
- 故事板加色 pass 在原生层跳过没有 additive 命令的 sprite（test.tmc 约 3936 个）
- 光标弧参数常量化、空拖尾短路、判定字宽度随 TextLine 一起缓存、扫键铃不再二次全扫

同机同谱（2560×1440、不限帧、`--bench --bench-unlimited --hitch-log`）：
p50 **1.19–1.30 → 0.91–1.06ms（约 940–1100fps）**，p95 **1.8–1.9 → 1.39–1.60ms**，
p99 1.8–2.0ms，GPU busy **79–81%**，主线程 91–93%，渲染线程 24–30%。
冻结帧对照（固定时间、隐藏随系统鼠标位置变化的光标）改前改后 0 像素差；
原生小节线缓冲与 GDScript 回退逐元素一致（`test_native_bar_instances`）。
Linux/Windows debug+release 四份库已按新源码重编。

### 2026-12-16 第三轮：视频显存泄漏根治 + 故事板编辑器/管线 + RhyDive 时间桶

**REA 对照**（RhyDive 0.9.13 安装包提取的 Electron/ASAR 渲染器与 `ESTELLA.dll` 托管元数据；
分析记录见本地工作区）：
RhyDive 的故事板是独立 WebGL1 批处理（4096 quads/批、8 float/顶点、500ms 分桶、>8 桶进常驻、
按 1920×1080 像素封顶渲染、脏标记 + 60Hz 累积），视频交给 Chromium 媒体进程硬解；渲染本身仍是
单 JS 线程，且贴图全量常驻无 LRU、后处理整帧 2D 合成后 `texImage2D` 上传——后面这些不照搬。
Estella 同为 Godot 4.7.2 + 同一套 EIRTeam.FFmpeg，视频退出显式 `Stop(); Stream=null`、漂移
>0.1s 才 seek，音符用持久 MultiMesh；其 RenderingServer 录制同样全在主线程。开源 Godot 音游
能上规模的都用 MultiMesh/对象池/预解析数组，没有自定义多线程渲染。

**视频显存泄漏（已复现并修复）**
- 根因：`addons/ffmpeg` 旧二进制 `autobuild-2026-10-07` 的 `YUVGPUConverter` 在调用线程直接操作
  RenderingDevice；`thread_model=2` 下每次重建视频流都会泄漏 RD uniform set/texture。上游
  `c13d11db` 的 `1ae9054` 把 GPU 转换/释放移回渲染线程；已重编 Linux/Windows debug+release 四个库
  （Windows 为 MinGW 交叉编译）。
- 本地生命周期：路径未变（编辑提交/撤销/切谱）不再重建视频流；`set_suspended()`、无谱面、
  `_exit_tree()`、切故事板显式 stop + `stream = null`；不再每帧 `get_video_texture()`；
  播放漂移 seek 加 600ms 冷却；断开 `VideoStreamPlayer` 监听渲染线程 `Texture2DRD.changed`
  引起的 `queue_redraw/update_minimum_size` 跨线程报错，改为主线程每帧重绘。
- 实测（RX 7600M XT / test_bga 1080p H.264 / `thread_model=2`）：
  - 独立流重建 8 次：`TEXTURE_MEM` 42→248MB、`VIDEO_MEM` 61→267MB、137 次 render-thread 报错
    → 重建 100 次保持 **8.2MB / 20.7MB**，RD 报错 **0**（剩余退出时 `finalize` 提示为
    thread_model=2 引擎自身，空 SceneTree 同样出现）。
  - 带视频真实谱面 `chart.tmc`（1280×720）：编辑循环 8 次 415→1845MB、1905 次报错、退出泄漏
    484 uniform/488 texture → 编辑 100 次保持 **79.2MB / 110.7MB**、`queue_redraw` 报错 0。
  - 固定时间点 1280×720 预览截图与改前 **0 像素差**；相隔 0.5s 两帧有 7926 像素差（视频仍在更新）。

**故事板打开 / 编辑卡顿**
- 编辑器打开主线程：旧 `StoryboardEditor.new()` 380–399ms、`add_child` 520–538ms（OptionButton
  离树填充项目、两个 FileDialog 同步创建、MenuButton 项目、未清空文本进入树时逐 Label 排版）。
  改为项目进入树后填充、FileDialog 懒创建、菜单延后、文本批量延后恢复、主界面预加载脚本后：
  `new` 3ms、`add_child` 4.7–5.1ms；再加“先显示编辑器外壳（解析仍在加载线程）”后，3936-sprite
  故事板在真实主界面点击到首帧可见 **14–16ms**、内容就绪（`opened`）606–626ms（加载线程
  parse+预热），全程主线程最大帧 **14.4–15.9ms**（0 帧 >25ms），settle 最大 11.8–11.9ms，
  编辑器画布播放 120 帧均帧 **0.32–0.33ms**（旧实现打开阶段单帧可阻塞 0.9s+）。
- 画布改扁平 State 数组/原生直绘/签名去重，缩略图后台解码（缓存 96、分帧上传），对象列表分帧，
  拖动改 `invalidate_values()`，撤销改结构快照；解析与原生预热在加载线程完成（3936 sprite 约
  0.5s）。冷打开首帧出现仍等这段加载（约 0.6s），但不再阻塞主线程。

**RhyDive 时间桶**
- `TamakiStoryboardSampler::setup()` 预建 500ms 桶 + >20s 常驻表；`draw_layer`/`sample` 只评估
  活跃对象，`test.tmc` 每时刻从 3936 个降到约 61–515 个；新增 `test_storyboard_native_time_buckets`
  在桶边界/长驻对象与 GDScript 回退逐字段一致。解析新增 BOM、带引号逗号 CSV、`[Variables]`
  变量替换、数字别名、Animation 缺省 100ms 延迟（`test_storyboard_rhydive_parse_compat`）。

**验收状态**
- 全套测试：主 **4321**、Path **200**、alpha **268**、SFX **224**、replay 全过；新增视频生命周期、
  贴图淘汰代次、时间桶、解析兼容、延后 UI 初始化用例。
- 冻结帧：test.tmc 1600×900 三个时间点对基线 **0 像素差**（视频点同样 0 像素差）。
- 帧时间（2560×1440，test.tmc，`--bench --bench-unlimited --hitch-log`，同机同会话）：
  改后 p50 **0.87–0.96ms**、p95 **1.40–1.49ms**、GPU busy **79–80%**、主线程 **87–93%**、
  渲染线程 **26–30%**；同脚本改前基线 p50 0.88–0.97ms、p95 1.42–1.50ms，无回退。
  `playtest_fx` 10000 音符全特效 1600×900 实测 p50 1.69ms / p95 2.15ms / 0 stall / GPU 22%；
  2560×1440 叠加 3936-sprite 故事板的全特效压力脚本实测帧间隔 p50 5.31ms、p95 6.51ms、
  p99 8.01ms、max 9.50ms、无 >16.7ms 帧（满足 60fps 压力门禁）。
- 收紧 B 的 p50≤0.50 / p95≤0.80 未达到，且同机拆项实测已触及 Godot 主循环与 GPU 地板：
  - 关闭 2D MSAA（用户档位改为关）p50 0.80–0.84ms / p95 1.28ms；
  - 仅关故事板 `--sb=off`：p50 0.535–0.547ms / p95 0.648–0.661ms（monitor GPU busy 96%、
    主线程 87%、渲染线程 28%）——GPU 单帧耗时约 0.51ms，已高于 0.50ms 目标；
  - 关音符/HUD `--notes=off --hud=off`：p50 0.649ms / p95 0.880ms；
  - 所有绘制层都关掉、只留空预览：p50 0.446ms / p95 0.753ms，5 draw calls；说明即使没有
    游戏绘制，Godot 主循环 + present 的地板也几乎等于 0.50ms。
  因此要过 p50≤0.50/p95≤0.80 必须同时改渲染实现（绕开 CanvasItem 录制/主循环）并降低 GPU
  像素工作量（内部分辨率/AA/画质策略）；这是 RFC §5 风险门要求用户确认的画质取舍，当前不静默
  改变画面。方向和证据已备齐，阶段 1 的其余部分（tamaki_media 硬解 helper）继续推进。

## 2026-12-16 后续：开源替代调研、原生 MultiMesh 故事板与 Wayland 实测

- **开源调研**：没有可直接替换的节奏游戏 C++ 渲染库；Godot 无跨进程外部纹理/交换链导入，标准 Wayland 无跨客户端子窗口嵌入。实测 Godot 4.8 原生升级、`MultiMeshInstance2D` 图集和 Skia（`SkiaGameRendering.Godot` 进程内 `Texture2DRD`，512 textured quads 约 0.58ms CPU/帧，25MB，需 C#/Mono 工具链）后，主路线定为 Godot 原生 MultiMesh（全平台/进程内，不涉及 Wayland 嵌入），Skia 保留为备选。
- **原生 MultiMesh 故事板**（`use_native_multimesh_storyboard`，默认仍关闭）：C++ 直接批量填 5 个 pass 的 MultiMesh 缓冲并复用时间桶/静态状态/旋转三角缓存；修复加色 shader `render_mode` 必须在 `shader_type` 之后（之前静默回退成白色半透明方块）。合成加色+亮度 0.5 对照 0 像素差；test.tmc 仅图集边缘差异（约 0.02–0.04% 像素，max ≤14，和旧图集路径相当）。
- **预览热路径**：鼠标位置事件缓存（去掉每帧 X11 同步查询约 35µs）、故事板布局/变换/`_mesh_key`/预读/组透明度缓存、134 路径预取签名门控、按需刷新 track/fx/bars/空层、音符/小节线数组复用、原生 `note_layer`/`fill_caps` 复用缓冲与内联计算。
- **结果**（RX 7600M XT/RADV，test.tmc index6，2560×1440，msaa_2d=2，480 帧）：
  - 4.8：frame p50 **0.517–0.532**、p95 0.806–0.89（主机 frame 间隔抖动大）；proc p50 0.094–0.104、draw p50 0.191–0.225、**work p50 0.285–0.331 / p95 0.347–0.426**；关故事板地板 p50 ~0.46–0.47。
  - 4.7.2：frame p50 **0.523–0.536**、p95 0.82–0.93；work p50 0.299–0.343 / p95 0.356–0.437。
  - 1600×900：4.8 原生 p50 **0.384** / p95 0.448（说明 2560×1440 余下差距主要是 GPU 填充/呈现，不是主线程几何计算）。
  - 质量档位：2D MSAA 4×/2×/关在 1440p 下 frame p50 0.519/0.524/0.524，无收益，不做画质取舍。
- **Wayland 实测**：用 Docker 内 weston 10（x11 backend 嵌套真实 Wayland 合成器）+ Godot 4.8 Vulkan Mobile/RADV 验证 `--display-driver wayland`：窗口创建/截图正常，无 Vulkan surface 错误；合成加色/亮度对照 legacy vs 原生 MM 最大 1/255（64 像素），test.tmc 实谱最大 7/255（286 像素，0.02%），图集与原生 MultiMesh 路径在 Wayland 正常。仅容器无声卡走 dummy 音频、weston 缺 XDG decoration/FIFO 有警告。
- **背景图始终显示修复**：开启故事板时不再因 `ReplacesBackground` 隐藏谱面背景图（stable 行为），修复故事板背景透明/淡入前整屏黑；副作用是故事板模式下多画一张全屏背景图，1440p GPU 填充增加约 0.1ms。
- **图集默认开启 + 异步构建**：`use_native_multimesh_storyboard` 默认 true；图集移到 `WorkerThreadPool` 从磁盘解码合成，主线程仅上传纹理（约 9ms）；构建期间旧原生 canvas 继续绘制。实测 4.8/2560×1440 test.tmc 480f：frame p50 **0.615–0.616** / p95 0.947–0.975（背景图可见后 GPU 填充增加；背景隐藏时此前为 0.517–0.532）；work p50 0.293–0.308 / p95 0.361–0.431；1600×900 p50 **0.399** / p95 0.527；关故事板地板 p50 ~0.457。
- **验收状态**：主套件 **4369 passed**、Path 200、alpha 268、SFX 224、replay 28 PASS；Linux/Windows debug+release 四份原生库已重编。收紧 B 在 1440p/背景可见下未达标，瓶颈转到 GPU 填充/呈现；4.8 主仓升级、Windows/macOS 实机运行尚未完成。

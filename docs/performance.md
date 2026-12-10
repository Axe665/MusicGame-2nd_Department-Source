# 性能对照：Estella / WACCA

这份笔记记录 2026-12 对 Estella（同引擎的商业参考）和 WACCA（Lily 开源重实现）的对照结果，以及对我们自己热路径的实测。结论先行：**我们的试玩 CPU 没有一处 ≥0.5ms 的低风险改动可拿**；真正的差异在渲染架构，照搬不划算。

## Estella（已用 REA 验证出货文件）

对象：`Estella Demo/data_ESTELLA_windows_x86_64/ESTELLA.dll`，sha256 `ffc1c90925d41f7b6daa7093a6fc961101f6a95f44d8767411c442b6070f2d3a`，.NET 8，引擎 Godot 4.7.2（和我们同版本）。

- **音符渲染**：每种材质一个 `MultiMeshInstance3D`。`NoteRenderer` 持有预分配的 `float[]`，容量按 16 → 翻倍增长；每帧只写可见音符的 16 个 float，再用 `RenderingServer.MultimeshSetBuffer` 上传，`VisibleInstanceCount` 控制实例数。全场景约 8 个 draw call。
- **可见性**：`NoteVisualManager` 把音符按 1 秒分桶（`NoteChunks`），`ScanRange` 只给当前时间窗内的桶算可见性；`ActiveNotesList` 在插入时保持有序，**不每帧排序**；热路径基本零分配。
- **预热**：`GameplayPipelineWarmup` / `PrewarmProbe` 在进谱前把 MultiMesh 和管线跑一遍，避免第一颗音符的编译抖动。

## 我们的试玩（10k 音符 / 200 关键帧压力谱）

测量方式：`tests/perf_harness.tscn --scenario=playtest --notes=10000 --keys=200`，用 `xvfb-run` 跑（headless 不会真正调用 `_draw`）。分层耗时：

| 层 | ms/场景帧 |
|---|---|
| path | 2.8 |
| notes | 0.74 |
| hud | 0.40 |
| hold | 0.32 |
| track | 0.12 |
| cursor | 0.05 |

单条 Path 的 0.41ms 拆分：`_path_stroke_runs`（缓存命中）0.12、两条 `NoteBand` 条带 0.08、履带纹 0.05、箭头 0.04、星头/尾环/等待环约 0.11。也就是说 2.8ms 是**几条 Path 的几何录制**之和，不是某一处浪费。

## 差异与可借鉴性

- **MultiMesh 不平移**：我们的音符和 Path 是 2D 条带，已经按贴图合批（1k / 10k 音符都是 120 个 2D draw call）。再上 MultiMesh 在 #202 失败过，实测也没有收益。
- **扫描窗口已有等价物**：`_notes_in_range` 对按拍排序的数组二分，`_visible_paths` 用前缀表 + 二分；不需要 Estella 的 1 秒分桶。
- **可借鉴但收益不够**：
  - 每帧排序/分配：`_draw_notes`、`_draw_holds` 每帧 `sort_custom`，可以改成 Estella 式的有序活动列表；但 notes + holds 合计约 1ms，改动面大，收益远低于 0.5ms。
  - 条带法线复用：同一条 Path 的黑边和色芯各跑一次 `NoteBand.build_strip`，共享法线/斜接可以省约 0.04ms/条；不够阈值。
  - 采样数 96 → 64：能省约 0.1ms/条，但会牺牲长 Path 的圆滑度。
  - 进试玩预热一帧：只影响第一帧，不是每帧成本。
- **不值得做**：把 2D 条带改成 3D 实例网格；我们的环边界是可变形的，Path 几何必须逐帧重建，Estella 的“固定网格 + 实例变换”前提不成立。

## WACCA 轨道光

`Lily/crates/wacca-render/src/effects.rs` 里的 2D 光带是**没有特效数据时的 fallback**。真实街机是 Cascade 粒子 `vo_ftap000_00`（材质 `vMX_2_Tap_000`，半径 188，判定环处留缝，松手 0.17s 后和环白边一起直接消失，没有淡出）。

我们的轨道光现在按 WACCA 的连续传感器模型走：悬停弱光、按住强光都直接跟随光标角度，不再吸附轨道或做 100ms 换轨缓动；每次判定输入单独闪一下并爆一簇火花。线处最亮、向内到 0.45、悬停 0.10、按住 0.30、固定 30°；实验粒子层默认关。

快速划动基准：`tests/perf_harness.tscn --scenario=playtest_swipe --notes=2000 --keys=200`，RX 7600M XT / OpenGL3。按住 + 粒子全开、每帧约 12°：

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
| 改前 | 12.50ms | 13.83ms | 14.99ms | 1.44ms | 1.46ms | 1.96ms |
| 改后 | 10.05ms | 11.37ms | 11.87ms | 0.96ms | 1.10ms | 1.39ms |

扣掉引擎地板后，每帧特效开销 p50 从 5.6ms 降到 3.2ms、p95 从 6.9ms 降到 4.5ms（当时的算法是「帧间隔 − 地板」，已在 2026-12 换成帧内计时，见下）。

## 度量注意

- `PERF playtest.sections` 在 **headless** 下测不到绘制：`Preview3D` 的 `_draw` 不进（`--scenario=playtest` 实测 `playtest.overlay_draws=0`），只剩 `_process` 分段。要看分层耗时必须用 `xvfb-run`。
- `_perf_frames` 会被 `_process` 里每 2 秒一次的调试打印清零，`summary()` 的分母会跟着变；不要把它的绝对值当基准。
- CI 的 `perf` job 比的是帧内 CPU（`work_p50/p90`：节点 `_process` + 绘制阶段），不是帧间隔，也不跑 GPU；它不阻塞合并。
- 换机器或换 runner 后，用 `--write-baseline=res://tests/perf_baseline.json` 重记基线：`work_*` 随机器算力变化，`calibration_ms` 只是把容差按算力缩放，不能替代重记。

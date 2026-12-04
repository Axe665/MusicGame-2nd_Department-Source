class_name VisualClock
extends RefCounted

## 画面时钟：只把「看到的谱面时间」向真实音频时钟追，不参与判定。
## 与 Estella 的 FrameStabilityContainer 一致：误差很小就直接对齐，长卡顿
## 逐帧追。追赶帧比实时多走 CATCHUP_MS，否则 60fps 下音频也走 16.67ms，
## 差距永远收不回来。
const MAX_STEP_MS := 1000.0 / 60.0
## 追赶时每帧额外追 8ms（约 1.5× 实时），500ms 卡顿约 1 秒回到 20ms 内。
const CATCHUP_MS := 8.0
const SNAP_MS := 20.0


## `snap` 用于 seek / 暂停 / 离线导出：这些情况画面必须直接落到目标时间。
static func advance(visual_ms: float, target_ms: float, snap: bool = false) -> float:
	if snap or not is_finite(visual_ms):
		return target_ms
	var gap := target_ms - visual_ms
	if absf(gap) <= SNAP_MS:
		return target_ms
	return visual_ms + signf(gap) * minf(absf(gap), MAX_STEP_MS + CATCHUP_MS)

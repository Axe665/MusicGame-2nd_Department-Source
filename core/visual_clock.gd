class_name VisualClock
extends RefCounted

## 画面时钟：只把「看到的谱面时间」向真实音频时钟追，不参与判定。
## 与 Estella 的 FrameStabilityContainer 一致：误差很小就直接对齐，长卡顿
## 逐帧追。追赶步长 = 当前帧时长 + CATCHUP_MS，保证在任何帧率下都比目标多走
## 8ms；固定 16.67ms 在 30fps 下会追不上。
const MAX_STEP_MS := 1000.0 / 60.0
## 追赶时每帧额外追 8ms；60fps 约 1.5×，30fps 约 1.25×，都能收敛。
const CATCHUP_MS := 8.0
const SNAP_MS := 20.0


## `frame_ms` 是当前帧的目标时间增量（playback_rate 已算入）；默认按 60fps。
## `snap` 用于 seek / 暂停 / 离线导出：这些情况画面必须直接落到目标时间。
static func advance(visual_ms: float, target_ms: float, frame_ms: float = MAX_STEP_MS,
		snap: bool = false) -> float:
	if snap or not is_finite(visual_ms):
		return target_ms
	var gap := target_ms - visual_ms
	if absf(gap) <= SNAP_MS:
		return target_ms
	var step := maxf(frame_ms, MAX_STEP_MS) + CATCHUP_MS
	return visual_ms + signf(gap) * minf(absf(gap), step)

class_name Preview3D
extends Control

signal cursor_changed(u: float, valid: bool)
signal notice(message: String, level: String)
## 环编辑工作区：滚轮缩放、拖空白旋转，由工作区写进镜头关键帧。
signal ring_zoom(delta: float)
signal ring_rotate(degrees: float)
## 环编辑：在预览里点中文本指令时通知工作区同步选择。
signal command_selected(command: AlphaCommand)

const RING_WIDTH := 4.0
const GLOW_WIDTH := 18.0
const PREVIEW_MARGIN := 1.24
## 判定环放大到两条内侧装饰线（360 与 420）中间，设计半径 383。
## 舞台线在 z=-30，透视后会缩 ~2%；按投影后的视觉中点取 383，屏幕两侧留白相等。
## 金线/外圈/舞台保持原位，环外的装饰用 1/PLAY_RING_SCALE 抵消父节点缩放。
const PLAY_RING_TARGET := 383.0
const PLAY_RING_SCALE := PLAY_RING_TARGET / 330.0
## 判定环投影阴影的带宽。阴影的位移取它的一半，上沿才贴着环线。
const RING_SHADOW_WIDTH := 30.0
## 鼠标视差的最大倾斜角（度）。试玩固定 7°，编辑器预览用这个值。
const MOUSE_TILT_DEGREES := 11.0
## Path / Trace 的视觉尺寸：相对旧版 ×2。只放大笔画与头尾，不改轨迹几何与判定。
const PATH_SIZE_SCALE := 2.0
## 金键（Bell）：环上一段白描边金键（圆头 + 金色核心 + 细金光环）。
const BELL_BAND_HALF := 10.0
## 光标离弧带（含两端）多少像素内算在场。
const BELL_RADIAL_TOLERANCE := 55.0
## 扫键串里的 Bell 放宽到这个半径，并在画面上画出同半径的淡金光圈。
const BELL_CHAIN_TOLERANCE := 75.0
## 星头单独缩小（轨迹宽度不受影响）。
const PATH_HEAD_SCALE := 0.62
## 定型参数：RDP 容差（设计坐标，环半径 1.0）、拐角保护、重采样步长与点数上限。
const PATH_SMOOTH_RDP := 0.018
const PATH_SMOOTH_CORNER_DEG := 40.0
const PATH_SMOOTH_STEP := 0.008
const PATH_SMOOTH_MAX_POINTS := 96
## 接力高亮：等待处理的星在重叠时压到这个亮度。
const PATH_RELAY_DIM := 0.45
## 重叠明度：按叠放顺序分 8 档单调加深（稳定在每条 Path 的 PathStroke 上），
## 不再用 i%4 循环，6 条以上重叠也能分出层次。
const PATH_OVERLAP_LEVELS := 8
const PATH_OVERLAP_DARKEN := 0.09
## 曲率自适应采样：某个采样点转弯 π 时，该处的采样密度提高这么多倍。
const PATH_CURVE_GAIN := 5.0
const PATH_STYLES: Array[String] = ["tread", "ribbon"]
const CURSOR_MAIN_RADIUS := 14.0
const CURSOR_MAIN_STROKE := 2.6
## 光标弧参数：半径、起始角是否叠加 spin、起始角基准、结束角是否叠加 spin、
## 结束角基准、段数、宽度、颜色（0 强调色 / 1 黑 / 2 白）、透明度。
const CURSOR_ARC_SPECS: Array = [
	[19.5, true, 0.0, true, PI * 0.85, 22, 1.7, 0, 0.72],
	[19.5, true, PI, true, PI * 1.75, 22, 1.2, 0, 0.34],
	[CURSOR_MAIN_RADIUS, false, 0.0, false, TAU, 48, 5.4, 1, 0.62],
	[CURSOR_MAIN_RADIUS, false, 0.0, false, TAU, 48, CURSOR_MAIN_STROKE, 2, 0.96],
	[9.2, false, 0.0, false, TAU, 36, 2.0, 0, 0.95],
]
## 星头球半径 = 光标主环直径 × 这个比例。原来 1.15 太小，按用户要求放大 1.5×。
const PATH_HEAD_BALL_RATIO := 1.725
## 整颗星头相对旧版的放大倍数：球、球内星星/箭头、落点引导环、等待环一起放大。
## 光标 1.7× 时球径占环径 13.6% → 16%，和 maimai 的滑条星头观感对齐。
const PATH_HEAD_GROW := 1.177
## 球内五角星外接半径 / 球半径：留出白环和箭头的位置。
const PATH_HEAD_STAR_RATIO := 0.8
## 判定环上的 Seek 弧带厚度：和 Tap 完全一致（18，按音符缩放）。
const SEEK_BAND_WIDTH := 18.0
const SEEK_WARNING_MS := 300.0
## 预告：长出前整整一小节开始，像呼吸一样一亮一暗，两拍一个周期（即当前 BPM 的一半频率）。
const SEEK_PREVIEW_FLASH_BEATS := 2.0
## 呼吸最暗时仍保留这么多比例的不透明度，避免预告看起来像已经熄灭。
const SEEK_PREVIEW_DIM := 0.35
## 预告最多往前找这么多拍：拍号分子最大 16 拍，再留出长下落所用的拍数。
const SEEK_PREVIEW_SCAN_BEATS := 24.0
## 就位环的显示窗口：和试玩的 Seek 判定窗口（HIT_WINDOW_MS = 150）对齐。
const SEEK_ARM_MS := 200.0
const LIMIT_INNER_SCALE := 0.68
## 命中退场：尾判后尾巴停在判定环上再淡出的真实时长（秒）。
## 用真实时间而不是拍数，慢歌不会拖成半秒、快歌也不会一闪就没。
const END_FADE_SEC := 0.1
## Path 退场：照 osu!lazer DrawableSlider 的 FadeOut(240)，整条一起淡出。
const PATH_EXIT_FADE_SEC := 0.24
## 锚键双押线宽度（乘以音符缩放）：原来 2.0 在高分屏上只有 3px 左右。
const ANCHOR_LINK_WIDTH := 3.6
## 松手补按窗口内的变暗程度（1 = 不变暗）。
const HOLD_SLIP_DIM := 0.35
## Hold 头尾共用一个圆角端头；尾部白边/色芯降到这个比例，留一点静态提示。
const HOLD_TAIL_CAP_STRENGTH := 0.5
## 命中后音符整体放大淡出的时长与最终倍数（osu!std 式击打光）。
## 从音符落在环上的实际大小起步，不再额外放大基座。
const NOTE_POP_SEC := 0.24
const NOTE_POP_SCALE := 1.4
## 选中 Path 时的起止拍时间尺：宽度、右边距。
const TIME_RULER_W := 52.0
const TIME_RULER_MARGIN := 26.0
## 预览球循环一次后停几拍再从头走，免得终点和起点糊在一起。
const PATH_PREVIEW_GAP := 0.5
## 轨道光效：光标处一条连续跟随的 30° 柔光，只铺判定环外侧一段；没有常驻底光，也没有描边。
## 不再按轨道吸附：WACCA 的触摸板是连续传感器，扫过哪里就亮哪里。
const TRACK_GLOW_SPAN := 30.0
## 光带从环半径的这里开始，到判定环为止（0.45 = 外侧 55%，和 WACCA fallback 的 BEAM_LEN 对齐）。
const TRACK_GLOW_INNER := 0.45
const TRACK_HOVER_ALPHA := 0.10
## 按住/点击光都用 WACCA 的 0.3；按住期间连续跟随光标。
const TRACK_PRESS_ALPHA := 0.30
## 每次新输入在按下的角度闪一下，不跟随后续移动。
const TRACK_FLASH_SEC := 0.18
## 悬停柔光进出时的淡入淡出。
const TRACK_HOVER_FADE_SEC := 0.09
## 实验粒子层：key beam 用程序化软光 + 细粒子近似，默认关。
const TRACK_PARTICLE_BUDGET := 512
const TRACK_PARTICLE_RATE := 46.0
const TRACK_PARTICLE_LIFE := 0.42
const TRACK_PARTICLE_BURST := 14
## 命中脉冲：30ms attack，0.16s 总时长；判定环扇形仍走 TRACK_HIT_SEC。
const TRACK_PULSE_ALPHA := 0.28
const TRACK_PULSE_ATTACK_SEC := 0.03
const TRACK_PULSE_SEC := 0.16
const TRACK_HIT_SEC := 0.22
const TRACK_HIT_SPAN := 30.0
const TRACK_HIT_BUDGET := 8
## 特效采样表：环上每度一个点，每帧只求一次，火花/光带/命中光都从这里线性插值取。
## 以前每个火花、每条光带各自求边界（密集段落一帧几百次），帧时间尖峰就出在这里。
const FX_RING_SAMPLES := 360
## 火花只用一个八边形近似圆点：比逐个 draw_circle 省掉几百次绘制调用，形状还看不出棱角。
const SPARK_OCTAGON := [
	Vector2(1, 0), Vector2(0.7071, 0.7071), Vector2(0, 1), Vector2(-0.7071, 0.7071),
	Vector2(-1, 0), Vector2(-0.7071, -0.7071), Vector2(0, -1), Vector2(0.7071, -0.7071),
]

var chart_override: Chart = null
## 洋葱皮：相邻关键帧的轮廓，由环工作区填。
var onion_shapes: Array = []
var follow_app: bool = true
var time_beat: float = 0.0
var playing: bool = false
var interactive: bool = true
var playtest_mode: bool = false
var show_hud: bool = true
## 仅轨迹导出时关掉：不画音符/轨迹条/判定特效，只留背景与鼠标轨迹。
var show_notes: bool = true
## 拖形状/镜头关键帧时暂时不画音符：10k 音符重绘一次 ≈30ms，会把手感拖没。
## 松手后恢复；环、红区、小节线和洋葱皮仍然画。
var ring_drag_low_detail: bool = false
## 仅轨迹导出时关掉：不显示 3D 判定环。
var show_playfield: bool = true
var show_debug: bool = false
var _has_sweep_chain := false
## Live playtest Path state, keyed by note id (geometry/progress read by playtest).
var path_judgement_states: Dictionary = {}:
	set(value):
		path_judgement_states = value
		_has_sweep_chain = false
		for state in value.values():
			if state is Dictionary and bool(state.get("sweep_chain", false)):
				_has_sweep_chain = true
				break
var flow_scale: float = 1.0
## Trace 门框的主色（默认银白）。
var custom_cursor_visible: bool = true
## 光标大小倍率（1.0 = 默认）。
var cursor_scale: float = 1.0
var mouse_tilt: bool = true
## 倾斜幅度（度）；由设置页写入，0 视为关闭。
## 注入光标（回放/导出）是按哪个尺寸录的。导出视口固定 1280x720，
## 而回放录的是 1600x900 的光标，不换算的话右侧的点会被判成「跑到画面外」。
var auto_cursor_bounds: Vector2 = Vector2.ZERO
var use_3d_ring: bool = true:
	set(value):
		if use_3d_ring == value:
			return
		use_3d_ring = value
		if _viewport_container != null:
			_viewport_container.visible = value and show_playfield
		if _subviewport != null:
			_subviewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
			_render_mode = SubViewport.UPDATE_DISABLED
		_force_3d_frame = value
		_mesh_dirty = true
		if _overlay != null:
			_redraw_all()

var _app: Node = null

var hud_accuracy: float = -1.0
var hud_rating: String = "—"
var hud_errors: Array[float] = []
## 试玩 HUD：四角放数据、中心放连击、环外放进度/准度两条弧。
var hud_combo: int = 0
var hud_max_combo: int = 0
var hud_tiers: Dictionary = {}
var hud_title: String = ""
var hud_difficulty: String = ""
var hud_auto: bool = false
## HUD 选项（来自 App.hud_options()）：缩放 / 连击位置 / 判定字位置 / 档位计数 / 透明度 / 左上内容。
var hud_options: Dictionary = {}
var hud_ms: float = 0.0
var hud_total_ms: float = 0.0

var cursor_u: float = 0.0
var path_style: String = PATH_STYLES[0]
var cursor_valid: bool = false
var mouse_screen: Vector2 = Vector2.ZERO
var mouse_inside: bool = false
## AUTO 自动演示时的合成光标：有限值就盖掉真实鼠标，INF 表示用真鼠标。
var auto_cursor: Vector2 = Vector2.INF
## 最近一次鼠标事件/查询的本地坐标：避免每帧走 X11 同步查询（实测 ~35µs/帧）。
var _local_mouse: Vector2 = Vector2.ZERO
var _local_mouse_valid: bool = false
var _auto_cursor_active: bool = false

var _bg: TextureRect
var _background_image: TextureRect
var _last_background_path: String = ""
## osu! storyboard（.osb）：按谱面缓存一次，贴图按需载入。
var _storyboard: Storyboard = null
var _storyboard_dir := ""
var _storyboard_chart: Chart = null
## 每次试玩都会新建一套 Preview3D，解析结果和贴图放类级缓存里共享：
## 3936 sprite 的 .osb 实测 parse 232ms，135 张图解码更久，重建一次就是一次卡顿。
static var _board_cache: Dictionary = {}
static var _tex_cache: Dictionary = {}
const STORYBOARD_BOARD_CACHE_LIMIT: int = 4
const STORYBOARD_TEXTURE_BUDGET: int = 128 * 1024 * 1024
const STORYBOARD_TEXTURE_ENTRY_LIMIT: int = 512
const STORYBOARD_TEXTURE_GRACE_MS: int = 2000
const STORYBOARD_DECODE_CONCURRENCY: int = 4
const STORYBOARD_UPLOAD_BUDGET_USEC: int = 2500
const STORYBOARD_UPLOAD_MAX: int = 8
const STORYBOARD_ASSET_CACHE_LIMIT: int = 4096
static var _tex_sizes: Dictionary[String, int] = {}
static var _tex_last_used: Dictionary[String, int] = {}
static var _tex_cache_bytes: int = 0
static var _tex_next_trim_ms: int = 0
static var _tex_eviction_generation: int = 0
## 解码放后台线程：135 张 2560x1440 的图同步解码 = 几秒卡死。
## 主线程只做 ImageTexture 上传（必须主线程），其余在 WorkerThreadPool 里跑。
static var _tex_pending: Dictionary = {}
## 超长边压到 1024 后，绘制时要按原尺寸放大回来，否则大背景会缩水成一半。
static var _tex_boost: Dictionary = {}
## .osb 解析也放后台：3936 sprite 的谱实测 parse 232ms，放在首帧 draw 里就是一次卡死。
static var _parse_pending: Dictionary = {}
static var _parse_done: Dictionary = {}
static var _parse_revisions: Dictionary = {}
static var _parse_mutex := Mutex.new()
static var _tex_decoded: Dictionary = {}
static var _tex_mutex := Mutex.new()
static var _tex_upload_frame: int = -1
static var _tex_generation: int = 0
## 预览最大也就屏幕那么高，超长边超过这个数只会白吃显存和解码时间。
const STORYBOARD_TEX_MAX := 1024
var show_storyboard := true
## 只画 Foreground/Overlay 层（关掉 storyboard 的背景层，让谱面背景图露出来）。
var show_storyboard_background := true
## 编辑器的窄预览里把整块 storyboard 等比缩到装得下（试玩保持按高度铺满）。
var storyboard_fit := false
## storyboard 采样按 30Hz 走（60fps 下每帧重算 700+ 对象太贵），中间帧复用同一份结果。
## 故事板每帧都重采样，间隔跟「画质 → 帧率上限」：60/120 跟满，144/240/vsync/不限封顶 120。
var _sb_sample_interval := 1000.0 / 60.0
var _refresh_hz := 0.0
var _refresh_hz_ms := -1
## 0 = 跟随帧率上限；视频导出设成导出 fps，保证每一帧都重采样。
var storyboard_sample_hz := 0
var _sb_sample_ms := -1.0e9
var _sb_queued_ms := -1.0e9
var _sb_waiting_dir := ""
var _sb_wide_detected := false
var _sb_render_items: Array = []
## 采样后按图层分桶：每层只遍历自己的对象，不用 7 个层各扫一遍全部 items。
var _sb_layer_items: Dictionary = {}
var _sb_additive_layer_items: Dictionary = {}
## 原生直绘：每层只传索引，求值/剔除/变换/贴图都在 C++。测试可关掉走回退。
var _use_native_storyboard_draw := true
var _sb_native_draw := false
## 原生图集 MultiMesh 故事板：后台构建图集，默认走原生批量绘制；失败自动回退。
var use_native_multimesh_storyboard := true
const MM_ATLAS_MAX := 4096
const MM_ATLAS_PAD := 2
const MM_SHADER_BODY := """shader_type canvas_item;
uniform sampler2D atlas_tex : filter_linear, repeat_disable;
varying vec4 sb_uv;
void vertex() {
	sb_uv = INSTANCE_CUSTOM;
}
void fragment() {
	// QuadMesh 的 UV.y 朝上，canvas 纹理 v=0 在上；翻转 v 才和 draw_texture 一致。
	vec2 uv = sb_uv.xy + vec2(UV.x, 1.0 - UV.y) * sb_uv.zw;
	vec4 t = texture(atlas_tex, uv);
	COLOR = vec4(COLOR.rgb * t.rgb, COLOR.a * t.a);
}
"""
const MM_PASS_KEYS := ["bg", "add_bg", "fg", "top", "add_fg"]
var _mm_nodes: Dictionary = {}
var _mm_meshes: Dictionary = {}
var _mm_capacities: Dictionary = {}
var _mm_indices: Dictionary = {}
var _mm_mesh_list: Array = []
var _mm_node_list: Array = []
var _mm_sampler: Object = null
var _mm_batch_supported := false
var _mm_atlas_texture: ImageTexture = null
var _mm_white_texture: ImageTexture = null
var _mm_atlas_uv := PackedFloat32Array()
var _mm_atlas_task := -1
var _mm_atlas_build_id := 0
var _mm_atlas_ready := false
var _mm_atlas_failed := false
var _mm_atlas_failure_logged := false
## 后台图集构建结果：由 WorkerThreadPool 线程写入，主线程轮询取走。
static var _mm_atlas_done: Dictionary = {}
static var _mm_atlas_mutex := Mutex.new()
static var _mm_atlas_next_id := 1
var _mm_active := false
var _mm_last_ms := NAN
var _mm_last_gen := -1
var _mm_last_view := Vector2.ZERO
var _mm_last_scale := NAN
var _mm_last_offset := Vector2.INF
var _mm_last_skip_bg := false
var _mm_last_field_w := -1.0
var _mm_layout_view := Vector2.ZERO
var _mm_layout_scale := NAN
var _mm_layout_offset := Vector2.INF
## 调试/基准统计（us）：
var mm_update_us: int = 0
var mm_fill_us: int = 0
var mm_apply_us: int = 0
var mm_legacy_draw: bool = false
var _sb_native_paths := PackedStringArray()
var _sb_sprite_slots := PackedInt32Array()
var _sb_native_textures: Array = []
var _sb_native_sizes := PackedVector2Array()
var _sb_native_boost := PackedFloat64Array()
var _sb_native_tex_generation := -1
## 原生图集预取扫描的输入签名：缓存/待解码队列没变就不重复遍历 134 条路径。
var _sb_native_prefetch_gen := -1
var _sb_native_prefetch_pending := -1
var _sb_native_prefetch_count := -1
var _sb_keepalive_paths := PackedStringArray()
var _sb_keepalive_live_ms: float = -INF
var _sb_keepalive_show_bg: bool = true
## 图层名 → 该层 sprite 下标（文件顺序）。
var _sb_layer_indices: Dictionary = {}
## 引用文件的全路径只拼一次（以前每帧每张图都要 get_file() + 拼接）。
var _sb_priority: PackedStringArray = PackedStringArray()
var _sb_priority_index: int = 0
var _sb_priority_ms: float = INF
var _sb_priority_until: float = -INF
var _sb_texture_generation: int = -1
var _sb_paths: Dictionary = {}
var _sb_all_textures_cached: bool = false
var _sb_eviction_generation: int = -1
var _sb_keepalive_ms: int = -500
## storyboard 的 Background 层里有谱面背景图时，静态背景层要关掉（对照 lazer ReplacesBackground）。
var _storyboard_replaces_background := false
## 背景层（Background/Video）单独一层，垫在 3D 判定环下面。
## 每个故事板绘制层外面套一个裁剪容器：只显示 854×480 / 640×480 安全框，
## 超宽背景不再从左右两侧漏出来。绘制节点仍是 _storyboard_bg 等。
var _storyboard_bg_clip: Control = null
var _storyboard_add_bg_clip: Control = null
var _storyboard_fg_clip: Control = null
var _storyboard_top_clip: Control = null
var _storyboard_add_fg_clip: Control = null
var _storyboard_bg: Control = null
## 加色（P,A）元素单独一层：粒子/光晕走 BLEND_MODE_ADD，叠在普通层上面。
var _storyboard_add_bg: Control = null
var _storyboard_add_fg: Control = null
## Foreground 在判定环之上、音符之下；Overlay 在音符之上（osu 的层序）。
var _storyboard_fg: Control = null
var _storyboard_top: Control = null
## 背景调暗层：盖住背景和 storyboard，但压在 3D 判定环下面（osu 的 Background dim）。
var _video: VideoStreamPlayer
## Stage 1 native media helper output (addons/tamaki_media). Drawn in the same
## slot as _video; exactly one of the two is visible.
var _video_helper: TextureRect = null
var _media: Object = null
var _media_active: bool = false
var _media_failed_path: String = ""
var _media_texture: ImageTexture = null
var _media_paused: bool = true
var _media_rate: float = 1.0
var _viewport_container: SubViewportContainer
var _subviewport: SubViewport
var _world: Node3D
var _camera: Camera3D
var _ring_root: Node3D
var _ring_mesh: MeshInstance3D
var _ring_surface: RibbonSurface
var _glow_surface: RibbonSurface
var _shadow_surface: RibbonSurface
var _glow_mesh: MeshInstance3D
var _stage_mesh: MeshInstance3D
var _bezel_mesh: MeshInstance3D
var _shadow_mesh: MeshInstance3D
var _disc_mesh: MeshInstance3D
var _beams_mesh: MeshInstance3D
var _rim_mesh: MeshInstance3D
var _overlay: Control
var _cursor_layer: Control
## 分层 overlay：每层一个 CanvasItem，只有内容变化的层才 queue_redraw。
## 顺序就是绘制顺序（下 → 上），和 draw_overlay() 的历史顺序一致。
const OVERLAY_LAYERS: Array[String] = ["stage", "track", "combo", "seek", "path", "hold", "bars", "notes", "limit", "fx", "preview", "hud_live", "hud_static"]
## 时间/镜头/几何变化时，这些层都要重画（含 FX 与 HUD：游戏内元素同帧）。
const OVERLAY_SCENE_LAYERS: Array[String] = ["stage", "track", "combo", "seek", "path", "hold", "bars", "notes", "limit", "fx", "preview"]

## HUD 拆两层只为绘制顺序（连击要压在轨迹下面），和场景层同帧重画。
## 早先按 16.7ms/50ms 门限限频：60Hz 屏上 16.7ms 门限会隔帧通过，HUD 实际只有 30Hz；
## 信息列 20Hz 更是和画面明显脱节，所以门限整个去掉。
var _layer_nodes: Dictionary = {}
## 小节线：所有线段的实例化绘制（一条 MultiMesh，一次 draw call）。
var _bars_multi: MultiMesh
var _bars_node: MultiMeshInstance2D
var _bars_capacity: int = 0
var _bars_shader: ShaderMaterial
## 兼容路径（测试/离屏基准）仍用旧的 draw_polyline 直接画。
var _compat_drawing: bool = false
## 音符端点/中心点：一张贴图 + 每实例变换和颜色，一次 draw call 画完全部。
var _cap_shell_multi: MultiMesh
var _cap_core_multi: MultiMesh
var _cap_capacity: int = 0
var _cap_pos: PackedVector2Array = []
var _cap_rad: PackedFloat32Array = []
var _cap_col: PackedColorArray = []
var _cap_alpha: PackedFloat32Array = []
static var _cap_shell_tex: Texture2D
## 命中特效的圆点（白闪/光斑/中心点）也走实例化：一张硬边圆点贴图，一次 draw call。
var _fx_dot_multi: MultiMesh
var _fx_dot_capacity: int = 0
var _fx_dot_pos: PackedVector2Array = []
var _fx_dot_rad: PackedFloat32Array = []
var _fx_dot_col: PackedColorArray = []
static var _fx_dot_tex: Texture2D
static var _cap_core_tex: Texture2D
var _ring_material: StandardMaterial3D
var _glow_material: StandardMaterial3D
var _stage_material: StandardMaterial3D
var _bezel_material: StandardMaterial3D
var _shadow_material: StandardMaterial3D
var _disc_material: StandardMaterial3D
var _beams_material: StandardMaterial3D
var _rim_material: StandardMaterial3D

var _last_mesh_beat: float = -9999.0
var _mesh_dirty: bool = true
var _last_chart_ref: Chart = null
var _last_video_path: String = ""
var _video_load_failed: bool = false
var _video_loading: bool = false
var _suspended: bool = false
var _video_tex_size := Vector2.ZERO
var _video_layout_size := Vector2.ZERO
var _video_layout_tex_size := Vector2.ZERO
## 播放中漂移 seek 的节流（对照 RhyDive：>0.2s 漂移且距上次 seek 超过 600ms）。
var _video_last_seek_ms: int = -1000000
const VIDEO_SEEK_COOLDOWN_MS: int = 600
## 静图默认 32% 不透明度；改成全局系数后由设置推动。
## 谱面背景（静图/BGA）的基准不透明度。osu 里背景是实心的，暗度只由「背景明暗」控制，
## 所以这里不再乘一个 0.32 的基准值——那个值会让默认设置下背景几乎看不见。
const BACKGROUND_ALPHA := 1.0
## 背景明暗系数（1.0 = 现在观感）；静图和 BGA 共用。
var background_brightness: float = 1.0
## 暂停时把 BGA 一起停住，恢复后由 _update_video 重新对齐位置。
var video_paused: bool = false
## 播放倍速：BGA 跟着音频一起变速，否则画面会和音乐脱节。
var playback_rate: float = 1.0
## 异步转码的令牌：换谱/换视频后旧结果直接丢掉。
var _video_job_token: int = 0
var _last_cursor_emit: Vector2 = Vector2(-999, -999)
var _cursor_cache_key: String = ""
## 按拍升序的谱面缓存（只在本文件内读；拖动时原地修补，见 _ensure_sorted_notes）。
var _sorted_notes_cache: Array[Note] = []
## 与缓存逐个对齐的拍号快照：拖动时只靠它找出拍号真的变了的音符。
var _sorted_notes_beats := PackedFloat64Array()
class VisiblePath:
	var parts: Array[Note] = []
	var first_beat: float = INF
	var last_beat: float = -INF
	var note: Note


class PathStroke:
	var count: int = 0
	var projection_key: String = ""
	## 逐帧热路径用的标量投影键：和旧的拼接字符串等价，但不每帧造新 String。
	var proj_mesh_key: String = ""
	var proj_view_key: String = ""
	var proj_size := Vector2.ZERO
	var proj_note_version: int = -1
	var proj_ring_version: int = -1
	var points := PackedVector2Array()
	var distances := PackedFloat64Array()
	var cut_version: int = -1
	var erased: Array[bool] = []
	var runs: Array[PackedVector2Array] = []
	var run_starts: Array[int] = []
	## 切口被精确补到 run 头时的真实弧长；-1 表示没有头部切口。
	var head_distance := -1.0
	## 逐帧重画时几何不变：条带三角网格（按 run/宽度）和箭头/履带纹采样点缓存。
	## 只有重新投影或裁切（runs 重建）时才作废。
	var bands: Array = []
	var chevrons: Array = []
	var treads: Array = []
	## 每颗 Path 的静态设置（组透明度、BPM、开始/落下拍…）：只随谱面/流速变，
	## 不随播放时间变。以前每帧在 _draw_one_path 里重算，1294 音符谱上约 0.06ms。
	var setup_stamp_version: int = -1
	var setup_stamp_note_version: int = -1
	var setup_stamp_ring_version: int = -1
	var setup_stamp_flow_scale := -1.0
	var setup_stamp_fall_ms := -1.0
	var setup_total := 0.0
	var setup_group_mul := 1.0
	var setup_decorative := false
	var setup_trail_on := true
	var setup_bpm := 120.0
	var setup_end_span := 0.0
	var setup_spawn := 0.0
	var setup_fall := 0.0
	var setup_wait := 0.0
	var setup_spawn_ms := 0.0
	var setup_fall_ms := 0.0
	## 投影不变时轨迹首尾屏幕点直接复用（每帧省两次边界采样）。
	var endpoints_key := ""
	var head_screen := Vector2(INF, INF)
	var tail_screen := Vector2(INF, INF)
	## 每条 run 在整条轨迹上的弧长起点 / 整条弧长：只在重投影或裁切时重建。
	var run_offsets := PackedFloat64Array()
	var run_total := 0.0
	## 曲率自适应采样的相对拍（count+1 个），投影与裁切共用。
	var sample_rel := PackedFloat32Array()
	var sample_total := -1.0
	## 重叠明度档：进入重叠集合时分配一次并保持，避免按帧序 i%4 闪。
	var overlap_shade := -1.0

	func build_run_grid() -> void:
		if distances.is_empty():
			run_offsets = PackedFloat64Array()
			run_total = 0.0
			return
		var last: int = distances.size() - 1
		run_offsets.resize(run_starts.size())
		for i in run_starts.size():
			if i == 0 and head_distance >= 0.0:
				run_offsets[i] = head_distance
			else:
				run_offsets[i] = distances[clampi(int(run_starts[i]), 0, last)]
		run_total = distances[last]

	func clear_geometry() -> void:
		bands.clear()
		chevrons.clear()
		treads.clear()


class PathChevron:
	var fraction: float
	var point: Vector2
	var direction: Vector2


## 每颗音符的静态数据（只随谱面版本 / 流速 / 画质变化，不随播放时间、判定状态或组透明度变）。
## 以前 _draw_notes / _draw_holds / _draw_paths 每帧每颗都要重算 target_ms / travel_ms / spawn。
class NoteStaticState:
	## 建表时的音符字段快照：直接改 Note（不 bump chart.version 的测试/脚本）也能自愈。
	var snap_beat: float = 0.0
	var snap_end_beat: float = 0.0
	var snap_group: int = 0
	var snap_type: String = ""
	var snap_hs: float = 1.0
	var snap_width: float = 0.0
	var snap_size_ratio: float = 1.0
	var snap_sized: bool = false
	var snap_angle: float = 0.0
	var snap_color: int = 0
	var snap_custom: bool = false
	var snap_custom_color: Color = Color.WHITE
	var target_ms: float = 0.0
	var start_ms: float = 0.0
	var span_ms: float = 1000.0
	var speed: float = 1.0
	var spawn_beat: float = 0.0
	var fall_beat: float = 0.0
	var bpm: float = 120.0
	var end_bpm: float = 120.0
	var kind: int = -1
	var width: float = 0.0
	var angle: float = 0.0
	var steps: int = 16
	var tint: Color = Color.WHITE
	var hold_ready: bool = false
	var hold_width: float = 4.0
	var hold_half: float = 2.0
	var hold_steps: int = 8
	var hold_duration: float = 0.001
	var hold_read: float = 0.001
	var end_fade: float = 0.0


## 字体/贴图预热层：在 READY 后面画一遍所有判定字，把字形栅格化从首次命中挪走。
## 0.1% 透明度 + z_index -100，正常画面里不可见；READY 层会完全盖住它。
class TextWarmup extends Control:
	var preview: Preview3D

	func _draw() -> void:
		preview._draw_text_warmup(self)


## 轨道粒子：每次生成不再建 Dictionary，绘制时也不做 7 次哈希取值。
## 密集段一帧几百个火花，这一层是 track 层的主要开销。
class TrackSpark:
	var angle: float = 0.0
	var radius: float = 0.0
	var drift: float = 0.0
	var size: float = 0.0
	var age: float = 0.0
	var life: float = 0.0
	var color: Color = Color.WHITE


## 环带网格的复用缓冲：ImmediateMesh 每帧 new 一次 + 逐顶点 surface_add_vertex，
## 形变时三个环带每帧 3456 次 GDScript→C++ 调用（实测 0.85ms）。
## 顶点/UV 先写进复用的 Packed 数组，拓扑不变时用 surface_update_* 原地刷新。
class RibbonSurface:
	var mesh := ArrayMesh.new()
	var material: Material
	## 环整圈都在画面里，AABB 固定即可；否则每次更新顶点后引擎都要重算一遍。
	var _aabb := AABB(Vector3(-1024, -1024, -128), Vector3(2048, 2048, 256))
	## 断口图案：只有它变化时才需要重建表面（UV 也跟着变），否则只刷新顶点。
	var _gaps := PackedByteArray()
	## 上一次建表面时的采样数；和 gaps 一起判定拓扑是否还适用。
	var _count := 0

	func _init(source_material: Material) -> void:
		material = source_material
		mesh.custom_aabb = _aabb

	func update(ring: PackedVector2Array, normals: PackedVector2Array, gaps: PackedByteArray, width: float) -> void:
		# 顶点数和断口都不变时走原地刷新：一次调用、一次内存拷贝，不重建 GPU 缓冲。
		# 同样的 gaps + 采样数意味着跳段位置相同，顶点数也一定相同，不必先算顶点。
		var rebuild := mesh.get_surface_count() != 1 or gaps != _gaps or ring.size() != _count
		# 原生后端一次调用算完整面几何（逐顶点结果与 GDScript 版逐元素相同）；
		# 库不可用时退回 GDScript，画面不变。
		var native := NativeDraw.ribbon(ring, normals, gaps, width, 0.0, rebuild)
		var vertices: PackedVector3Array
		var uvs := PackedVector2Array()
		if native.size() == 2:
			vertices = native[0]
			uvs = native[1]
		else:
			vertices = Preview3D.ribbon_vertices(ring, normals, gaps, width)
		if not rebuild:
			mesh.surface_update_vertex_region(0, 0, vertices.to_byte_array())
			return
		if uvs.is_empty():
			uvs = Preview3D.ribbon_uvs(ring.size(), gaps)
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		mesh.clear_surfaces()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(0, material)
		_gaps = gaps.duplicate()
		_count = ring.size()


var _indexed_path_chart: Chart
var _indexed_path_version: int = -1
var _indexed_path_roots: Array[Note] = []
var _path_index: Array[VisiblePath] = []
var _path_prefix_end := PackedFloat64Array()
var _path_strokes: Dictionary[Note, PathStroke] = {}
## 箭头/履带纹的合批缓冲：每个 run 收集一次，提交后清空。
var _chevron_points := PackedVector2Array()
var _chevron_tints: PackedColorArray = PackedColorArray()
var _chevron_groups: Array[Vector2i] = []
var _path_overlap_samples: Dictionary[Note, PackedVector2Array] = {}
## Hold 整层参数缓冲（身体 / 头尾各一次原生提交）。
## 本帧可见 Hold 的参数与扇形范围：原地复用，避免每颗 Hold 建 Dictionary。
var _hold_notes_buf: Array[Note] = []
var _hold_body_fades := PackedFloat64Array()
var _hold_cap_fades := PackedFloat64Array()
var _hold_hide_heads := PackedByteArray()
var _hold_tints := PackedColorArray()
var _hold_outer_scales := PackedFloat64Array()
var _hold_inner_scales := PackedFloat64Array()
var _hold_geom_outer_from := PackedInt32Array()
var _hold_geom_inner_from := PackedInt32Array()
var _hold_geom_len := PackedInt32Array()
## 整层扇形一次原生采样用的输入缓冲。
var _hold_arc_starts := PackedFloat64Array()
var _hold_arc_spans := PackedFloat64Array()
var _hold_arc_steps := PackedInt32Array()
var _hold_arc_scales := PackedFloat64Array()
var _hold_pulls_outer := PackedFloat64Array()
var _hold_pulls_inner := PackedFloat64Array()
var _hold_arc_outer_pts := PackedVector2Array()
var _hold_arc_inner_pts := PackedVector2Array()
var _hb_inner := PackedVector2Array()
var _hb_outer := PackedVector2Array()
var _hb_inner_offsets := PackedInt32Array()
var _hb_outer_offsets := PackedInt32Array()
var _hb_body_colors := PackedColorArray()
var _hb_outer_white := PackedColorArray()
var _hb_outer_tint := PackedColorArray()
var _hb_inner_tint := PackedColorArray()
var _hb_inner_white := PackedColorArray()
var _hb_edge_colors := PackedColorArray()
var _hb_has_tail := PackedByteArray()
var _hb_has_edge := PackedByteArray()
var _hc_a := PackedVector2Array()
var _hc_b := PackedVector2Array()
var _hc_fade := PackedFloat64Array()
var _hc_tint := PackedColorArray()
var _hc_highlight := PackedByteArray()

var _overlap_paths: Array[Note] = []
var _overlap_any: bool = false
var _sorted_notes_chart: Chart = null
var _sorted_notes_stamp: int = -1
## 每颗音符的静态时序/外观缓存：按 chart 身份 + version + 流速/画质失效；live 拖动按音符擦除。
var _note_static_chart: Chart = null
var _note_static_version: int = -1
var _note_static_flow: float = 0.0
var _note_static_fall: float = 0.0
var _note_static_fine: bool = true
var _note_static_cache: Dictionary = {}
## 当前拍 → 谱面毫秒的单格缓存：同一帧所有音符共用一次 beat_to_chart_ms。
var _chart_ms_chart: Chart = null
var _chart_ms_version: int = -1
var _chart_ms_beat: float = NAN
var _chart_ms_value: float = 0.0
var _group_ratio_chart: Chart = null
var _group_ratio_version: int = -1
var _group_ratio_value: float = 1.0
## 分组透明度和预读窗口每帧被各层重复查询：缓存住避免重复换算。
var _group_alpha_chart: Chart = null
var _group_alpha_version: int = -1
var _group_alpha_gid: int = -999
var _group_alpha_value: float = 1.0
var _pre_ms_chart: Chart = null
var _pre_ms_flow: float = NAN
var _pre_ms_value: float = 0.0
var _pre_beats_chart: Chart = null
var _pre_beats_beat: float = NAN
var _pre_beats_flow: float = NAN
var _pre_beats_value: float = 0.0
## 轨道/特效层的按需失效状态。
var _track_mode_prev := false
var _track_content_prev := false
var _track_pressed_prev := false
var _track_particles_prev := false
var _track_angle_cache_ok := false
var _track_angle_mouse := Vector2(INF, INF)
var _track_angle_view_key := ""
var _track_angle_fit_key := ""
var _track_angle_size := Vector2(NAN, NAN)
var _track_angle_radius := NAN
var _track_angle_playtest := false
var _fx_content_prev := false
var _last_view_key: String = ""
var _last_fit_key: String = ""
## 原始浮点快照：值没变时不拼格式化 key（每帧省 ~8µs）。
var _last_view_raw_ok := false
var _last_view_rot := NAN
var _last_view_tx := NAN
var _last_view_ty := NAN
var _last_view_zoom := NAN
var _last_view_ellipse := NAN
var _last_view_dolly := NAN
var _last_view_tilt_x := NAN
var _last_view_tilt_y := NAN
var _last_fit_raw_ok := false
var _last_fit_zoom := NAN
var _last_fit_ellipse := NAN
var _last_fit_dolly := NAN
var _last_fit_playtest := false
var _last_fit_size := Vector2(NAN, NAN)
var _last_mesh_key: String = ""
var _last_mesh_usec: int = 0
var _last_process_time: float = -9999.0
var _last_mouse_screen: Vector2 = Vector2(-9999, -9999)
var _cursor_trail: Array[Dictionary] = []
## 拖尾按「秒」老化，不按帧数/点数截断：高回报率鼠标和高帧率下长度一致。
const TRAIL_LIFE_LONG := 0.26
const TRAIL_LIFE_SHORT := 0.14
const TRAIL_LIFE_FAST := 0.10
## 只防极高帧率下数组无限增长；240Hz × 0.26s ≈ 62 个点，1024 足够。
const TRAIL_MAX_POINTS := 1024
var _trail_life := TRAIL_LIFE_LONG
## 性能采样：draw_overlay 的平均耗时 + FPS，每 2 秒打印一次（仅试玩）。
var _perf_draw_usec: int = 0
var _perf_frames: int = 0
## [seeks, paths, holds, notes, fx, hud, bar, cursor, audio] 的累计微秒。
var _perf_sections: Array[int] = [0, 0, 0, 0, 0, 0, 0, 0, 0]
var _perf_proc_usec: int = 0
var _perf_mesh_usec: int = 0
var _perf_since_usec: int = 0
var _boundary_frame_key := ""
var _pair_cache_chart: Chart = null
var _pair_cache_beat := NAN
var _pair_cache := {}
var _path_setup_version := -1
var _path_setup_note_version := -1
var _path_setup_ring_version := -1
var _path_setup_flow_scale := NAN
var _path_setup_fall_ms := NAN
var _path_proj_mesh_key := ""
var _path_proj_view_key := ""
var _path_proj_size := Vector2.ZERO
var _path_proj_note_version := -1
var _path_proj_ring_version := -1
var _path_now_ms := 0.0
## 舞萌星星的默认深蓝色，以及重叠时使用的同色系配色。
const STAR_BLUE := Color(0.22, 0.36, 0.88)
const STAR_BLUE_PALETTE: Array[Color] = [
	Color(0.22, 0.36, 0.88),
	Color(0.16, 0.62, 0.97),
	Color(0.42, 0.52, 1.00),
	Color(0.10, 0.78, 0.90),
	Color(0.30, 0.30, 0.72),
	Color(0.55, 0.72, 1.00),
	Color(0.10, 0.50, 0.62),
]
var _avg_radius_cache: float = 100.0
var _avg_radius_key: String = ""
var _avg_radius_serial: int = 0
var _avg_radius_mesh_key: String = ""
var _avg_radius_view_key: String = ""
var _avg_radius_size := Vector2(NAN, NAN)
var _avg_radius_note_version := -1
var _avg_radius_ring_version := -1
var _last_overlay_time: float = -9999.0
var _render_mode: int = -1
var _tilt: Vector2 = Vector2.ZERO
var _tilt_target: Vector2 = Vector2.ZERO
var _force_3d_frame: bool = false
var _playhead_redraw_pending: bool = false
var _boundary_frame_cache: BoundaryFrame = null
var _boundary_frame_beat := NAN
var _boundary_frame_ring_version := -1
## 特效采样表缓存：BoundaryFrame 每帧一个新对象，用对象身份判断这张表还能不能复用。
var _fx_table_frame: BoundaryFrame = null
var _fx_table_points := PackedVector2Array()
var _fx_table_gaps := PackedByteArray()
var _max_design_radius: float = -1.0
var _path_local_cache: Dictionary = {}

var _drag_vertex: int = -1
var _drag_visual: int = -1
var _drag_visual_note: Note = null
var _drag_visual_start: Vector2 = Vector2.ZERO
var _drag_visual_db: float = 0.0
var _drag_visual_da: float = 0.0
var _drag_note: Note = null
var _drag_note_angle: float = 0.0
var _drag_note_tail: float = 0.0
var _drag_note_cursor: float = NAN
## 起止拍时间尺：0 = 没在拖，1 = 拖起划拍，2 = 拖结束拍。
var _time_drag: int = 0
## 拖动期间冻结显示范围，否则范围随 end_beat 变化会让手柄追不上鼠标。
var _time_drag_range: Vector2 = Vector2.ZERO
## 预览球：只在编辑器里选中单段 Path 时循环；换选中对象就从头播。
var _path_preview_note_id: int = -1
var _path_preview_phase: float = 0.0
## 长条/音符条带的采样缓冲：每次 _draw_length_band 不再新建 PackedVector2Array。
var _band_design: PackedVector2Array = PackedVector2Array()
## Anchor 是刚体：按下时把整对记下来，拖动与松手回吸都按同一个角度增量走。
var _drag_group: Array[Note] = []
var _drag_group_starts: Array[float] = []
var _drawing_red: bool = false
var _red_region: Region = null
var _red_start_u: float = 0.0
var _red_start_beat: float = 0.0
var _red_start_mouse: Vector2 = Vector2.ZERO
var _pulses: Array[Dictionary] = []
var _track_hits: Array[Dictionary] = []
var _note_pops: Array[Dictionary] = []
# 音符外观（网页 Note & Hit Lab 里可对比选择）。
var note_skin: String = "sticker"
## PERFECT 特效：只有 PERFECT 命中才在判定环外侧亮光扇 + 碎屑。
var show_perfect_fx: bool = true
var _skin_cache: Dictionary = {}
var _skin_cache_key: String = ""
var path_cuts: Dictionary = {}
## 环分区擦除：note.id -> [{from,to}]，和 path_cuts 分开存，避免每帧的
## set_path_erased_to 把分区擦除覆盖掉。
var path_sector_cuts: Dictionary = {}
var path_cut_versions: Dictionary = {}
var _path_sector_cache: Dictionary = {}
## 星头判定结果（试玩时由 Playtest 写入）：{hit: bool, beat: float}。
var _path_head_state: Dictionary = {}
## get() 的默认值共用一份空字典，别每条 Path 每帧新建一个 {}。
var _empty_note_state: Dictionary = {}
## 试玩判定结果（note.id -> "hit" / "miss" / "holding"）：
## 判定一出来音符就退场；hold 头部命中后只隐藏头部，长条继续画。
var note_states: Dictionary = {}
## 判成 MISS 时的谱面拍：hold 整条按 0.24 拍淡出，不硬切。
var note_state_beats: Dictionary = {}
## 环编辑工作区模式：左键拖空白旋转、滚轮缩放。
var ring_edit_mode: bool = false
## 工作区当前选中的演出指令：文本拖动和滤镜区域描边都靠它。
var selected_command: AlphaCommand = null
var _text_drag: AlphaCommand = null
var _text_drag_offset := Vector2.ZERO
var _ring_line_width := RING_WIDTH
var _ring_glow_width := GLOW_WIDTH
var _jline_active := false
var _jline_color := Color(0.62, 0.64, 0.68)
var _jline_alpha := 1.0
var _last_jline_key := ""
var _jline_default_applied := false
var _ring_rotating: bool = false
var _ring_rot_last: float = 0.0
var _drawing_path: bool = false
## 绘制中的原始鼠标轨迹（屏幕坐标）：先显示原始轨迹，松手再投影/平滑成 Path。
var _path_points: Array[Vector2] = []
## 每帧复用的可见音符缓冲，避免 _draw_notes 每次都新建数组。
var _visible_notes_buf: Array[Note] = []
## _draw_notes_native 的整层输入缓冲（按帧清空复用，避免每帧 10 个 Packed 数组分配）。
var _note_starts := PackedFloat64Array()
var _note_spans := PackedFloat64Array()
var _note_steps := PackedInt32Array()
var _note_scales := PackedFloat64Array()
var _note_kinds := PackedInt32Array()
var _note_tints := PackedColorArray()
var _note_alphas := PackedFloat64Array()
var _note_link_a := PackedVector2Array()
var _note_link_b := PackedVector2Array()
var _note_partner_alphas := PackedFloat64Array()
## 扫键串里要补画判定圈的铃（_draw_notes_native 收集，原生层之后画）。
var _sweep_bells_buf: Array[Note] = []
## 可见 Path 缓冲：_visible_paths 每次清空重填，_draw_paths 用完即弃。
var _visible_paths_buf: Array[Note] = []
## Seek 层的三个取音符缓冲：_draw_seeks → _seek_warnings → _seek_previews 是顺序调用，
## 但各留一份，避免将来在循环里再取一次窗口时互相踩。
var _seek_draw_notes: Array[Note] = []
var _seek_warn_notes: Array[Note] = []
var _seek_preview_notes: Array[Note] = []
var _has_seek_chart: Chart = null
var _has_seek_version: int = -1
var _has_seek_value: bool = false
var _path_head_angle: float = 0.0


func _init() -> void:
	_track_rng.seed = 0x7A11B


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	focus_mode = Control.FOCUS_CLICK
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_app = get_node_or_null("/root/App")
	_build_layers()
	_build_3d()
	_build_filter_layer()
	mouse_entered.connect(_on_mouse_entered)
	mouse_exited.connect(_on_mouse_exited)
	resized.connect(_on_resized)
	if _app != null:
		_app.chart_changed.connect(_on_chart_changed)
		_app.chart_live_changed.connect(_on_chart_live_changed)
		_app.ring_live_changed.connect(_on_ring_live_changed)
		_app.ring_changed.connect(_on_ring_changed)
		_app.selection_changed.connect(_on_selection_changed)
		_app.playhead_changed.connect(_on_playhead_changed)
		_app.tool_changed.connect(_on_tool_changed)
	set_process(true)


func _exit_tree() -> void:
	if not playtest_mode:
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_stop_video(true)
	_clear_storyboard_native_textures()


## 画质档：0 = 全开，1 = 省电（只降 3D 背景的渲染分辨率，音符永远按全画质画）。
## 试玩里由实测帧时自动降档，只为让弱机也能稳住节奏。
## 全屏滤镜层（屏幕采样 shader）；由 <FLASH>/<HUE>/<ZOOM> 等滤镜指令逐帧驱动。
var _filter_layer: ColorRect = null
## TRAIL 用的历史帧：一个 SubViewport 每帧把预览区域拷成纹理，
## 滤镜再采样上一帧的纹理做残影。
var _trail_viewport: SubViewport = null
var _trail_rect: TextureRect = null
var _trail_active: bool = false
## 滤镜层是否常驻。false = 只在有滤镜生效时显示（默认，省掉每帧一次整屏拷贝 +
## 屏幕纹理 mip 链 + 全屏 pass）；true = 旧行为，调试用。
const FILTER_ALWAYS_ON := false
## 启动后先让滤镜层可见这么多帧，把 shader 首次编译的卡顿吃掉——这几帧正好是
## 进入预览/试玩的瞬间，肉眼看不到。
const FILTER_WARMUP_FRAMES := 3
var _filter_warmup_left: int = FILTER_WARMUP_FRAMES
## 同一帧 _filter_state 会被 process/draw 调 3 次，缓存一份就够。
var _filter_cache_chart: Chart = null
var _filter_cache_t := NAN
var _filter_cache_version := -1
var _filter_cache_state: Dictionary = {}
var _filter_commands_chart: Chart = null
var _filter_commands_version := -1
var _filter_commands_cache: Array[AlphaCommand] = []
var _filter_commands_max_extent := 0.0
var quality_level: int = 0
## 音符弧带采样精度：true = 1/4°（全画质），false = 1/6°（省电，边缘略方）。
var note_detail_fine: bool = true
## 音符粉色柔光 / 拖尾长度 / 命中特效强度 / 小节线：全部来自视图菜单的画质项。
var note_glow: bool = true
## 轨道光效：鼠标角度的楔形底光 + 命中环扇形；只影响画面。
var track_glow: bool = true
## 实验粒子层：开启后按下/命中光改由粒子层接管，悬停仍走解析光带。默认关。
var track_particles: bool = false
## 试玩里任意判定输入按住期间为 true；由 playtest 每帧写入。
var track_pressed: bool = false:
	set(value):
		if track_pressed == value:
			return
		track_pressed = value
		_playhead_redraw_pending = true
## 每次新输入闪一下：angle / age。只标记按下的位置，不跟随后续移动。
var _track_press_flashes: Array[Dictionary] = []
## 悬停柔光进出的淡入淡出；光标离开环时不会瞬间消失。
var _track_hover_fade: float = 0.0
var _track_last_angle: float = NAN
## 粒子层的火花：pos 用环平面 (angle, radius)，每帧再投影。
var _track_sparks: Array[TrackSpark] = []
## 一帧内的全部轨道柔光楔形攒成一个三角数组提交：原来每条光带一次
## draw_polygon（还要现场耳切三角化），命中密集时一帧几十次 draw call。
var _wedge_pts := PackedVector2Array()
var _wedge_cols := PackedColorArray()
var _wedge_idx := PackedInt32Array()
var _track_spark_carry: float = 0.0
var _track_rng := RandomNumberGenerator.new()
## 爆点分层：按判定档位逐层减（借 Estella 的 full/mid/dynamic 结构，形状仍是舞萌式）。
const FX_FLASH := 1
const FX_STAR := 2
const FX_DISK := 4
const FX_CORE_RING := 8
const FX_SPARKS := 32
## 命中爆点：所有档位统一 0.24s，白闪 0.12s；只差层数和大小。
const FX_BURST_SEC := 0.24
const FX_FLASH_SEC := 0.12
## Path 尾的爆环和轨道光比普通音符长，避免“一下就没了”；星头/星尾本体跟 Tap 走 NOTE_POP_SEC。
const PATH_BURST_SEC := 0.46
const PATH_TRACK_SEC := 0.36
## Path 头/尾的白闪 + 双层扩散环 + 12 道旋转放射线；环一路扩到球外再淡掉。
const PATH_HEAD_FX_SEC := 0.46
## 命中后整颗星头（球、星星、白环、阴影）一起放大到的倍数，和旧版一致。
const PATH_POP_SCALE := 2.2
var cursor_trail_mode: String = "long"
var fx_budget: String = "full"
var bar_lines_visible: bool = true
## 3D 背景渲染分辨率与刷新率（2D 与判定永远按游戏帧率）。
var ring_3d_scale: String = "high"
## 0 = 关，1 = 2x，2 = 4x
var msaa_3d_level: int = 1


func set_quality_level(level: int) -> void:
	var next := clampi(level, 0, 1)
	if next == quality_level:
		return
	quality_level = next
	apply_ring_quality()


func apply_playfield_quality(settings: Node) -> void:
	use_3d_ring = bool(settings.use_3d_ring)
	msaa_3d_level = int(settings.msaa_3d_level)
	ring_3d_scale = String(settings.ring_3d_scale)
	apply_ring_quality()


## 3D 背景分辨率：菜单选的高/中/低，再叠加弱机自动降档（降一档，最低 0.4）。
func apply_ring_quality() -> void:
	if _subviewport == null:
		return
	var scale := 1.0
	match ring_3d_scale:
		"high":
			scale = 0.85
		"mid":
			scale = 0.65
		"low":
			scale = 0.5
	if quality_level > 0:
		scale = maxf(0.4, scale - 0.15)
	_subviewport.scaling_3d_scale = scale
	# 抗锯齿按模式组合：MSAA / FXAA / TAA / MSAA+FXAA。
	_subviewport.msaa_3d = Viewport.MSAA_DISABLED
	_subviewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	_subviewport.use_taa = false
	match msaa_3d_level:
		1:
			_subviewport.msaa_3d = Viewport.MSAA_2X
		2:
			_subviewport.msaa_3d = Viewport.MSAA_4X
		3:
			_subviewport.msaa_3d = Viewport.MSAA_8X
		4:
			_subviewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
		5:
			_subviewport.use_taa = true
		6:
			_subviewport.msaa_3d = Viewport.MSAA_2X
			_subviewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
		7:
			_subviewport.msaa_3d = Viewport.MSAA_4X
			_subviewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
	# 静止画面下子视口是 DISABLED，改分辨率/抗锯齿要自己补一帧。
	_force_3d_frame = true
	if _overlay != null:
		_redraw_all()


## 暂停 / 结算：冻结 3D 子视口（保留最后一帧），但不接管 _process 归属。
## 试玩的帧是 Playtest 主动驱动的，不能在这里 set_process(true)。
func freeze_ring_3d(frozen: bool) -> void:
	if _subviewport == null:
		return
	if frozen:
		_subviewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_render_mode = SubViewport.UPDATE_DISABLED
	else:
		_force_3d_frame = use_3d_ring
		_render_mode = -1


func set_suspended(suspended: bool) -> void:
	set_process(not suspended)
	_suspended = suspended
	if suspended:
		# Hidden previews must not keep decoding/uploading video or holding textures.
		_stop_video(true)
		if _video != null:
			_video.visible = false
		if _video_helper != null:
			_video_helper.visible = false
		_drop_storyboard_native_texture_refs()
	if _subviewport == null:
		return
	if suspended:
		_subviewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_render_mode = SubViewport.UPDATE_DISABLED
	else:
		_force_3d_frame = use_3d_ring
		_render_mode = -1


func get_chart() -> Chart:
	if chart_override != null:
		return chart_override
	if _app == null:
		return null
	return _app.chart


func get_time_beat() -> float:
	if follow_app and _app != null:
		return _app.playhead_beat
	return time_beat


func current_view() -> Dictionary:
	var chart := get_chart()
	if chart == null:
		return ViewState.default_state()
	return BoundaryRuntime.eval_view(chart, get_time_beat())


## 建一个故事板绘制节点：外层裁剪容器由调用方建，这里只负责铺满 + 脚本。
func _make_storyboard_draw(clip: Control, node_name: String, flag: String, material: Material) -> Control:
	var draw := Control.new()
	draw.name = node_name
	draw.set_script(load("res://charter/preview_overlay.gd"))
	draw.mouse_filter = Control.MOUSE_FILTER_IGNORE
	draw.set("preview", self)
	draw.set(flag, true)
	if material != null:
		draw.material = material
	clip.add_child(draw)
	draw.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return draw


## 安全框（854×480 或 640×480）在预览里的矩形：宽屏场按高度铺满，编辑器预览用 contain。
func _storyboard_field_rect() -> Rect2:
	var wide := _storyboard_field_width() == Storyboard.FIELD_WIDTH_WIDE
	var scale := size.y / Storyboard.FIELD_HEIGHT
	if storyboard_fit:
		scale = minf(size.x / Storyboard.field_rect(wide).size.x, size.y / Storyboard.FIELD_HEIGHT)
	var bounds := Storyboard.field_rect(wide)
	var offset := size * 0.5 - Vector2(320.0, 240.0) * scale
	return Rect2(offset + bounds.position * scale, bounds.size * scale)


## 把 5 个裁剪容器摆到安全框上；绘制子节点铺满容器（坐标从安全框左上角算）。
func _update_storyboard_clip_rects() -> void:
	var rect := _storyboard_field_rect()
	for clip in [_storyboard_bg_clip, _storyboard_add_bg_clip, _storyboard_fg_clip,
			_storyboard_top_clip, _storyboard_add_fg_clip]:
		if clip == null:
			continue
		clip.set_anchors_preset(Control.PRESET_TOP_LEFT)
		clip.position = rect.position
		clip.size = rect.size
		for child in clip.get_children():
			(child as Control).set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and is_node_ready():
		_update_storyboard_clip_rects()
	elif what == NOTIFICATION_WM_WINDOW_FOCUS_IN and is_node_ready():
		_local_mouse = get_local_mouse_position()
		_local_mouse_valid = true


func _build_layers() -> void:
	_bg = TextureRect.new()
	_bg.name = "StageBackground"
	var space := GradientTexture2D.new()
	space.width = 512
	space.height = 512
	space.fill = GradientTexture2D.FILL_RADIAL
	space.fill_from = Vector2(0.5, 0.46)
	space.fill_to = Vector2(1.0, 0.95)
	var space_gradient := Gradient.new()
	space_gradient.set_color(0, Color("#151D2B"))
	space_gradient.set_color(1, Color("#05070B"))
	space.gradient = space_gradient
	_bg.texture = space
	_bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bg.stretch_mode = TextureRect.STRETCH_SCALE
	_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_bg)
	_bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_background_image = TextureRect.new()
	_background_image.name = "BackgroundImage"
	_background_image.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_background_image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_background_image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_background_image.modulate = Color(1, 1, 1, 0.32)
	_background_image.visible = false
	add_child(_background_image)
	_background_image.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_video = VideoStreamPlayer.new()
	_video.name = "Video"
	_video.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_video.visible = false
	_video.expand = true
	_video.volume_db = -80.0
	add_child(_video)
	_video.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_video_helper = TextureRect.new()
	_video_helper.name = "VideoHelper"
	_video_helper.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_video_helper.visible = false
	_video_helper.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_video_helper.stretch_mode = TextureRect.STRETCH_SCALE
	add_child(_video_helper)
	_video_helper.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_viewport_container = SubViewportContainer.new()
	_viewport_container.name = "ViewportContainer"
	_viewport_container.stretch = false
	_viewport_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_viewport_container)
	_viewport_container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_subviewport = SubViewport.new()
	_subviewport.name = "SubViewport"
	_subviewport.transparent_bg = true
	_subviewport.own_world_3d = true
	_subviewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_subviewport.size = Vector2i(maxi(1, int(size.x)), maxi(1, int(size.y)))
	_subviewport.scaling_3d_scale = 1.0
	_subviewport.msaa_3d = Viewport.MSAA_2X
	_subviewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_viewport_container.add_child(_subviewport)

	_overlay = Control.new()
	_overlay.set_script(load("res://charter/preview_overlay.gd"))
	_overlay.name = "Overlay"
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.set("preview", self)
	# Overlay 根节点只当容器：绘制全部交给子层，避免和子层重复画一遍。
	_overlay.set("layer_name", "none")
	add_child(_overlay)
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_layer_nodes.clear()
	for layer in OVERLAY_LAYERS:
		var node := Control.new()
		node.name = "Layer_" + layer
		node.set_script(load("res://charter/preview_overlay.gd"))
		node.mouse_filter = Control.MOUSE_FILTER_IGNORE
		node.set("preview", self)
		node.set("layer_name", layer)
		if layer == "track":
			# 轨道光走加法混合：叠在判定环上、音符下面，和 WACCA 的 guide lane 一致。
			var track_material := CanvasItemMaterial.new()
			track_material.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
			node.material = track_material
		_overlay.add_child(node)
		node.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_layer_nodes[layer] = node
	# 小节线用一个 MultiMesh 画完：每个线段一个实例，一次 draw call。
	_bars_multi = MultiMesh.new()
	_bars_multi.transform_format = MultiMesh.TRANSFORM_2D
	_bars_multi.use_colors = true
	var bar_quad := QuadMesh.new()
	bar_quad.size = Vector2(1.0, 3.0)
	_bars_multi.mesh = bar_quad
	_bars_multi.instance_count = 0
	_bars_capacity = 0
	_bars_shader = ShaderMaterial.new()
	_bars_shader.shader = load("res://charter/bar_line.gdshader")
	_bars_node = MultiMeshInstance2D.new()
	_bars_node.name = "BarLines"
	_bars_node.multimesh = _bars_multi
	_bars_node.material = _bars_shader
	(_layer_nodes["bars"] as Control).add_child(_bars_node)
	# 音符圆头/中心点也走实例化：壳（黑+白）与芯（染色）各一个 MultiMesh。
	var cap_tex := _cap_textures()
	# 壳也要吃实例 alpha：贴图是黑白环，透明度跟着音符淡入淡出。
	_cap_shell_multi = _make_dot_multimesh(true)
	_cap_core_multi = _make_dot_multimesh(true)
	var shell_node := MultiMeshInstance2D.new()
	shell_node.name = "NoteCaps"
	shell_node.multimesh = _cap_shell_multi
	shell_node.material = _dot_material(cap_tex[0])
	var core_node := MultiMeshInstance2D.new()
	core_node.name = "NoteCores"
	core_node.multimesh = _cap_core_multi
	core_node.material = _dot_material(cap_tex[1])
	var notes_layer := _layer_nodes["notes"] as Control
	notes_layer.add_child(shell_node)
	notes_layer.add_child(core_node)
	# 命中特效的圆点：放在 fx 层，随该层一起绘制。
	_fx_dot_multi = _make_dot_multimesh(true)
	var fx_dot_node := MultiMeshInstance2D.new()
	fx_dot_node.name = "FxDots"
	fx_dot_node.multimesh = _fx_dot_multi
	fx_dot_node.material = _dot_material(_fx_dot_texture())
	(_layer_nodes["fx"] as Control).add_child(fx_dot_node)
	# 光标单独一层：鼠标移动只重绘这一层，不再重画整个场景。
	_cursor_layer = Control.new()
	_cursor_layer.set_script(load("res://charter/preview_overlay.gd"))
	_cursor_layer.name = "CursorLayer"
	_cursor_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cursor_layer.set("preview", self)
	_cursor_layer.set("cursor_only", true)
	add_child(_cursor_layer)
	_cursor_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_viewport_container.visible = use_3d_ring and show_playfield
	# 整张故事板都垫在 3D 判定环、音符、HUD 和光标下面；Foreground/Overlay 只影响
	# 故事板内部的遮挡顺序。故事板统一裁到安全框：裁剪容器 = 安全框，绘制子节点铺满它。
	_storyboard_bg_clip = Control.new()
	_storyboard_bg_clip.name = "StoryboardBackgroundClip"
	_storyboard_bg_clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_storyboard_bg_clip.clip_contents = true
	add_child(_storyboard_bg_clip)
	move_child(_storyboard_bg_clip, _viewport_container.get_index())
	_storyboard_bg = _make_storyboard_draw(_storyboard_bg_clip, "StoryboardBackground", "storyboard_background", null)

	var add_material := CanvasItemMaterial.new()
	add_material.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	_storyboard_add_bg_clip = Control.new()
	_storyboard_add_bg_clip.name = "StoryboardAdditiveClip"
	_storyboard_add_bg_clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_storyboard_add_bg_clip.clip_contents = true
	add_child(_storyboard_add_bg_clip)
	move_child(_storyboard_add_bg_clip, _viewport_container.get_index())
	_storyboard_add_bg = _make_storyboard_draw(_storyboard_add_bg_clip, "StoryboardAdditive", "storyboard_additive", add_material)

	var add_fg_material := CanvasItemMaterial.new()
	add_fg_material.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	_storyboard_add_fg_clip = Control.new()
	_storyboard_add_fg_clip.name = "StoryboardAdditiveFrontClip"
	_storyboard_add_fg_clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_storyboard_add_fg_clip.clip_contents = true
	add_child(_storyboard_add_fg_clip)
	move_child(_storyboard_add_fg_clip, _viewport_container.get_index())
	_storyboard_add_fg = _make_storyboard_draw(_storyboard_add_fg_clip, "StoryboardAdditiveFront", "storyboard_additive", add_fg_material)
	_storyboard_add_fg.set("additive_front", true)

	# Foreground：和 Background 一样在判定环下面，只保证故事板内部顺序。
	_storyboard_fg_clip = Control.new()
	_storyboard_fg_clip.name = "StoryboardForegroundClip"
	_storyboard_fg_clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_storyboard_fg_clip.clip_contents = true
	add_child(_storyboard_fg_clip)
	move_child(_storyboard_fg_clip, _viewport_container.get_index())
	_storyboard_fg = _make_storyboard_draw(_storyboard_fg_clip, "StoryboardForeground", "storyboard_front", null)

	# Overlay：故事板内部最上层，但仍低于判定环/音符/HUD。
	_storyboard_top_clip = Control.new()
	_storyboard_top_clip.name = "StoryboardOverlayClip"
	_storyboard_top_clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_storyboard_top_clip.clip_contents = true
	add_child(_storyboard_top_clip)
	move_child(_storyboard_top_clip, _viewport_container.get_index())
	_storyboard_top = _make_storyboard_draw(_storyboard_top_clip, "StoryboardOverlay", "storyboard_overlay", null)
	# 加色前景放在故事板内部最上层，但仍整体低于判定环/音符/HUD。
	move_child(_storyboard_add_fg_clip, _viewport_container.get_index())

	_update_storyboard_clip_rects()
	# 图层是在 _ready 里建的，构造期间可能已经设过明暗，这里补一次。
	set_background_brightness(background_brightness)


func _build_3d() -> void:
	_world = Node3D.new()
	_world.name = "World3D"
	_subviewport.add_child(_world)

	var environment := Environment.new()
	environment.background_mode = Environment.BG_CLEAR_COLOR
	environment.background_color = Color(0.0, 0.0, 0.0, 0.0)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.18, 0.20, 0.26, 1.0)
	environment.ambient_light_energy = 0.7
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var world_env := WorldEnvironment.new()
	world_env.environment = environment
	_world.add_child(world_env)

	_camera = Camera3D.new()
	_camera.name = "Camera"
	_camera.fov = 42.0
	_camera.near = 1.0
	_camera.far = 6000.0
	_camera.position = Vector3(0, 0, 1200)
	_world.add_child(_camera)
	_camera.current = true
	_camera.look_at(Vector3.ZERO, Vector3.UP)

	_ring_root = Node3D.new()
	_ring_root.name = "RingRoot"
	_world.add_child(_ring_root)

	_ring_material = StandardMaterial3D.new()
	_ring_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ring_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ring_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_ring_material.albedo_color = Color(0.62, 0.64, 0.68, 0.95)
	_ring_material.albedo_texture = _edge_fade_texture()
	_ring_material.render_priority = 3

	_glow_material = StandardMaterial3D.new()
	_glow_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_glow_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_glow_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_glow_material.albedo_color = Color(0.37, 0.85, 0.81, 0.12)
	_glow_material.albedo_texture = _edge_fade_texture()
	_glow_material.render_priority = 2

	_stage_material = StandardMaterial3D.new()
	_stage_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_stage_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_stage_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_stage_material.albedo_color = Color(0.62, 0.68, 0.78, 0.16)
	_stage_material.render_priority = -2

	_disc_material = StandardMaterial3D.new()
	_disc_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_disc_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_disc_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_disc_material.albedo_color = Color(0.05, 0.07, 0.10, 0.45)
	_disc_material.render_priority = -3

	_beams_material = StandardMaterial3D.new()
	_beams_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_beams_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_beams_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_beams_material.albedo_color = Color(0.50, 0.70, 0.78, 0.032)
	_beams_material.render_priority = -2



	_rim_material = StandardMaterial3D.new()
	_rim_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_rim_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_rim_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_rim_material.albedo_color = Color(0.02, 0.03, 0.045, 0.72)
	_rim_material.render_priority = -4

	_bezel_material = StandardMaterial3D.new()
	_bezel_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_bezel_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_bezel_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_bezel_material.albedo_color = Color(0.95, 0.90, 0.78, 0.80)
	_bezel_material.render_priority = 4

	_shadow_material = StandardMaterial3D.new()
	_shadow_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_shadow_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_shadow_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_shadow_material.albedo_color = Color(0.0, 0.0, 0.0, 0.55)
	_shadow_material.albedo_texture = _edge_fade_texture()
	_shadow_material.render_priority = 1

	_disc_mesh = MeshInstance3D.new()
	_ring_root.add_child(_disc_mesh)
	_build_disc()
	_beams_mesh = MeshInstance3D.new()
	_ring_root.add_child(_beams_mesh)
	_build_beams()
	_rim_mesh = MeshInstance3D.new()
	_rim_mesh.position = Vector3(0, 0, -34)
	_ring_root.add_child(_rim_mesh)
	_build_rim()
	_stage_mesh = MeshInstance3D.new()
	_ring_root.add_child(_stage_mesh)
	_build_stage()
	_bezel_mesh = MeshInstance3D.new()
	_ring_root.add_child(_bezel_mesh)
	_build_bezel_gpu()
	# 判定环放大后，装饰（圆盘/舞台/金线/外圈）留在原设计半径：抵消父节点缩放。
	var decor_scale := Vector3.ONE / PLAY_RING_SCALE
	for decor in [_disc_mesh, _beams_mesh, _rim_mesh, _stage_mesh, _bezel_mesh]:
		(decor as Node3D).scale = decor_scale
	# 外圈有固定的 z 偏移，父节点缩放会把它推远；这里抵消掉，保持原来的投影大小。
	_rim_mesh.position = Vector3(0, 0, -34.0 / PLAY_RING_SCALE)
	_shadow_mesh = MeshInstance3D.new()
	# 阴影带贴着环线往下投：位移取半个带宽，环带的上沿正好压在环线上，中间不漏缝。
	_shadow_mesh.position = Vector3(0, -RING_SHADOW_WIDTH * 0.5, -2)
	_ring_root.add_child(_shadow_mesh)
	_glow_mesh = MeshInstance3D.new()
	_ring_root.add_child(_glow_mesh)
	_ring_mesh = MeshInstance3D.new()
	_ring_root.add_child(_ring_mesh)
	_ring_surface = RibbonSurface.new(_ring_material)
	_glow_surface = RibbonSurface.new(_glow_material)
	_shadow_surface = RibbonSurface.new(_shadow_material)
	_ring_mesh.mesh = _ring_surface.mesh
	_glow_mesh.mesh = _glow_surface.mesh
	_shadow_mesh.mesh = _shadow_surface.mesh


## The playtest advances geometry once before judgement, using the same camera
## and beat that the overlay will draw for this frame.
func prepare_playtest_frame(beat: float, delta: float) -> void:
	time_beat = beat
	_process(delta)


func _process(_delta: float) -> void:
	var proc_start := Time.get_ticks_usec()
	# 热身帧计数放在 chart 空检查之前：没有谱面时也要走完预热并隐藏滤镜层。
	if _filter_warmup_left > 0:
		_filter_warmup_left -= 1
		if _filter_warmup_left == 0:
			_set_filter_visible(false)
	var chart := get_chart()
	if chart == null:
		if not _last_video_path.is_empty() or _video_loading or _video_load_failed \
				or _media_active or _media != null or _video_visible() or _has_video():
			_stop_video(true)
			_refresh_background_layering()
		_trim_storyboard_textures(Time.get_ticks_msec())
		_update_filter_visibility(null, 0.0)
		return
	if follow_app and _app != null and _app.chart != _last_chart_ref:
		_last_chart_ref = _app.chart
		_mesh_dirty = true
		_last_fit_key = ""
		_last_mesh_key = ""
	var auto_on := auto_cursor.is_finite()
	if auto_on != _auto_cursor_active:
		_auto_cursor_active = auto_on
		if not auto_on:
			_local_mouse = get_local_mouse_position()
			_local_mouse_valid = true
	if not _local_mouse_valid:
		_local_mouse = get_local_mouse_position()
		_local_mouse_valid = true
	var local_mouse := auto_cursor if auto_on else _local_mouse
	_update_mouse_tilt(_delta, local_mouse)
	_update_hud_bake()
	var track_lights_live := false
	for i in range(_track_press_flashes.size() - 1, -1, -1):
		_track_press_flashes[i]["age"] = float(_track_press_flashes[i]["age"]) + _delta
		if float(_track_press_flashes[i]["age"]) >= TRACK_FLASH_SEC:
			_track_press_flashes.remove_at(i)
		else:
			track_lights_live = true
	var prev_track_angle := _track_last_angle
	if playtest_mode and track_glow:
		var hover_angle := _track_cursor_angle()
		var hover_target := 1.0 if not is_nan(hover_angle) else 0.0
		var hover_before := _track_hover_fade
		_track_hover_fade = move_toward(_track_hover_fade, hover_target, _delta / TRACK_HOVER_FADE_SEC)
		if _track_hover_fade != hover_before:
			track_lights_live = true
		if track_particles and (_track_hover_fade > 0.0 or not _track_sparks.is_empty()):
			_update_track_particles(chart, _delta)
			track_lights_live = true
	elif _track_hover_fade != 0.0 or not _track_sparks.is_empty() or not _track_press_flashes.is_empty():
		_track_hover_fade = 0.0
		_track_sparks.clear()
		_track_press_flashes.clear()
		track_lights_live = true
	if track_lights_live:
		_invalidate_layers(["track"])
	var track_angle_changed := _track_last_angle != prev_track_angle \
		and not (is_nan(_track_last_angle) and is_nan(prev_track_angle))
	for i in range(_pulses.size() - 1, -1, -1):
		_pulses[i]["age"] = float(_pulses[i].get("age", 0.0)) + _delta
		if float(_pulses[i]["age"]) > maxf(0.42, float(_pulses[i].get("fx_sec", FX_BURST_SEC))):
			_pulses.remove_at(i)
	for i in range(_track_hits.size() - 1, -1, -1):
		_track_hits[i]["age"] = float(_track_hits[i].get("age", 0.0)) + _delta
		if float(_track_hits[i]["age"]) > float(_track_hits[i].get("sec", TRACK_HIT_SEC)):
			_track_hits.remove_at(i)
	for i in range(_note_pops.size() - 1, -1, -1):
		_note_pops[i]["age"] = float(_note_pops[i].get("age", 0.0)) + _delta
		if float(_note_pops[i]["age"]) > float(_note_pops[i].get("sec", NOTE_POP_SEC)):
			_note_pops.remove_at(i)
	var t := get_time_beat()
	# 预览球：选中单段 Path 时按真实时长循环；改起止拍后下一帧就按新速度走。
	var preview_note := _selected_path_note()
	var preview_id := preview_note.id if preview_note != null else -1
	if preview_id != _path_preview_note_id:
		_path_preview_note_id = preview_id
		_path_preview_phase = 0.0
		_invalidate_layers(["preview"])
	if preview_note != null and not playtest_mode and interactive:
		var preview_beats_per_sec := chart.timing.bpm_at(preview_note.beat) / 60.0
		var preview_total := maxf(0.001, preview_note.duration())
		_path_preview_phase = fmod(_path_preview_phase + _delta * preview_beats_per_sec,
			preview_total + PATH_PREVIEW_GAP)
		_invalidate_layers(["preview"])
	# 显隐必须在绘制之前定下来（在 _draw 里改 visible 会晚一帧），所以放在 _process。
	_update_filter_visibility(chart, t)
	# 残影历史帧必须在主视口这一帧画完之前抓上一帧；用 UPDATE_ONCE 每帧抓一次。
	var trail_live := false
	if not _filter_commands(chart).is_empty():
		trail_live = float(_filter_state(chart, t).get("uniforms", {}).get("trail", 0.0)) > 0.001
	if _trail_viewport != null:
		if trail_live:
			_sync_trail_viewport()
			_trail_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		else:
			_trail_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
			_trail_active = false
	var time_changed := absf(t - _last_process_time) > 0.0005
	var jline := jline_state(chart, t)
	var jline_key := _jline_key(jline)
	if jline_key != _last_jline_key:
		_last_jline_key = jline_key
		_mesh_dirty = true
	_apply_jline(jline)
	var mesh_key := _mesh_key(chart, t)
	var view_changed := _update_transform(t)
	var mesh_changed := _mesh_dirty or mesh_key != _last_mesh_key
	var flat_dirty := _mesh_dirty and not use_3d_ring
	if use_3d_ring and mesh_changed:
		# 形变时每帧重建：30Hz 的几何更新会让环比音符慢半拍，看起来就是卡顿。
		var mesh_start := Time.get_ticks_usec()
		_update_ring_mesh(chart, t)
		_perf_mesh_usec += Time.get_ticks_usec() - mesh_start
		_last_mesh_key = mesh_key
		_last_mesh_usec = Time.get_ticks_usec()
		view_changed = true
	if not use_3d_ring and _mesh_dirty:
		_mesh_dirty = false
	_ensure_avg_radius(chart, t)
	_update_background(chart)
	_update_video(chart, t)
	_update_storyboard_textures(chart, t)
	# 判定环光晕固定亮度，不再跟着拍子呼吸。
	var glow_alpha := 0.12
	if _jline_active:
		_glow_material.albedo_color = Color(_jline_color.r, _jline_color.g, _jline_color.b, glow_alpha * _jline_alpha)
	else:
		_glow_material.albedo_color = Color(0.37, 0.92, 0.86, glow_alpha)
	if playtest_mode:
		mouse_screen = local_mouse
		mouse_inside = true
		var perf_now := Time.get_ticks_usec()
		if _perf_since_usec == 0:
			_perf_since_usec = perf_now
		elif perf_now - _perf_since_usec >= 2000000 and _perf_frames > 0:
			var per := float(maxi(1, _perf_frames)) * 1000.0
			if OS.is_debug_build():
				print("[perf] fps=%.0f draw=%.2f proc=%.2f mesh=%.2f | path=%.2f hold=%.2f note=%.2f fx=%.2f hud=%.2f bar=%.2f cursor=%.2f audio=%.2f" % [
					Engine.get_frames_per_second(),
					float(_perf_draw_usec) / float(maxi(1, _perf_frames)) / 1000.0,
					float(_perf_proc_usec) / float(maxi(1, _perf_frames)) / 1000.0,
					float(_perf_mesh_usec) / per,
					float(_perf_sections[1]) / per,
					float(_perf_sections[2]) / per,
					float(_perf_sections[3]) / per,
					float(_perf_sections[4]) / per,
					float(_perf_sections[5]) / per,
					float(_perf_sections[6]) / per,
					float(_perf_sections[7]) / per,
					float(_perf_sections[8]) / per,
				])
			_perf_draw_usec = 0
			_perf_frames = 0
			_perf_sections = [0, 0, 0, 0, 0, 0, 0, 0, 0]
			_perf_proc_usec = 0
			_perf_mesh_usec = 0
			_perf_since_usec = perf_now
	var mouse_moved := mouse_screen.distance_to(_last_mouse_screen) > 0.1
	if mouse_inside and (playtest_mode or (playing and Engine.get_process_frames() % 6 == 0) or mouse_moved):
		# 画 Path 时不做环上吸附：这段完全用不到，省下的就是帧预算。
		if not _drawing_path:
			_update_cursor()
	var trail_changed := _update_cursor_trail(_delta)
	# 场景层只在时间/几何/特效变化时重绘；鼠标移动只触发光标层。
	# 分层后：时间/镜头变化重画所有场景层；只有特效在动时只重画特效层。
	var redraw_pending := _playhead_redraw_pending
	var scene_dirty := redraw_pending or time_changed or view_changed or flat_dirty
	_playhead_redraw_pending = false
	var fx_live := not _pulses.is_empty() or not _note_pops.is_empty() \
		or not _track_hits.is_empty()
	if scene_dirty:
		# 大部分层依赖时间推进必须重画；轨道光/特效/空层只在真有内容或
		# 状态变化时重画（静止画面每帧省下 track 楔形重建与空层调度）。
		for layer in OVERLAY_SCENE_LAYERS:
			if layer == "track" or layer == "fx" or layer == "bars":
				continue
			if layer == "stage" and use_3d_ring and chart != null and chart.commands.is_empty():
				continue
			if layer == "limit" and chart != null and chart.regions.is_empty():
				continue
			if layer == "seek" and chart != null and not _chart_has_seek(chart):
				continue
			if layer == "preview" and playtest_mode:
				continue
			var layer_node: Control = _layer_nodes.get(layer)
			if layer_node != null:
				layer_node.queue_redraw()
		# HUD 跟场景同帧重画，但只有显示值真的变了才重画：数值在变化的当帧就刷新，
		# 静止帧不再白算两条弧和文字。连击走单独的 combo 层，仍然同帧。
		# 试玩还会在写完 HUD 值之后自己调一次（判定发生在 _process 之后，只靠这里会晚一帧）。
		if not playtest_mode:
			# 试玩由 Playtest._update_hud_state 在判定更新后统一刷新，避免同帧算两次键。
			invalidate_hud_if_changed(chart, t)
		_perf_frames += 1
		if chart != null:
			var bars_t := Time.get_ticks_usec()
			_update_bar_multimesh(chart, t, mesh_key)
			_perf_sections[6] += Time.get_ticks_usec() - bars_t
	elif fx_live:
		_invalidate_layers(["fx", "path"] if _path_pops_alive() else ["fx"])
		_perf_frames += 1
	var track_mode := playtest_mode and track_glow
	var track_has_content := track_mode and (_track_hover_fade > 0.001 or track_pressed \
		or not _track_hits.is_empty() or not _track_press_flashes.is_empty() \
		or (track_particles and not _track_sparks.is_empty()))
	var track_dirty := track_lights_live or track_angle_changed \
		or mouse_screen != _last_mouse_screen \
		or view_changed or mesh_changed or flat_dirty or redraw_pending \
		or track_mode != _track_mode_prev or track_has_content != _track_content_prev \
		or track_pressed != _track_pressed_prev or track_particles != _track_particles_prev \
		or not _track_hits.is_empty() or not _track_press_flashes.is_empty()
	if track_dirty:
		_invalidate_layers(["track"])
	_track_mode_prev = track_mode
	_track_content_prev = track_has_content
	_track_pressed_prev = track_pressed
	_track_particles_prev = track_particles
	var fx_content := fx_live or (chart != null and not chart.commands.is_empty()) or ring_edit_mode
	if fx_content or _fx_content_prev:
		_invalidate_layers(["fx"])
	_fx_content_prev = fx_content
	var sb_ms := NAN
	if show_storyboard and _storyboard != null and (time_changed or _sb_queued_ms < -1.0e8):
		# 故事板有自己的 2D 坐标，环的形变/镜头变化不会影响它。
		sb_ms = chart.timing.beat_to_chart_ms(t) - chart.offset_ms
		_sb_sample_interval = _storyboard_sample_interval()
		if absf(sb_ms - _sb_queued_ms) >= maxf(0.0001, _sb_sample_interval):
			_sb_queued_ms = sb_ms
			if not _mm_active:
				_queue_storyboard_redraw()
	_update_storyboard_mm(chart, t, sb_ms)
	if mouse_moved or time_changed or view_changed or trail_changed or not _cursor_trail.is_empty():
		_cursor_layer.queue_redraw()
	var render_playfield: bool = use_3d_ring and show_playfield
	if _viewport_container != null:
		_force_3d_frame = _force_3d_frame or (render_playfield and not _viewport_container.visible)
		_viewport_container.visible = render_playfield
	if render_playfield:
		# 3D 子视口只在这个 3D 场景本身变了才重渲染：环网格（形变）/镜头（含鼠标倾斜）。
		# 时间推进、音符下落、HUD、轨道光都在 2D 层，不构成重画 3D 的理由；
		# 显隐切换/画质改动由 _force_3d_frame 补一帧。
		# 形变时每帧都要重画：UPDATE_ONCE 渲染完会被引擎改回 DISABLED，
		# 而缓存的 _render_mode 还停在 ONCE，后面的帧就再也不更新（正是卡顿/不动的来源）。
		_update_3d_mode(view_changed, mesh_changed)
	elif _subviewport != null and _render_mode != SubViewport.UPDATE_DISABLED:
		freeze_ring_3d(true)
	_last_process_time = t
	_last_mouse_screen = mouse_screen
	_perf_proc_usec += Time.get_ticks_usec() - proc_start


func _pair_at(chart: Chart, beat: float) -> Dictionary:
	if _pair_cache_chart == chart and _pair_cache_beat == beat:
		return _pair_cache
	_pair_cache_chart = chart
	_pair_cache_beat = beat
	_pair_cache = BoundaryRuntime.pair_at(chart, beat)
	return _pair_cache


var _mesh_key_chart: Chart = null
var _mesh_key_beat := NAN
var _mesh_key_version := -1
var _mesh_key_shape := ""
var _mesh_key_value := ""
var _mesh_key_from := ""
var _mesh_key_to := ""
var _mesh_key_p := NAN


func _mesh_key(chart: Chart, beat: float) -> String:
	# 关键帧模型：缓存键取“当前在哪两个形状之间 + 插值进度”。
	# 少了 p，形变期间键值不变，环网格就永远停在基础形状上。
	# ring_version 跟着形状顶点/镜头编辑走，拖边界时 Path 投影也要重算。
	# 每帧有 3-4 处查同一个键，缓存住避免重复拼字符串。
	if chart == _mesh_key_chart and beat == _mesh_key_beat and chart.ring_version == _mesh_key_version 			and chart.default_shape_id == _mesh_key_shape:
		return _mesh_key_value
	var pair := _pair_at(chart, beat)
	var from_id := ""
	var to_id := ""
	var p := 0.0
	if not pair.is_empty():
		var from_shape: BoundaryShape = pair.get("from")
		var to_shape: BoundaryShape = pair.get("to")
		from_id = from_shape.id if from_shape != null else "?"
		to_id = to_shape.id if to_shape != null else "?"
		p = float(pair.get("p", 0.0))
	if _mesh_key_version == chart.ring_version and _mesh_key_shape == chart.default_shape_id \
			and _mesh_key_from == from_id and _mesh_key_to == to_id and _mesh_key_p == p \
			and not _mesh_key_value.is_empty():
		_mesh_key_chart = chart
		_mesh_key_beat = beat
		return _mesh_key_value
	if pair.is_empty():
		_mesh_key_value = "%d:base:%s" % [chart.ring_version, chart.default_shape_id]
	else:
		_mesh_key_value = "%d:%s>%s:%.4f" % [chart.ring_version, from_id, to_id, p]
	_mesh_key_chart = chart
	_mesh_key_beat = beat
	_mesh_key_version = chart.ring_version
	_mesh_key_shape = chart.default_shape_id
	_mesh_key_from = from_id
	_mesh_key_to = to_id
	_mesh_key_p = p
	return _mesh_key_value


func _update_3d_mode(animate: bool, changed: bool) -> void:
	if _subviewport == null:
		return
	# 只在“需要连续帧”和“静止”之间切换；UPDATE_ONCE 会被引擎改回 DISABLED，
	# 用它做逐帧更新会卡在第一帧。
	var desired := SubViewport.UPDATE_ALWAYS if (animate or changed or _force_3d_frame) else SubViewport.UPDATE_DISABLED
	_force_3d_frame = false
	if desired != _render_mode:
		_subviewport.render_target_update_mode = desired
		_render_mode = desired


## 离线导出：没有真实鼠标输入，倾斜必须归零。导出时 _process 被停掉，
## 不归零就会把起导瞬间的鼠标位置冻进每一帧，同一份回放两次导出像素不同。
func clear_mouse_tilt() -> void:
	_tilt = Vector2.ZERO
	_tilt_target = Vector2.ZERO


func _update_mouse_tilt(delta: float, local: Vector2) -> void:
	var amount := 7.0 if playtest_mode else MOUSE_TILT_DEGREES
	# 导出回放时没有真实鼠标：用注入的回放光标，否则会跟着窗口鼠标乱抖。
	var from_auto := auto_cursor.is_finite()
	var bounds := size
	if from_auto and auto_cursor_bounds.x > 1.0 and auto_cursor_bounds.y > 1.0:
		bounds = auto_cursor_bounds
	var source_ok := (mouse_inside or playtest_mode) and Rect2(Vector2.ZERO, bounds).has_point(local)
	# 无头/基准里 get_local_mouse_position() 恒为 (0,0)，不能把它当成「鼠标在左上角」。
	if DisplayServer.get_name() == "headless" and not from_auto:
		source_ok = false
	if not mouse_tilt or amount <= 0.001 or not source_ok:
		_tilt_target = Vector2.ZERO
	else:
		_tilt_target = tilt_target_for(local, bounds, amount)
	var weight := 1.0 - exp(-maxf(0.0, delta) * 10.0)
	_tilt = _tilt.lerp(_tilt_target, weight)
	if _tilt_target == Vector2.ZERO and _tilt.length() < 0.01:
		_tilt = Vector2.ZERO


## 环的最终变换：绕 X/Y 旋转，并按倾斜量轻微平移环心（每度 2.8 设计单位）。
static func ring_transform(rotation: float, tilt_x: float, tilt_y: float,
		zoom: float, ellipse: float, tilt: Vector2) -> Transform3D:
	var basis := Basis(Vector3(0, 0, 1), deg_to_rad(rotation))
	basis = basis * Basis(Vector3(1, 0, 0), deg_to_rad(tilt_x + tilt.x))
	basis = basis * Basis(Vector3(0, 1, 0), deg_to_rad(tilt_y + tilt.y))
	# 远端那版会随倾斜把环心轻轻推一点（每度 2.8 设计单位），
	# 「只绕环心转」看起来反而平；这里按原样保留。
	return Transform3D(basis.scaled(Vector3(zoom * ellipse, zoom, zoom)),
		Vector3(-tilt.y * 2.8, -tilt.x * 2.8, 0.0))


## 鼠标位置 → 两轴倾斜角。鼠标那一侧的环靠近镜头（近大远小）：
## X 用 -ny 让上边靠近，Y 必须用 -nx 才是同一方向；用 +nx 会左右上下反着歪。
static func tilt_target_for(local: Vector2, bounds: Vector2, degrees: float) -> Vector2:
	if bounds.x <= 1.0 or bounds.y <= 1.0 or degrees <= 0.001:
		return Vector2.ZERO
	var nx := clampf((local.x - bounds.x * 0.5) / (bounds.x * 0.5), -1.0, 1.0)
	var ny := clampf((local.y - bounds.y * 0.5) / (bounds.y * 0.5), -1.0, 1.0)
	return Vector2(-ny * degrees, nx * degrees)


func _update_transform(beat: float) -> bool:
	var chart := get_chart()
	if chart == null:
		return false
	var view := BoundaryRuntime.eval_view(chart, beat)
	var rotation := float(view.get("rotation", 0.0))
	var tilt_x := float(view.get("tilt_x", 0.0))
	var tilt_y := float(view.get("tilt_y", 0.0))
	var zoom := float(view.get("zoom", 1.0))
	var ellipse := float(view.get("ellipse", 1.0))
	var dolly := float(view.get("dolly", 1.0))
	if bool(chart.metadata.get("face_camera", true)):
		# 正对镜头只忽略谱面 ViewState 的倾斜；鼠标视差仍然保留。
		tilt_x = 0.0
		tilt_y = 0.0
		ellipse = 1.0
	var view_changed := false
	if not (_last_view_raw_ok and rotation == _last_view_rot and tilt_x == _last_view_tx \
			and tilt_y == _last_view_ty and zoom == _last_view_zoom and ellipse == _last_view_ellipse \
			and dolly == _last_view_dolly and _tilt.x == _last_view_tilt_x \
			and _tilt.y == _last_view_tilt_y):
		_last_view_raw_ok = true
		_last_view_rot = rotation
		_last_view_tx = tilt_x
		_last_view_ty = tilt_y
		_last_view_zoom = zoom
		_last_view_ellipse = ellipse
		_last_view_dolly = dolly
		_last_view_tilt_x = _tilt.x
		_last_view_tilt_y = _tilt.y
		var key := "%.3f|%.3f|%.3f|%.3f|%.3f|%.3f|%.3f|%.3f" % [rotation, tilt_x, tilt_y, zoom, ellipse, dolly, _tilt.x, _tilt.y]
		view_changed = key != _last_view_key
		if view_changed:
			_last_view_key = key
			_ring_root.transform = ring_transform(rotation, tilt_x, tilt_y, zoom * PLAY_RING_SCALE, ellipse, _tilt)
	var fit_changed := false
	if not (_last_fit_raw_ok and not _last_fit_key.is_empty() and zoom == _last_fit_zoom \
			and ellipse == _last_fit_ellipse and dolly == _last_fit_dolly \
			and playtest_mode == _last_fit_playtest and size == _last_fit_size):
		_last_fit_raw_ok = true
		_last_fit_zoom = zoom
		_last_fit_ellipse = ellipse
		_last_fit_dolly = dolly
		_last_fit_playtest = playtest_mode
		_last_fit_size = size
		var fit_key := "%.3f|%.3f|%.3f|%d|%.0f|%.0f|%.1f" % [zoom, ellipse, dolly, 1 if playtest_mode else 0, size.x, size.y,
			0.0]
		fit_changed = fit_key != _last_fit_key
		# 取景 key 也要单独触发：换谱/拖形状后 view key 可能不变，但最大半径已变。
		if fit_changed:
			_last_fit_key = fit_key
			_update_camera_fit(chart, zoom, ellipse, dolly)
	return view_changed or fit_changed


## 谱面里最大的形状半径（舞台读数 / 相机取景共用）。
## 换谱（重试会重建 chart）时会被置 -1；两个使用者都必须能自己补算，
## 否则 HUD 会掉进另一条测量分支、两侧列突然往里缩。
func _ensure_design_radius(chart: Chart) -> float:
	if _max_design_radius > 0.0 or chart == null:
		return _max_design_radius
	_max_design_radius = 0.0
	# 只看实际会出现的形状：定义了但没有任何形状帧的形状不该把镜头拉远。
	var used := {chart.default_shape_id: true}
	for key in chart.sorted_shape_keys():
		used[String(key.get("shape_id", ""))] = true
	for shape_id in used:
		var shape: BoundaryShape = chart.get_shape(String(shape_id))
		if shape == null:
			continue
		for data in shape.sample_points(32):
			_max_design_radius = maxf(_max_design_radius, (data.point as Vector2).length())
	# 判定环按 PLAY_RING_SCALE 放大；520 是原来的取景下限，别让大形状被裁掉。
	_max_design_radius = maxf(520.0, _max_design_radius * PLAY_RING_SCALE)
	return _max_design_radius


func _update_camera_fit(chart: Chart, zoom: float, ellipse: float, dolly: float = 1.0) -> void:
	# 环工作区开关会把预览在两个容器间搬动，搬家途中 resized 先到、节点还没入树。
	if not is_inside_tree() or _camera == null or not _camera.is_inside_tree():
		return
	_ensure_design_radius(chart)
	var aspect := maxf(0.2, size.x / maxf(1.0, size.y))
	# 试玩时把环放大到接近满屏比例；编辑器保持原来的留白。
	var margin := 1.06 if playtest_mode else PREVIEW_MARGIN
	# dolly 是真正的镜头推拉：>1 相机靠近（环变大），<1 后退。
	# zoom 仍走原来的取景补偿，所以旧谱默认 dolly=1 时外观不变。
	var wanted := _max_design_radius * maxf(0.5, zoom) * maxf(0.5, ellipse) * margin / maxf(0.2, dolly)
	var distance := wanted / tan(deg_to_rad(_camera.fov * 0.5)) / minf(1.0, aspect)
	distance = clampf(distance, 500.0, 6000.0)
	_camera.position = Vector3(0, 0, distance)
	_camera.look_at(Vector3.ZERO, Vector3.UP)


func _update_ring_mesh(chart: Chart, beat: float) -> void:
	var split := _frame_for(chart, beat).sample_ring(192)
	var ring: PackedVector2Array = split[0]
	var gaps: PackedByteArray = split[1]
	var normals := ribbon_normals(ring)
	_ring_surface.update(ring, normals, gaps, _ring_line_width)
	_glow_surface.update(ring, normals, gaps, _ring_glow_width)
	_shadow_surface.update(ring, normals, gaps, RING_SHADOW_WIDTH)
	_last_mesh_beat = beat
	_mesh_dirty = false


## 当前拍生效的 JLINE：颜色/环宽/透明度/外圈扩张。默认后开始的接管；
## 交叉淡入时按包络权重混合，重叠段的颜色和宽度不会突然跳变。
static func jline_state(chart: Chart, t: float) -> Dictionary:
	if chart == null:
		return {"active": false}
	var active: Array[AlphaCommand] = []
	for command in chart.commands_in(AlphaCommand.CATEGORY_JLINE):
		if not command.enabled:
			continue
		if t < command.beat - 0.0001 or t > command.end_beat() + 0.0001:
			continue
		if command.envelope_at(t) <= 0.001:
			continue
		active.append(command)
	if active.is_empty():
		return {"active": false}
	var last := active[active.size() - 1]
	var crossfade := last.text_value("blend", "后开始接管") == "交叉淡入" and active.size() > 1
	if not crossfade:
		return _jline_values(last)
	var total := 0.0
	var color := Color(0, 0, 0, 0)
	var width := 0.0
	var alpha := 0.0
	var expand := 0.0
	for command in active:
		var weight := command.envelope_at(t)
		if weight <= 0.0:
			continue
		var value := _jline_values(command)
		var item: Color = value.get("color", Color.WHITE)
		color = Color(color.r + item.r * weight, color.g + item.g * weight,
			color.b + item.b * weight, color.a + item.a * weight)
		width += float(value.get("width", RING_WIDTH)) * weight
		alpha += float(value.get("alpha", 1.0)) * weight
		expand += float(value.get("expand", 0.0)) * weight
		total += weight
	if total <= 0.0001:
		return _jline_values(last)
	return {
		"active": true,
		"color": Color(color.r / total, color.g / total, color.b / total),
		"width": width / total,
		"alpha": alpha / total,
		"expand": expand / total,
	}


static func _jline_values(command: AlphaCommand) -> Dictionary:
	return {
		"active": true,
		"color": command.color_value("color", Color.WHITE),
		"width": clampf(command.number("width", 6.0), 0.5, 24.0),
		"alpha": clampf(command.number("alpha", 1.0), 0.0, 1.0),
		"expand": clampf(command.number("expand", 0.0), 0.0, 1.0),
	}


static func _jline_key(state: Dictionary) -> String:
	if not bool(state.get("active", false)):
		return "off"
	var color: Color = state.get("color", Color.WHITE)
	return "%s|%.3f|%.3f|%.3f" % [color.to_html(), float(state.get("width", RING_WIDTH)),
		float(state.get("alpha", 1.0)), float(state.get("expand", 0.0))]


func _apply_jline(state: Dictionary) -> void:
	_jline_active = bool(state.get("active", false))
	if _jline_active:
		_jline_default_applied = false
		_jline_color = state.get("color", Color.WHITE)
		_jline_alpha = clampf(float(state.get("alpha", 1.0)), 0.0, 1.0)
		_ring_line_width = clampf(float(state.get("width", RING_WIDTH)), 0.5, 24.0)
		_ring_glow_width = maxf(GLOW_WIDTH, _ring_line_width * 3.0 + float(state.get("expand", 0.0)) * 24.0)
		_ring_material.albedo_color = Color(_jline_color.r, _jline_color.g, _jline_color.b, _jline_alpha)
		return
	if _jline_default_applied:
		return
	_jline_default_applied = true
	_ring_line_width = RING_WIDTH
	_ring_glow_width = GLOW_WIDTH
	_ring_material.albedo_color = Color(0.62, 0.64, 0.68, 0.95)


func _build_beams() -> void:
	# 终末地式舞台不再使用八束光，保留空节点避免影响旧的渲染开关。
	_beams_mesh.mesh = ImmediateMesh.new()


func _build_rim() -> void:
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES, _rim_material)
	var inner := 512.0
	var outer := 600.0
	for i in 96:
		var a0 := TAU * float(i) / 96.0
		var a1 := TAU * float(i + 1) / 96.0
		var p0 := Vector2(cos(a0), sin(a0))
		var p1 := Vector2(cos(a1), sin(a1))
		mesh.surface_add_vertex(Vector3(p0.x * inner, p0.y * inner, 0.0))
		mesh.surface_add_vertex(Vector3(p0.x * outer, p0.y * outer, 0.0))
		mesh.surface_add_vertex(Vector3(p1.x * outer, p1.y * outer, 0.0))
		mesh.surface_add_vertex(Vector3(p0.x * inner, p0.y * inner, 0.0))
		mesh.surface_add_vertex(Vector3(p1.x * outer, p1.y * outer, 0.0))
		mesh.surface_add_vertex(Vector3(p1.x * inner, p1.y * inner, 0.0))
	mesh.surface_end()
	_rim_mesh.mesh = mesh


func _build_disc() -> void:
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES, _disc_material)
	var radius := 640.0
	for i in 96:
		var a0 := TAU * float(i) / 96.0
		var a1 := TAU * float(i + 1) / 96.0
		mesh.surface_add_vertex(Vector3.ZERO)
		mesh.surface_add_vertex(Vector3(cos(a0) * radius, sin(a0) * radius, -48.0))
		mesh.surface_add_vertex(Vector3(cos(a1) * radius, sin(a1) * radius, -48.0))
	mesh.surface_end()
	_disc_mesh.mesh = mesh


func _build_stage() -> void:
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES, _stage_material)
	for radius in [360.0, 420.0, 620.0]:
		var steps := 96
		for i in steps:
			var a0 := TAU * float(i) / float(steps)
			var a1 := TAU * float(i + 1) / float(steps)
			mesh.surface_add_vertex(Vector3(cos(a0) * radius, sin(a0) * radius, -30.0))
			mesh.surface_add_vertex(Vector3(cos(a1) * radius, sin(a1) * radius, -30.0))
	# 稀疏斜向刻线，替代原来的八条径向线。
	for angle in [-135.0, -45.0, 45.0, 135.0]:
		var a := deg_to_rad(angle)
		var direction := Vector2(cos(a), sin(a))
		for offset in [-2.0, 2.0]:
			var normal: Vector2 = Vector2(-direction.y, direction.x) * offset
			mesh.surface_add_vertex(Vector3((direction * 520.0 + normal).x, (direction * 520.0 + normal).y, -30.0))
			mesh.surface_add_vertex(Vector3((direction * 590.0 + normal).x, (direction * 590.0 + normal).y, -30.0))
	mesh.surface_end()
	_stage_mesh.mesh = mesh


func _build_bezel_gpu() -> void:
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES, _bezel_material)
	# 四条细凹槽
	for radius in [470.0, 474.0, 478.0, 482.0]:
		for i in 96:
			var a0 := TAU * float(i) / 96.0
			var a1 := TAU * float(i + 1) / 96.0
			mesh.surface_add_vertex(Vector3(cos(a0) * radius, sin(a0) * radius, 0.0))
			mesh.surface_add_vertex(Vector3(cos(a1) * radius, sin(a1) * radius, 0.0))
	# 稀疏刻度：只保留 5 个方向的小三角，模仿菜单里的黄色旗标。
	for angle in [-101.0, -162.0, -37.0, 29.0, 141.0]:
		var a := deg_to_rad(angle)
		var p := Vector2(cos(a), sin(a)) * 455.0
		var outward := Vector2(cos(a), sin(a))
		var side := Vector2(-outward.y, outward.x) * 7.0
		mesh.surface_add_vertex(Vector3(p.x + side.x, p.y + side.y, 0.0))
		mesh.surface_add_vertex(Vector3((p + outward * 13.0).x, (p + outward * 13.0).y, 0.0))
		mesh.surface_add_vertex(Vector3((p + outward * 13.0).x, (p + outward * 13.0).y, 0.0))
		mesh.surface_add_vertex(Vector3(p.x - side.x, p.y - side.y, 0.0))
	mesh.surface_end()
	_bezel_mesh.mesh = mesh


## 环带边缘的 alpha 渐变：UV.y 0→1 横跨带宽，两端各淡出一小段，
## 硬多边形边（尤其是近乎水平的切线处）就不会显出 1–2px 的台阶。
static var _edge_fade_tex: ImageTexture

static func _edge_fade_texture() -> Texture2D:
	if _edge_fade_tex == null:
		# 渐变必须放在 UV.y（横跨带宽）上：UV.x 是沿路径方向，放错会让接缝处整段透明。
		var img := Image.create(1, 8, false, Image.FORMAT_RGBA8)
		var ramp := [0.0, 0.45, 1.0, 1.0, 1.0, 1.0, 0.45, 0.0]
		for y in 8:
			img.set_pixel(0, y, Color(1, 1, 1, float(ramp[y])))
		_edge_fade_tex = ImageTexture.create_from_image(img)
	return _edge_fade_tex


## 一帧只解一次采样字典：位置、断口、单位法线都摊成 Packed 数组，三个环带共用。
static func ring_points(points: Array[Dictionary]) -> Array:
	var count := points.size()
	var ring := PackedVector2Array()
	var gaps := PackedByteArray()
	ring.resize(count)
	gaps.resize(count)
	for i in count:
		var sample: Dictionary = points[i]
		ring[i] = sample.point
		gaps[i] = 1 if bool(sample.get("gap", false)) else 0
	return [ring, gaps]


## 每个点取相邻两条边的平均法线（miter）：段与段之间共用顶点，
## 接缝不会裂开，折角也不会出现锯齿状缺口。返回单位法线。
static func ribbon_normals(ring: PackedVector2Array) -> PackedVector2Array:
	var count := ring.size()
	var normals := PackedVector2Array()
	normals.resize(count)
	for i in count:
		var prev: Vector2 = ring[(i - 1 + count) % count]
		var next: Vector2 = ring[(i + 1) % count]
		var tangent := next - prev
		if tangent.length_squared() < 0.000001:
			tangent = Vector2.RIGHT
		normals[i] = Vector2(-tangent.y, tangent.x).normalized()
	return normals


## 环带顶点：顶点顺序与 ImmediateMesh 版本逐字节一致，每段 6 个顶点（两个三角形），
## 断口处整段跳过。
static func ribbon_vertices(ring: PackedVector2Array, normals: PackedVector2Array,
		gaps: PackedByteArray, width: float) -> PackedVector3Array:
	var half := width * 0.5
	var count := ring.size()
	var vertices := PackedVector3Array()
	vertices.resize(count * 6)
	var used := 0
	for i in count:
		if gaps[i] != 0 or gaps[(i + 1) % count] != 0:
			continue
		var pa: Vector2 = ring[i]
		var pb: Vector2 = ring[(i + 1) % count]
		if (pb - pa).length_squared() < 0.000001:
			continue
		var na: Vector2 = normals[i] * half
		var nb: Vector2 = normals[(i + 1) % count] * half
		var v0 := pa + na
		var v1 := pa - na
		var v2 := pb + nb
		var v3 := pb - nb
		vertices[used] = Vector3(v0.x, v0.y, 0.0)
		vertices[used + 1] = Vector3(v1.x, v1.y, 0.0)
		vertices[used + 2] = Vector3(v2.x, v2.y, 0.0)
		vertices[used + 3] = Vector3(v1.x, v1.y, 0.0)
		vertices[used + 4] = Vector3(v3.x, v3.y, 0.0)
		vertices[used + 5] = Vector3(v2.x, v2.y, 0.0)
		used += 6
	vertices.resize(used)
	return vertices


## UV 与顶点一一对应：UV.y 1 = 内缘（法线朝圆心），0 = 外缘；UV.x 按采样推进。
## 环带着色器靠它画边缘高光。
static func ribbon_uvs(count: int, gaps: PackedByteArray) -> PackedVector2Array:
	var uvs := PackedVector2Array()
	uvs.resize(count * 6)
	var used := 0
	for i in count:
		if gaps[i] != 0 or gaps[(i + 1) % count] != 0:
			continue
		var u0 := float(i) / float(count)
		var u1 := float(i + 1) / float(count)
		uvs[used] = Vector2(u0, 1.0)
		uvs[used + 1] = Vector2(u0, 0.0)
		uvs[used + 2] = Vector2(u1, 1.0)
		uvs[used + 3] = Vector2(u0, 0.0)
		uvs[used + 4] = Vector2(u1, 0.0)
		uvs[used + 5] = Vector2(u1, 1.0)
		used += 6
	uvs.resize(used)
	return uvs


func _update_background(chart: Chart) -> void:
	var path := String(chart.metadata.get("background", ""))
	# 新标签页没有背景时必须清掉上一张图；不能因为缓存键也是空串就直接返回。
	if path.is_empty():
		_last_background_path = ""
		if _background_image.texture != null or _background_image.visible:
			_background_image.texture = null
			_background_image.visible = false
		return
	var resolved := path
	if not path.begins_with("res://") and not path.begins_with("user://") and not path.is_absolute_path():
		if _app != null and not _app.chart_path.is_empty():
			resolved = ChartIO.resolve_path(_app.chart_path, path)
	# 用解析后的绝对路径做缓存键：不同标签页可以有相同的相对文件名。
	if resolved == _last_background_path:
		return
	_last_background_path = resolved
	var texture: Texture2D = null
	if resolved.begins_with("res://"):
		if ResourceLoader.exists(resolved):
			texture = load(resolved) as Texture2D
	else:
		var image := Image.load_from_file(ProjectSettings.globalize_path(resolved) if resolved.begins_with("user://") else resolved)
		if image != null and image.get_width() > 0 and image.get_height() > 0:
			texture = ImageTexture.create_from_image(image)
	_background_image.texture = texture
	_background_image.visible = background_image_visible(texture != null, _has_video())
	_background_image.modulate = Color(1, 1, 1, background_alpha(background_brightness))


## 静图基准不透明度 32%；明暗系数是全局乘数（1.0 = 默认）。
static func background_alpha(brightness: float) -> float:
	return BACKGROUND_ALPHA * maxf(0.0, brightness)


## 有 BGA 时不叠加谱面背景图：两张背景一起画既脏又浪费。
static func background_image_visible(has_texture: bool, has_video: bool) -> bool:
	return has_texture and not has_video


## BGA 的不透明度：谱面自己的 opacity × 全局明暗系数。
static func video_alpha(chart_opacity: float, brightness: float) -> float:
	return clampf(chart_opacity, 0.0, 1.0) * maxf(0.0, brightness)


## 背景明暗（0–1）：曲绘 / BGA / 整张故事板共用一个系数。
func set_background_brightness(value: float) -> void:
	# 设置项封顶 100%；这里再钳一次，防止别处直接赋值绕过上限。
	background_brightness = clampf(value, 0.0, 1.0)
	if _background_image != null:
		_background_image.modulate = Color(1, 1, 1, background_alpha(background_brightness))
	# 故事板当作一个整体压暗：同一个系数乘到全部图层上。
	# 前景/覆盖层画在判定环上面，不能盖黑遮罩（会把环和音符一起压掉），
	# 所以统一用 self_modulate 乘自身像素，环和 HUD 亮度不变。
	var keep := background_brightness
	var tint := Color(keep, keep, keep, 1.0)
	for layer in [_storyboard_bg, _storyboard_add_bg, _storyboard_fg, _storyboard_top, _storyboard_add_fg]:
		if layer != null:
			(layer as CanvasItem).self_modulate = tint
	# self_modulate 不会传给子节点：MultiMesh 子节点单独吃同一个系数。
	for node in _mm_nodes.values():
		if node != null:
			(node as CanvasItem).self_modulate = tint


## 暂停时连 BGA 一起停；恢复后 _update_video 会把播放位置重新对齐。
func set_video_paused(value: bool) -> void:
	video_paused = value
	if _video != null:
		_video.paused = value
	if _media_active and _media != null:
		_media_paused = value
		_media.call("pause" if value else "play")


## 旧 VideoStreamPlayer 路径或新 helper 路径目前是否有视频内容。
func _has_video() -> bool:
	return (_video != null and _video.stream != null) or _media_active


func _video_visible() -> bool:
	return (_video != null and _video.visible) or (_video_helper != null and _video_helper.visible)


## VideoStreamPlayer 4.7 没有 stretch_mode；按视频纹理尺寸给一个 cover 矩形，
## 和曲绘的 STRETCH_KEEP_ASPECT_COVERED 一致，避免 4:3/21:9 把 BGA 拉扁。
func _update_video_aspect() -> void:
	var control: Control = _video_helper if _media_active and _video_helper != null else _video
	if control == null:
		return
	if _video_tex_size.x <= 0.0 or _video_tex_size.y <= 0.0:
		if _media_active or _video == null:
			return
		var texture := _video.get_video_texture()
		if texture == null:
			return
		var queried := texture.get_size()
		if queried.x <= 0.0 or queried.y <= 0.0:
			return
		_video_tex_size = queried
		_video_layout_size = Vector2.ZERO
	if size.x <= 0.0 or size.y <= 0.0:
		return
	if _video_layout_size == size and _video_layout_tex_size == _video_tex_size:
		return
	_video_layout_size = size
	_video_layout_tex_size = _video_tex_size
	control.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	var scale := maxf(size.x / _video_tex_size.x, size.y / _video_tex_size.y)
	var draw_size := _video_tex_size * scale
	control.position = (size - draw_size) * 0.5
	control.size = draw_size


func _resolve_video_path(chart: Chart) -> String:
	var path := chart.video_path
	if path.is_empty():
		return ""
	if not path.begins_with("res://") and not path.begins_with("user://") and not path.is_absolute_path():
		if _app != null and not _app.chart_path.is_empty():
			return ChartIO.resolve_path(_app.chart_path, path)
	return path


## Stops playback, drops the stream/decoder and invalidates any pending async load.
func _stop_video(clear_path: bool) -> void:
	_video_job_token += 1
	_video_loading = false
	_video_tex_size = Vector2.ZERO
	_video_layout_size = Vector2.ZERO
	_video_layout_tex_size = Vector2.ZERO
	_video_last_seek_ms = -1000000
	if _video != null:
		_video.stop()
		_video.stream = null
		_video.visible = false
		_video.paused = false
	if _media != null:
		_media.call("stop")
		_media = null
	_media_active = false
	_media_paused = true
	_media_rate = 1.0
	_media_texture = null
	if _video_helper != null:
		_video_helper.texture = null
		_video_helper.visible = false
	if clear_path:
		_last_video_path = ""
		_video_load_failed = false
		_media_failed_path = ""


func _update_video(chart: Chart, beat: float) -> void:
	var resolved := _resolve_video_path(chart)
	if resolved.is_empty():
		if not _last_video_path.is_empty() or _video_loading or _video_load_failed \
				or _media_active or _media != null or _video_visible() or _has_video():
			_stop_video(true)
			_refresh_background_layering()
		return
	if resolved != _last_video_path:
		_stop_video(false)
		_last_video_path = resolved
		_video_load_failed = false
		_video_loading = true
		_start_video_load(resolved, _video_job_token)
	elif _video != null and _video.stream == null and not _media_active \
			and not _video_loading and not _video_load_failed:
		_stop_video(false)
		_video_loading = true
		_start_video_load(resolved, _video_job_token)
	_poll_video_helper()
	_refresh_background_layering()
	if _media_active:
		_update_video_helper_playback(chart, beat)
		return
	if _video == null or _video.stream == null:
		return
	_video.modulate = Color(1, 1, 1, video_alpha(chart.video_opacity, background_brightness))
	_update_video_aspect()
	# 纹理 changed 回调已断开，主线程自己刷新视频矩形；内容仍由同一 RID 更新。
	_video.queue_redraw()
	if not is_equal_approx(_video.speed_scale, playback_rate):
		_video.speed_scale = maxf(0.1, playback_rate)
	if video_paused:
		_video.paused = true
		return
	var ms := chart.timing.beat_to_chart_ms(beat) - chart.offset_ms + chart.video_offset_ms
	var seconds := maxf(0.0, ms / 1000.0)
	if not playing:
		if not _video.is_playing():
			_video.play()
		_video.paused = true
		if absf(_video.stream_position - seconds) > 0.05:
			_video.stream_position = seconds
			_video_last_seek_ms = Time.get_ticks_msec()
	elif _video.paused:
		_video.paused = false
		_video.stream_position = seconds
		_video_last_seek_ms = Time.get_ticks_msec()
	elif absf(_video.stream_position - seconds) > 0.20 \
			and Time.get_ticks_msec() - _video_last_seek_ms >= VIDEO_SEEK_COOLDOWN_MS:
		_video.stream_position = seconds
		_video_last_seek_ms = Time.get_ticks_msec()


## Feeds frames from the tamaki_media helper ring into _video_helper. On helper
## failure it marks the path so the next load falls back to gdffmpeg/transcode.
func _poll_video_helper() -> void:
	if not _media_active or _media == null:
		return
	var alive: bool = _media.call("is_alive")
	if not alive or bool(_media.call("has_error")):
		var failed_path := _last_video_path
		_stop_video(false)
		_media_failed_path = failed_path
		_video_load_failed = false
		_video_loading = true
		if not failed_path.is_empty() and not _suspended:
			_start_video_load(failed_path, _video_job_token)
		return
	var img: Image = _media.call("poll_frame")
	if img != null and img.get_width() > 0 and img.get_height() > 0:
		if _video_helper == null:
			return
		var frame_size := Vector2(float(img.get_width()), float(img.get_height()))
		if _media_texture == null or _media_texture.get_size() != frame_size:
			_media_texture = ImageTexture.create_from_image(img)
			_video_helper.texture = _media_texture
			_video_tex_size = frame_size
			_video_layout_size = Vector2.ZERO
			_video_layout_tex_size = Vector2.ZERO
		else:
			_media_texture.update(img)
		_video_helper.visible = true


func _update_video_helper_playback(chart: Chart, beat: float) -> void:
	if _media == null or _video_helper == null:
		return
	_video_helper.modulate = Color(1, 1, 1, video_alpha(chart.video_opacity, background_brightness))
	_update_video_aspect()
	var want_rate := maxf(0.1, playback_rate)
	if not is_equal_approx(_media_rate, want_rate):
		_media_rate = want_rate
		_media.call("set_rate", want_rate)
	if video_paused:
		if not _media_paused:
			_media_paused = true
			_media.call("pause")
		return
	var ms := chart.timing.beat_to_chart_ms(beat) - chart.offset_ms + chart.video_offset_ms
	var seconds := maxf(0.0, ms / 1000.0)
	var pos := float(int(_media.call("get_position_ms"))) / 1000.0
	if not playing:
		if not _media_paused:
			_media_paused = true
			_media.call("pause")
			pos = float(int(_media.call("get_position_ms"))) / 1000.0
		if absf(pos - seconds) > 0.05:
			_media.call("seek_ms", int(round(seconds * 1000.0)))
			_video_last_seek_ms = Time.get_ticks_msec()
	elif _media_paused:
		_media_paused = false
		_media.call("play")
		_media.call("seek_ms", int(round(seconds * 1000.0)))
		_video_last_seek_ms = Time.get_ticks_msec()
	elif absf(pos - seconds) > 0.20 \
			and Time.get_ticks_msec() - _video_last_seek_ms >= VIDEO_SEEK_COOLDOWN_MS:
		_media.call("seek_ms", int(round(seconds * 1000.0)))
		_video_last_seek_ms = Time.get_ticks_msec()


## 有 BGA 时不叠加谱面背景图：两张背景一起画既脏又浪费。
func _refresh_background_layering() -> void:
	# 有 storyboard 时舞台底层（渐变星空）也要关：osu 里故事板背后就是纯黑，
	# 否则开场几秒会看到一块灰亮的渐变底色，像「亮屏」。
	var sb_active := show_storyboard and _storyboard != null
	if _bg != null:
		# 不能直接隐藏：底下的面板是浅色的，会露出白色。改成把渐变底色压成纯黑。
		_bg.visible = true
		_bg.modulate = Color(0.0, 0.0, 0.0, 1.0) if sb_active else Color.WHITE
	# 和 lazer 的 Storyboard.ReplacesBackground 一致：storyboard 的 Background 层里有谱面背景图时，
	# 静态背景层要关掉——否则故事板想做的「黑屏 / 淡入」永远被一张不漏的底图垫住。
	if _background_image != null:
		# 谱面背景图始终垫在故事板下面（stable 行为）：即使 storyboard 的 Background
		# 层引用了同一张图也不能隐藏，否则那张图淡入前或被设为透明时整屏会黑。
		_background_image.visible = background_image_visible(_background_image.texture != null,
			_has_video())


## 优先直接解码（gdffmpeg）：mp4 / webm 等不再转码；解码库缺失才退回转码缓存。
func _start_video_load(resolved: String, token: int) -> void:
	if token != _video_job_token or _suspended:
		return
	if resolved != _media_failed_path and _attach_video_helper(resolved, token):
		return
	var direct := ChartIO.video_stream_from_path(resolved)
	if direct != null:
		_attach_video(direct, token)
		return
	if MediaIO.is_native_video(resolved):
		_video_loading = false
		_video_load_failed = true
		notice.emit("视频无法解码：%s" % resolved.get_file(), "warning")
		return
	if FileAccess.file_exists(MediaIO.video_cache_path(resolved)):
		_attach_video(ChartIO.video_stream_from_path(MediaIO.video_cache_path(resolved)), token)
		return
	var tree := get_tree()
	if tree == null:
		_video_loading = false
		return
	notice.emit("没有直接解码库，后台转码中（不阻塞编辑）：%s" % resolved.get_file(), "info")
	var result := await MediaIO.prepare_video_async(resolved, tree)
	if token != _video_job_token or not is_inside_tree() or _suspended:
		return
	if result.is_empty():
		_video_loading = false
		_video_load_failed = true
		notice.emit("视频不可用：%s" % MediaIO.last_error, "warning")
		return
	_attach_video(ChartIO.video_stream_from_path(result), token)


## 第一阶段原生媒体 helper；打开失败/扩展缺失时返回 false 走原 gdffmpeg 路径。
func _attach_video_helper(resolved: String, token: int) -> bool:
	if not MediaIO.media_helper_available():
		return false
	var media: Object = ClassDB.instantiate("TamakiMedia")
	if media == null:
		return false
	var helper_path := resolved
	if helper_path.begins_with("user://") or helper_path.begins_with("res://"):
		helper_path = ProjectSettings.globalize_path(helper_path)
	var ok: bool = media.call("open", helper_path, false)
	if not ok:
		var err := String(media.call("get_error"))
		media.call("stop")
		_media_failed_path = resolved
		if not err.is_empty():
			print_verbose("tamaki_media fallback %s: %s" % [resolved.get_file(), err])
		return false
	if token != _video_job_token or _suspended:
		media.call("stop")
		return true
	_media = media
	_media_active = true
	_media_failed_path = ""
	_media_texture = null
	_media_paused = true
	_media_rate = maxf(0.1, playback_rate)
	media.call("set_rate", _media_rate)
	media.call("pause")
	_video_loading = false
	_video_tex_size = Vector2(float(int(media.call("get_width"))), float(int(media.call("get_height"))))
	_video_layout_size = Vector2.ZERO
	_video_layout_tex_size = Vector2.ZERO
	if _video != null:
		_video.stop()
		_video.stream = null
		_video.visible = false
		_video.paused = false
	if _video_helper != null:
		_video_helper.texture = null
		_video_helper.visible = true
	_refresh_background_layering()
	return true


## Godot 4.7 的 VideoStreamPlayer 会监听纹理 changed；FFmpeg 插件的 Texture2DRD
## 在渲染线程换 RID 时触发这个信号，queue_redraw/update_minimum_size 就会从错误线程调用。
## 我们自己每帧在主线程 queue_redraw，断掉该回调，视频内容仍按同一 RID 原地更新。
func _detach_video_texture_signal() -> void:
	if _video == null:
		return
	var texture := _video.get_video_texture()
	if texture == null:
		return
	for connection in texture.changed.get_connections():
		var callback: Callable = connection.get("callable", Callable())
		if callback.is_valid() and callback.get_object() == _video:
			texture.changed.disconnect(callback)


func _attach_video(stream: VideoStream, token: int = -1) -> void:
	if token >= 0 and token != _video_job_token:
		return
	_video_loading = false
	if _suspended or _video == null:
		return
	if stream == null:
		_video_load_failed = true
		_video.visible = false
		notice.emit("视频无法解码；保留路径，不影响编辑。", "warning")
		return
	_video_tex_size = Vector2.ZERO
	_video_layout_size = Vector2.ZERO
	_video_layout_tex_size = Vector2.ZERO
	if _video_helper != null:
		_video_helper.visible = false
		_video_helper.texture = null
	_media_texture = null
	_video.stream = stream
	_detach_video_texture_signal()
	_video.visible = true
	_video.play()
	_video.paused = true
	_refresh_background_layering()


## 每次进试玩都从干净的轨迹开始（上一局的擦除不能留到下局）。
func reset_path_cuts() -> void:
	path_cuts.clear()
	path_sector_cuts.clear()
	path_cut_versions.clear()
	_path_head_state.clear()
	_path_strokes.clear()
	clear_note_states()
	# 上一局的判定文字、命中闪光和连击断连动画也会跟着重试活过来：一起清掉。
	_pulses.clear()
	_track_hits.clear()
	_track_press_flashes.clear()
	_track_sparks.clear()
	_track_spark_carry = 0.0
	# 暂停页的「重新开始」会带着 BGA 的暂停状态：新一局要解除，否则视频永远停住。
	set_video_paused(false)
	_hud_combo_prev = 0
	_hud_combo_pop_at = -100000
	_hud_combo_break_at = -100000
	_hud_combo_broken = 0


## 星头判定结果：决定圆和下落星星什么时候开始淡出。
func set_path_head_state(note_id: int, hit: bool, beat: float) -> void:
	_path_head_state[note_id] = {"hit": hit, "beat": beat}
	if _overlay != null:
		_redraw_all()


## 试玩判定结果："hit" / "miss" 让音符当帧退场；"holding" 让 hold 收起头部。
## beat 只给 hold 的 MISS 用：整条从这一刻起淡出。
func set_note_state(note_id: int, state: String, beat: float = NAN) -> void:
	note_states[note_id] = state
	if not is_nan(beat):
		note_state_beats[note_id] = beat
	elif state == "miss":
		# 漏判时 playtest 不一定带拍号：用判定的这一帧作为飞出起点。
		note_state_beats[note_id] = get_time_beat()
	if _overlay != null:
		_redraw_all()


func note_state(note_id: int) -> String:
	return String(note_states.get(note_id, ""))


static func note_is_retired(state: String) -> bool:
	return state == "hit" or state == "miss"


func clear_note_states() -> void:
	_note_pops.clear()
	if note_states.is_empty():
		if _overlay != null:
			_redraw_all()
		return
	note_states.clear()
	note_state_beats.clear()
	if _overlay != null:
		_redraw_all()


func _on_chart_changed() -> void:
	warm_path_index()
	_invalidate_note_static()
	_sorted_notes_chart = null
	path_cuts.clear()
	path_sector_cuts.clear()
	_path_sector_cache.clear()
	_path_head_state.clear()
	note_states.clear()
	note_state_beats.clear()
	path_cut_versions.clear()
	_invalidate_path_index()
	_boundary_frame_cache = null
	_boundary_frame_ring_version = -1
	_path_local_cache.clear()
	_max_design_radius = -1.0
	_avg_radius_key = ""
	_mesh_dirty = true
	video_paused = false
	_last_fit_key = ""
	_last_mesh_key = ""
	_force_3d_frame = true
	queue_redraw()


func _on_chart_live_changed() -> void:
	var moved: Array = [] if _app == null else _app.live_moved_notes
	var full: bool = _app == null or _app.live_change_full or moved.is_empty()
	var path_moved := full
	for note in moved:
		if note is Note and note.type == "path":
			path_moved = true
			break
	# 只有被拖的那几颗变了：排序缓存按新拍就地换位，1 万音符的整表重排留在松手后。
	if not full and _apply_live_moved_notes(moved):
		_sorted_notes_stamp = get_chart()._note_stamp()
	if full:
		_invalidate_note_static()
	else:
		for note in moved:
			if note is Note:
				_note_static_cache.erase(note)
	if path_moved:
		_invalidate_note_static()
		path_cuts.clear()
		path_sector_cuts.clear()
		_path_sector_cache.clear()
		_path_head_state.clear()
		path_cut_versions.clear()
		_invalidate_path_index()
		_boundary_frame_cache = null
		_path_local_cache.clear()
	# Note/region drags only change the overlay. Boundary dragging marks the
	# mesh dirty in _update_drag(), where the actual geometry is edited.
	if _mesh_dirty:
		_max_design_radius = -1.0
		_last_fit_key = ""
		_avg_radius_key = ""
		_force_3d_frame = true
	if _overlay != null:
		_redraw_all()


## 只动形状/镜头：音符缓存（排序、Path 切割）全部保留，只更新环几何。
func _on_ring_live_changed() -> void:
	_boundary_frame_cache = null
	_boundary_frame_ring_version = -1
	_max_design_radius = -1.0
	_last_fit_key = ""
	_avg_radius_key = ""
	_force_3d_frame = true
	if _overlay != null:
		_redraw_all()


## 环编辑一次提交（改形状/镜头/指令）：只重建环几何，音符缓存全部保留。
func _on_ring_changed() -> void:
	_on_ring_live_changed()
	_mesh_dirty = true
	_force_3d_frame = true
	queue_redraw()


func _on_selection_changed() -> void:
	_redraw_all()


func _on_playhead_changed(_beat: float) -> void:
	pass


func _on_tool_changed(_tool: String) -> void:
	_redraw_all()


func _on_resized() -> void:
	_last_fit_key = ""
	_local_mouse = get_local_mouse_position()
	_local_mouse_valid = true
	_avg_radius_key = ""
	_video_layout_size = Vector2.ZERO
	_video_layout_tex_size = Vector2.ZERO
	_render_mode = -1
	_force_3d_frame = true
	if _subviewport != null:
		_subviewport.size = Vector2i(maxi(1, int(size.x)), maxi(1, int(size.y)))
	var chart := get_chart()
	if chart != null:
		var view := current_view()
		_update_camera_fit(chart, float(view.get("zoom", 1.0)), float(view.get("ellipse", 1.0)),
			float(view.get("dolly", 1.0)))


func _on_mouse_entered() -> void:
	mouse_inside = true
	_local_mouse = get_local_mouse_position()
	_local_mouse_valid = true
	if not playtest_mode:
		Input.set_mouse_mode(Input.MOUSE_MODE_HIDDEN)
	_update_cursor()
	_cursor_layer.queue_redraw()


func _on_mouse_exited() -> void:
	mouse_inside = false
	if not playtest_mode:
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_cursor_layer.queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouse:
		_local_mouse = event.position
		_local_mouse_valid = true
	if ring_edit_mode and event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			ring_zoom.emit(0.02)
			accept_event()
			return
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			ring_zoom.emit(-0.02)
			accept_event()
			return
	if event is InputEventMouseMotion:
		mouse_screen = event.position
		if _time_drag != 0:
			var path_note := _selected_path_note()
			if path_note != null:
				_time_ruler_drag(path_note, event.position, event.alt_pressed)
			accept_event()
			return
		if _text_drag != null:
			_drag_text(event.position)
			accept_event()
			return
		if _ring_rotating:
			ring_rotate.emit((event.position.x - _ring_rot_last) * 0.4)
			_ring_rot_last = event.position.x
			accept_event()
			return
		if playtest_mode:
			_cursor_layer.queue_redraw()
			accept_event()
			return
		if interactive and not playtest_mode:
			if _drag_note != null:
				_update_note_angle_drag(event.position)
			elif _drag_vertex >= 0:
				_update_drag(event.position)
			elif _drag_visual >= 0:
				_update_visual_drag(event.position)
			elif _drawing_red:
				_update_cursor()
				_update_red_drag(event.position)
			elif _drawing_path:
				_append_path_point(event.position)
		# 光标吸附（nearest_u，48 次采样）每帧由 _process 统一算一次；
		# 1000Hz 鼠标别按事件算，拖红区仍需即时 cursor_u（已在上面分支算过）。
		_cursor_layer.queue_redraw()
		if _drag_vertex >= 0 or _drag_visual >= 0 or _drag_note != null or _drawing_red:
			_redraw_all()
		accept_event()
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		mouse_screen = event.position
		if event.pressed:
			_on_left_press(event)
		else:
			_on_left_release(event)
		accept_event()


func _on_left_press(event: InputEventMouseButton) -> void:
	_update_cursor()
	if not interactive or playtest_mode:
		return
	if _app == null:
		return
	if _app.tool == "select":
		var ruler_note := _selected_path_note()
		if ruler_note != null:
			var ruler_hit := _time_ruler_hit(event.position, ruler_note)
			if ruler_hit != 0:
				_time_drag = ruler_hit
				_time_drag_range = time_ruler_range(ruler_note)
				_app.begin_edit()
				return
	if ring_edit_mode:
		var text_hit := _text_command_at(event.position)
		if text_hit != null:
			selected_command = text_hit
			command_selected.emit(text_hit)
			_text_drag = text_hit
			_text_drag_offset = event.position - _text_center(text_hit)
			_app.begin_edit()
			accept_event()
			return
		var vertex_pick := _pick_vertex(event.position)
		if vertex_pick >= 0:
			_drag_vertex = vertex_pick
			_app.select_segment(vertex_pick)
			_app.begin_edit()
			return
		if _pick_note(event.position) < 0:
			_ring_rotating = true
			_ring_rot_last = event.position.x
			_app.begin_edit()
			accept_event()
			return
	if _app.boundary_mode:
		if event.double_click:
			_split_segment()
			return
		var vertex := _pick_vertex(event.position)
		if vertex >= 0:
			_drag_vertex = vertex
			_app.select_segment(vertex)
			_app.begin_edit()
			return
		var segment_index := _nearest_segment_index(event.position)
		if segment_index >= 0:
			_app.select_segment(segment_index)
			return
	if _app.tool == "limit":
		if not cursor_valid:
			return
		var chart := get_chart()
		if chart == null:
			return
		var start_beat: float = _app.snap_beat(get_time_beat())
		var region := Region.new(chart.next_region_id(), start_beat, start_beat + 1.0)
		region.angle = cursor_u * 360.0
		region.width = 30.0
		_app.begin_edit()
		chart.regions.append(region)
		_app.select_region(region.id)
		_red_region = region
		_red_start_u = cursor_u
		_red_start_beat = start_beat
		_red_start_mouse = event.position
		_drawing_red = true
		return
	if _app.tool == "select":
		var visual := _pick_visual_node(event.position)
		if visual >= 0:
			_drag_visual = visual
			_drag_visual_note = _app.get_selected_note()
			_drag_visual_start = event.position
			if _drag_visual_note.type == "path":
				var trace_count: int = _drag_visual_note.trace_pts.size()
				if visual < trace_count:
					var point: Dictionary = _drag_visual_note.trace_pts[visual]
					_drag_visual_db = float(point.get("db", 0.0))
				else:
					var design: Dictionary = _drag_visual_note.visual_pts[visual - trace_count]
					_drag_visual_db = float(design.get("db", 0.0))
					_drag_visual_da = float(design.get("da", 0.0))
			else:
				var point: Dictionary = _drag_visual_note.visual_pts[visual]
				_drag_visual_db = float(point.get("db", 0.0))
				_drag_visual_da = float(point.get("da", 0.0))
			_app.begin_edit()
			return
	if _app.tool == "path":
		if cursor_valid:
			_drawing_path = true
			_path_head_angle = fposmod(cursor_u * 360.0, 360.0)
			_path_points.clear()
			_path_points.append(event.position)
		return
	if _app.tool in ["tap", "hold", "path", "anchor", "bell"]:
		if cursor_valid:
			_create_note(_app.tool)
		return
	if _app.tool == "select":
		var note_id := _pick_note(event.position)
		if note_id >= 0:
			_app.select_note(note_id)
			var note: Note = _app.get_selected_note()
			var cursor_deg := screen_angle_deg(event.position)
			if note != null and not note.lock and not is_nan(cursor_deg):
				_drag_note = note
				if _app != null:
					_app.note_drag_active = true
				_drag_note_angle = note.angle
				_drag_note_tail = note.tail_angle
				_drag_note_cursor = cursor_deg
				_drag_group.clear()
				_drag_group_starts.clear()
				if note.type == "anchor":
					for item in _app.with_anchor_partners([note]):
						_drag_group.append(item)
						_drag_group_starts.append(item.angle)
				_app.begin_edit()


func _on_left_release(_event: InputEventMouseButton) -> void:
	if _time_drag != 0:
		_time_drag = 0
		if _app != null:
			_app.finish_edit()
	if _text_drag != null:
		_text_drag = null
		if _app != null:
			_app.finish_edit()
	if _ring_rotating:
		_ring_rotating = false
		if _app != null:
			_app.finish_edit()
	if _drag_visual >= 0:
		_drag_visual = -1
		_drag_visual_note = null
		if _app != null:
			_app.finish_edit()
	if _drag_note != null:
		_snap_drag_note_group()
		_drag_note = null
		if _app != null:
			_app.note_drag_active = false
		_drag_group.clear()
		_drag_group_starts.clear()
		if _app != null:
			_app.finish_edit()
	if _drag_vertex >= 0:
		_drag_vertex = -1
		if _app != null:
			_app.finish_edit()
		_warn_if_invalid()
	if _drawing_red:
		_drawing_red = false
		_red_region = null
		if _app != null:
			_app.finish_edit()
	if _drawing_path:
		_drawing_path = false
		_create_path()


func _update_drag(screen_position: Vector2) -> void:
	if _drag_vertex < 0:
		return
	var shape := _active_shape()
	if shape == null:
		return
	var design := _screen_to_ring_plane(screen_position)
	if not design.is_finite():
		return
	shape.set_vertex(_drag_vertex, design)
	_app.touch_ring_chart()
	_mesh_dirty = true


func _update_visual_drag(screen_position: Vector2) -> void:
	if _drag_visual_note == null or _drag_visual < 0:
		return
	var design := _screen_to_ring_plane(screen_position)
	if not design.is_finite():
		return
	if _drag_visual_note.type == "path":
		var trace_count: int = _drag_visual_note.trace_pts.size()
		if _drag_visual >= trace_count:
			var design_index := _drag_visual - trace_count
			if design_index >= _drag_visual_note.visual_pts.size():
				return
			var marker: Dictionary = _drag_visual_note.visual_pts[design_index]
			var duration := _drag_visual_note.duration()
			marker["db"] = clampf(_drag_visual_db + (screen_position.y - _drag_visual_start.y) / 36.0, 0.001, maxf(0.001, duration - 0.001))
			marker["da"] = JudgeMath.angle_delta(_drag_visual_note.angle, rad_to_deg(atan2(design.y, design.x)))
			_app.touch_chart()
			return
		if _drag_visual >= _drag_visual_note.trace_pts.size():
			return
		var local := _design_to_path_local(design)
		var last_index: int = _drag_visual_note.trace_pts.size() - 1
		if not _drag_visual_note.path_controls_set:
			# 手绘 Path：只挪抓住的那一个点，别把整条手绘形状重建成二次曲线。
			var point: Dictionary = _drag_visual_note.trace_pts[_drag_visual]
			point["x"] = local.x
			point["y"] = local.y
			if _drag_visual == 0:
				_drag_visual_note.angle = fposmod(rad_to_deg(atan2(local.y, local.x)), 360.0)
			elif _drag_visual == last_index:
				_drag_visual_note.tail_angle = fposmod(rad_to_deg(atan2(local.y, local.x)), 360.0)
		elif _drag_visual == last_index:
			# 尾巴手柄：径向拖 = 离心，切向拖 = 尾角。
			_drag_visual_note.tail_angle = fposmod(rad_to_deg(atan2(local.y, local.x)), 360.0)
			_drag_visual_note.set_path_centrifuge(clampf(local.length(), 0.0, 1.0))
		elif _drag_visual == 0:
			_drag_visual_note.angle = fposmod(rad_to_deg(atan2(local.y, local.x)), 360.0)
		else:
			# 轨迹中点：沿弦法向拖 = 轴长，走 setter 才不会和检查器打架。
			var tail := Vector2(cos(deg_to_rad(_drag_visual_note.tail_angle)),
				sin(deg_to_rad(_drag_visual_note.tail_angle))) * _drag_visual_note.path_centrifuge
			_drag_visual_note.set_path_axis(path_axis_from_drag(
				_drag_visual_note.path_head_point(), tail, local))
		_app.touch_chart()
		return
	if _drag_visual >= _drag_visual_note.visual_pts.size():
		return
	var point: Dictionary = _drag_visual_note.visual_pts[_drag_visual]
	var duration := _drag_visual_note.duration()
	point["db"] = clampf(_drag_visual_db + (screen_position.y - _drag_visual_start.y) / 36.0, 0.001, maxf(0.001, duration - 0.001))
	var angle := rad_to_deg(atan2(design.y, design.x))
	point["da"] = JudgeMath.angle_delta(_drag_visual_note.angle, angle)
	_app.touch_chart()


## 环上拖动音符：按光标绕环心转过的角度整体旋转，跨 0°/360° 也连续。
static func dragged_angle(start_angle: float, start_cursor_deg: float, cursor_deg: float) -> float:
	return fposmod(start_angle + JudgeMath.angle_delta(start_cursor_deg, cursor_deg), 360.0)


## 轨迹中点沿起终弦法向拖多远 → path_axis。与 derive_path_controls() 的
## 反解同一个量纲：1.0 = 弦长，正负决定弯向哪一侧。
static func path_axis_from_drag(head: Vector2, tail: Vector2, local: Vector2) -> float:
	var chord := tail - head
	var length := chord.length()
	if length <= 0.0001:
		return 0.0
	var normal := Vector2(-chord.y, chord.x) / length
	return clampf((local - (head + tail) * 0.5).dot(normal) / length, -2.0, 2.0)


func _update_note_angle_drag(screen: Vector2) -> void:
	if _drag_note == null:
		return
	var cursor_deg := screen_angle_deg(screen)
	if is_nan(cursor_deg):
		return
	var angle := dragged_angle(_drag_note_angle, _drag_note_cursor, cursor_deg)
	if _drag_group.size() > 1:
		# 整对 Anchor 一起转，夹角保持不变。
		var delta := JudgeMath.angle_delta(_drag_note_angle, angle)
		for i in _drag_group.size():
			_drag_group[i].angle = fposmod(_drag_group_starts[i] + delta, 360.0)
	else:
		_drag_note.angle = angle
		if _drag_note.type == "path":
			_drag_note.tail_angle = fposmod(_drag_note_tail + JudgeMath.angle_delta(_drag_note_angle, angle), 360.0)
	_app.touch_chart()
	queue_redraw()
	if _overlay != null:
		_redraw_all()


## 环预览松手回吸：Anchor 整对旋转（组长吸竖线、伙伴跟转），其他音符不吸。
func _snap_drag_note_group() -> void:
	if _app == null or _drag_group.size() < 2 or _drag_note == null:
		return
	# 只是点了一下没拖动：不动它。
	if absf(JudgeMath.angle_delta(_drag_note_angle, _drag_note.angle)) <= 0.001:
		return
	var leader: Note = _drag_group[0]
	for note in _drag_group:
		if note.lock:
			return
		if note.id < leader.id:
			leader = note
	var delta: float = _app.snap_rail_u(fposmod(leader.angle, 360.0) / 360.0) * 360.0 - leader.angle
	if absf(delta) <= 0.001:
		return
	for note in _drag_group:
		note.angle = fposmod(note.angle + delta, 360.0)
	_app.touch_chart()


func _design_to_path_local(design: Vector2) -> Vector2:
	var chart := get_chart()
	if chart == null or design.length() <= 0.001:
		return Vector2(0.7, 0.0)
	var angle := fposmod(rad_to_deg(atan2(design.y, design.x)), 360.0)
	var data := _boundary_point(chart, angle / 360.0, get_time_beat())
	if bool(data.get("gap", false)):
		return Vector2(INF, INF)
	var ring_radius := maxf(0.001, (data.point as Vector2).length())
	return design / ring_radius


func _update_red_drag(screen_position: Vector2) -> void:
	if _red_region == null:
		return
	var delta := (cursor_u - _red_start_u) * 360.0
	if absf(delta) < 8.0:
		delta = 30.0 if delta >= 0.0 else -30.0
	_red_region.angle = fposmod(_red_start_u * 360.0 + delta * 0.5, 360.0)
	_red_region.width = clampf(absf(delta), 10.0, 359.0)
	var beat := _red_start_beat + (screen_position.y - _red_start_mouse.y) / 40.0
	_red_region.start_beat = minf(_red_start_beat, beat)
	_red_region.end_beat = maxf(_red_start_beat + 0.25, minf(beat, _red_start_beat + 4.0))
	_app.touch_chart()


## 绘制中只记屏幕点：不做投影、不做平滑，笔迹就是鼠标走过的原始轨迹。
func _append_path_point(screen: Vector2) -> void:
	if _path_points.is_empty() or _path_points[-1].distance_to(screen) > 3.0:
		_path_points.append(screen)


## 把绘制中记下的屏幕轨迹投影到环平面，再交给定型管线。
func _project_path_points() -> Array[Vector2]:
	var points: Array[Vector2] = []
	for screen in _path_points:
		var design := _screen_to_ring_plane(screen)
		if not design.is_finite():
			continue
		var local := _design_to_path_local(design)
		if not local.is_finite():
			continue
		points.append(local.normalized() * clampf(local.length(), 0.06, 0.985))
	if points.size() >= 2:
		# 头必须与判定角度一致，投影误差不能留在这里。
		points[0] = Vector2(cos(deg_to_rad(_path_head_angle)), sin(deg_to_rad(_path_head_angle)))
	return points


## 松手定型：RDP 去抖动 → 拐角切段 → 段内 Chaikin → 等弧长重采样。
## 头尾点原样保留（它们决定 angle / tail_angle / centrifuge）。
static func finalize_path_points(points: Array[Vector2]) -> Array[Vector2]:
	if points.size() < 3:
		return points.duplicate()
	var kept := _rdp_path(points, PATH_SMOOTH_RDP)
	if kept.size() < 3:
		return kept
	var cuts := _path_corners(kept, PATH_SMOOTH_CORNER_DEG)
	var out: Array[Vector2] = []
	var start := 0
	for cut in cuts:
		var piece: Array[Vector2] = kept.slice(start, cut + 1)
		var smoothed: Array[Vector2] = SentakkiSlide._chaikin(piece, 1)
		if out.is_empty():
			out.append_array(smoothed)
		else:
			out.append_array(smoothed.slice(1))
		start = cut
	var resampled := resample_path_points(out, PATH_SMOOTH_STEP, PATH_SMOOTH_MAX_POINTS)
	# 平滑后再夹半径：反过来 Chaikin 会把贴边的曲线拉进/顶出环面。
	var head := resampled[0]
	var tail := resampled[-1]
	for i in resampled.size():
		var r := clampf(resampled[i].length(), 0.06, 0.985)
		resampled[i] = resampled[i].normalized() * r
	resampled[0] = head
	resampled[-1] = tail
	return resampled


## 保留端点的 RDP。用显式栈，手画很长时也不会把调用栈压爆。
static func _rdp_path(points: Array[Vector2], epsilon: float) -> Array[Vector2]:
	if points.size() < 3:
		return points.duplicate()
	var keep := PackedByteArray()
	keep.resize(points.size())
	keep.fill(0)
	keep[0] = 1
	keep[points.size() - 1] = 1
	var stack: Array[Vector2i] = [Vector2i(0, points.size() - 1)]
	while not stack.is_empty():
		var span: Vector2i = stack.pop_back()
		var farthest := -1
		var farthest_distance := epsilon
		var a := points[span.x]
		var b := points[span.y]
		for i in range(span.x + 1, span.y):
			var distance := _point_segment_distance(points[i], a, b)
			if distance > farthest_distance:
				farthest_distance = distance
				farthest = i
		if farthest >= 0:
			keep[farthest] = 1
			stack.append(Vector2i(span.x, farthest))
			stack.append(Vector2i(farthest, span.y))
	var result: Array[Vector2] = []
	for i in points.size():
		if keep[i] == 1:
			result.append(points[i])
	return result


static func _point_segment_distance(point: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var length_squared := ab.length_squared()
	if length_squared <= 0.0000001:
		return point.distance_to(a)
	var t := clampf((point - a).dot(ab) / length_squared, 0.0, 1.0)
	return point.distance_to(a + ab * t)


## 转折超过这个角度就算拐角：拐角点钉死，不跨角平滑（maimai 的 V 形要留住）。
static func _path_corners(points: Array[Vector2], corner_deg: float) -> Array[int]:
	var result: Array[int] = []
	var limit := cos(deg_to_rad(corner_deg))
	for i in range(1, points.size() - 1):
		var a := (points[i] - points[i - 1]).normalized()
		var b := (points[i + 1] - points[i]).normalized()
		if a.dot(b) < limit:
			result.append(i)
	result.append(points.size() - 1)
	return result


## 等弧长重采样：trace_local_at 是线性扫描，点数必须封顶。
static func resample_path_points(points: Array[Vector2], step: float, max_points: int) -> Array[Vector2]:
	if points.size() < 2:
		return points.duplicate()
	var total := 0.0
	for i in range(1, points.size()):
		total += points[i].distance_to(points[i - 1])
	if total <= 0.0001:
		return points.duplicate()
	var count := clampi(int(ceil(total / maxf(0.0001, step))) + 1, 2, max_points)
	var result: Array[Vector2] = []
	var step_length := total / float(count - 1)
	var walked := 0.0
	var index := 1
	for k in count:
		var target := step_length * float(k)
		while index < points.size() and walked + points[index].distance_to(points[index - 1]) < target:
			walked += points[index].distance_to(points[index - 1])
			index += 1
		if index >= points.size():
			result.append(points[-1])
			continue
		var segment := points[index].distance_to(points[index - 1])
		var q := 0.0 if segment <= 0.000001 else (target - walked) / segment
		result.append(points[index - 1].lerp(points[index], clampf(q, 0.0, 1.0)))
	return result


func _create_path() -> void:
	if _app == null:
		_path_points.clear()
		return
	var chart := get_chart()
	if chart == null or _path_points.is_empty():
		_path_points.clear()
		return
	var projected := _project_path_points()
	if projected.size() < 2:
		var angle := deg_to_rad(_path_head_angle + 60.0)
		projected = [
			Vector2(cos(deg_to_rad(_path_head_angle)), sin(deg_to_rad(_path_head_angle))),
			Vector2(cos(angle), sin(angle)) * 0.70,
		]
	var points := finalize_path_points(projected)
	var start: float = _app.snap_beat(get_time_beat())
	var note := Note.new("path", start, _path_head_angle, 62.0)
	note.id = chart.next_note_id()
	note.tail_width = 45.0
	note.tolerance = 0.24
	note.samples_per_beat = 4.0
	note.space = "plane"
	note.path_custom_shape = true
	note.tail_angle = fposmod(rad_to_deg(atan2(points[-1].y, points[-1].x)), 360.0)
	# db 按弧长分配：按索引均分会让画得慢的一段滑得更快，判定手感跟着变。
	var total_length := 0.0
	for i in range(1, points.size()):
		total_length += points[i].distance_to(points[i - 1])
	# 时长按绘制总长定：环半径归一后 × 1.5 拍，限 0.5–8 拍，对齐 1/16。
	note.end_beat = start + snappedf(clampf(total_length * 1.5, 0.5, 8.0), 0.0625)
	var walked := 0.0
	for i in points.size():
		var point := points[i]
		note.trace_pts.append({
			"x": point.x,
			"y": point.y,
			"db": note.duration() * walked / maxf(total_length, 0.0001),
		})
		if i < points.size() - 1:
			walked += points[i + 1].distance_to(points[i])
	_app.begin_edit()
	chart.notes.append(note)
	_app.finish_edit()
	_app.select_note(note.id)
	_path_points.clear()


func _create_note(type: String) -> void:
	if _app == null or not cursor_valid:
		return
	var chart := get_chart()
	if chart == null:
		return
	var beat: float = _app.snap_grid_beat(get_time_beat())
	var angle := fposmod(_app.snap_rail_u(cursor_u) * 360.0, 360.0)
	var added: Array[Note] = []
	if type == "anchor":
		# Anchor 是双押配置：一次放两颗同拍反向的锚点。
		added = chart.make_anchor_pair(beat, angle)
	else:
		var note := Note.new(type, beat, angle, 60.0)
		note.id = chart.next_note_id()
		match type:
			"hold":
				note.end_beat = beat + 1.0
				note.hold = true
			"path":
				note.end_beat = beat + 1.0
				note.tail_angle = fposmod(angle + 60.0, 360.0)
				note.tail_width = 45.0
				note.tolerance = 0.24
				note.samples_per_beat = 4.0
				note.trace_pts = [
					{"x": cos(deg_to_rad(angle)), "y": sin(deg_to_rad(angle)), "db": 0.0},
					{"x": cos(deg_to_rad(note.tail_angle)) * 0.70, "y": sin(deg_to_rad(note.tail_angle)) * 0.70, "db": 1.0},
				]
			"bell":
				note.width = Note.BELL_MAX_WIDTH
				note.radius = 26.0
		added = [note]
	_app.begin_edit()
	for item in added:
		chart.notes.append(item)
	_app.finish_edit()
	_app.select_note(added[0].id)


func _pick_vertex(screen: Vector2) -> int:
	var shape := _active_shape()
	if shape == null:
		return -1
	var best := -1
	var best_distance := 18.0
	var points := shape.vertices()
	for index in points.size():
		var distance := project_design(points[index]).distance_to(screen)
		if distance < best_distance:
			best_distance = distance
			best = index
	return best


## 松手后只提示，不回退：编辑中允许暂时不合法，保存/试玩时才拦。
func _warn_if_invalid() -> void:
	var shape := _active_shape()
	if shape == null:
		return
	var issues := shape.validate()
	if not issues.is_empty():
		notice.emit("%s（保存前需要修正）" % issues[0], "warning")


func _nearest_segment_index(screen: Vector2) -> int:
	var shape := _active_shape()
	if shape == null:
		return -1
	var chart := get_chart()
	if chart == null:
		return -1
	var result := BoundaryRuntime.nearest_u(chart, get_time_beat(), screen, func(point: Vector2) -> Vector2: return project_design(point), 512)
	if float(result["distance"]) > 28.0:
		return -1
	var u := float(result["u"])
	var segment := shape.segment_at(u)
	if segment == null:
		return -1
	var sorted := shape.sorted_segments()
	return sorted.find(segment)


func _pick_note(screen: Vector2) -> int:
	var chart := get_chart()
	if chart == null:
		return -1
	var t := get_time_beat()
	var pre := _pre_read_beats(chart, t)
	var best := -1
	var best_distance := 20.0
	for note in chart.notes:
		match note.type:
			"path":
				var head := _flying_position(chart, note.angle, note.beat, t, pre, note.group_id)
				var tail := _flying_position(chart, note.tail_angle, note.end_beat, t, pre, note.group_id)
				if head.distance_to(screen) < best_distance:
					best_distance = head.distance_to(screen)
					best = note.id
				if tail.distance_to(screen) < best_distance:
					best_distance = tail.distance_to(screen)
					best = note.id
			_:
				var u := fposmod(note.angle, 360.0) / 360.0
				var target := _flying_position(chart, u * 360.0, note.beat, t, pre, note.group_id)
				var boundary := project_u(u, t)
				var distance := minf(target.distance_to(screen), boundary.distance_to(screen))
				if note.type == "anchor":
					# 胶囊整段都能点：取光标到这条弧带的最近距离。
					for p in note_live_band(note, t):
						distance = minf(distance, p.distance_to(screen))
				if distance < best_distance:
					best_distance = distance
					best = note.id
	return best


func _active_shape() -> BoundaryShape:
	var chart := get_chart()
	if chart == null:
		return null
	if follow_app and _app != null:
		var selected: BoundaryShape = _app.get_selected_shape()
		if selected != null:
			return selected
	return chart.get_default_shape()


func _split_segment() -> void:
	if _app == null:
		return
	var shape := _active_shape()
	if shape == null:
		return
	if shape.vertex_count() >= BoundaryShape.MAX_VERTICES:
		notice.emit("顶点数已达上限 %d" % BoundaryShape.MAX_VERTICES, "warning")
		return
	var index := _nearest_segment_index(mouse_screen)
	if index < 0:
		return
	_app.begin_edit()
	if shape.insert_vertex(index):
		_app.select_segment(mini(index + 1, shape.vertex_count() - 1))
	_app.finish_edit()
	_mesh_dirty = true


func _group_alpha(chart: Chart, group_id: int) -> float:
	if chart == _group_alpha_chart and chart.version == _group_alpha_version \
			and group_id == _group_alpha_gid:
		return _group_alpha_value
	_group_alpha_chart = chart
	_group_alpha_version = chart.version
	_group_alpha_gid = group_id
	_group_alpha_value = float(chart.group_alpha(group_id)) / 255.0
	return _group_alpha_value


func _pre_read_beats(chart: Chart, beat: float) -> float:
	# 飞行时长换算成拍：只用于取窗口/画箭头，判定仍按毫秒。
	if chart == _pre_beats_chart and beat == _pre_beats_beat and flow_scale == _pre_beats_flow:
		return _pre_beats_value
	_pre_beats_chart = chart
	_pre_beats_beat = beat
	_pre_beats_flow = flow_scale
	_pre_beats_value = _pre_read_ms(chart, beat) / 60000.0 * chart.timing.bpm_at(beat)
	return _pre_beats_value


## 音符从出现到该打的时间（毫秒）：固定 1 秒 ÷ 音符速度倍率。
## 不随 BPM 变——高 BPM 只代表谱面更密，不代表要读得更快。
func _pre_read_ms(chart: Chart, _beat: float = 0.0) -> float:
	if chart == _pre_ms_chart and flow_scale == _pre_ms_flow:
		return _pre_ms_value
	_pre_ms_chart = chart
	_pre_ms_flow = flow_scale
	_pre_ms_value = maxf(30.0, chart.note_fall_ms() / maxf(0.05, flow_scale))
	return _pre_ms_value


## 这个音符开始从圆心飞出的拍号（毫秒反推，变 BPM 处连续）。
func _group_base_bpm(chart: Chart, group_id: int = -1, beat: float = 0.0) -> float:
	if chart == null:
		return 120.0
	if group_id >= 0:
		var data := chart.group_data(group_id)
		if not data.is_empty() and float(data.get("bpm", 0.0)) > 0.0:
			return float(data["bpm"])
	return chart.timing.bpm_at(beat)


func _group_current_bpm(chart: Chart, group_id: int, beat: float) -> float:
	return chart.group_bpm_at(group_id, beat) if group_id >= 0 else chart.timing.bpm_at(beat)


## 组 BPM 只给非 0 组做差速：组 0 的 BPM 点就是谱面 timing，
## 让它参与速度会让换 BPM 的段落突然变速，回到之前“固定 1 秒”的行为。
func _group_travel_ms(chart: Chart, target_beat: float, group_id: int, base_ms: float) -> float:
	if group_id <= 0:
		return base_ms
	var base := maxf(1.0, _group_base_bpm(chart, group_id, target_beat))
	var current := maxf(1.0, _group_current_bpm(chart, group_id, target_beat))
	return base_ms * current / base


## 所有组里最慢的下落倍率：取窗口时要按它多回溯一段，否则慢组音符会
## 在预读窗口外生成，直到半路才突然出现。
func _max_group_speed_ratio(chart: Chart) -> float:
	if _group_ratio_chart == chart and _group_ratio_version == chart.version:
		return _group_ratio_value
	var ratio := 1.0
	for group in chart.groups:
		var gid := int(group.get("id", 0))
		if gid <= 0:
			continue
		var base := maxf(1.0, _group_base_bpm(chart, gid, 0.0))
		for point in chart.group_bpm_points_for(gid):
			ratio = maxf(ratio, maxf(1.0, point.bpm) / base)
	_group_ratio_chart = chart
	_group_ratio_version = chart.version
	_group_ratio_value = clampf(ratio, 1.0, 8.0)
	return _group_ratio_value


func _spawn_beat(chart: Chart, target_beat: float, group_id: int = -1) -> float:
	# Base BPM defines the reference speed; a higher current BPM slows the
	# visual approach by (current / base). Beat conversion still follows the
	# chart timing map, otherwise a 230 BPM chart with a 120 BPM group falls
	# in half a second instead of one.
	var travel_ms := _group_travel_ms(chart, target_beat, group_id, _pre_read_ms(chart, target_beat))
	return chart.timing.spawn_beat(target_beat, travel_ms)


## 0..1 的接近进度（毫秒恒速，不会在变 BPM 时忽然跳到一半）。
func _approach(chart: Chart, target_beat: float, current_beat: float, group_id: int = -1) -> float:
	var travel_ms := _group_travel_ms(chart, target_beat, group_id, _pre_read_ms(chart, target_beat))
	return chart.timing.approach(target_beat, current_beat, travel_ms)


## 星星从圆心落到环上的时长（固定 0.5 秒，换算成拍；不超过预读）。
func _star_fall_beats(chart: Chart, beat: float) -> float:
	var pre := _pre_read_beats(chart, beat)
	var bpm := chart.timing.bpm_at(beat)
	return clampf(0.5 * bpm / 60.0, 0.15, maxf(0.15, pre))


## 星星开始下落（落到环上 0.5 秒前）的拍号。
func _fall_beat(chart: Chart, target_beat: float, group_id: int = -1) -> float:
	var travel_ms := _group_travel_ms(chart, target_beat, group_id,
		minf(_pre_read_ms(chart, target_beat), 500.0))
	return chart.timing.spawn_beat(target_beat, travel_ms)


func _flying_position(chart: Chart, angle: float, target_beat: float, current_beat: float, _pre: float, group_id: int = -1) -> Vector2:
	var u := fposmod(angle, 360.0) / 360.0
	var boundary := project_u(u, current_beat)
	var center := project_design(Vector2.ZERO)
	return center.lerp(boundary, _approach(chart, target_beat, current_beat, group_id))


## 拖尾存活时间：按时间而不是点数决定长度，输入设备/帧率不会改变动画。
static func trail_lifetime(mode: String, fast: bool) -> float:
	if mode == "off":
		return 0.0
	if mode == "short":
		return TRAIL_LIFE_SHORT
	return TRAIL_LIFE_FAST if fast else TRAIL_LIFE_LONG


## 返回这一帧拖尾是否变化。删掉最后一个点的那帧也要重画，否则静止时残影会留在屏幕上。
func _update_cursor_trail(delta: float) -> bool:
	var moved := _last_mouse_screen.distance_to(mouse_screen)
	_trail_life = trail_lifetime(cursor_trail_mode, moved > 60.0)
	if cursor_trail_mode == "off":
		var had := not _cursor_trail.is_empty()
		_cursor_trail.clear()
		return had
	var changed := false
	for i in range(_cursor_trail.size() - 1, -1, -1):
		var age := float(_cursor_trail[i].get("age", 0.0)) + delta
		_cursor_trail[i]["age"] = age
		if age > _trail_life:
			_cursor_trail.remove_at(i)
			changed = true
	if not mouse_inside:
		changed = changed or not _cursor_trail.is_empty()
		_cursor_trail.clear()
		return changed
	if moved <= 1.0:
		return changed
	_cursor_trail.append({"pos": mouse_screen, "age": 0.0})
	while _cursor_trail.size() > TRAIL_MAX_POINTS:
		_cursor_trail.pop_front()
	return true


## 平均环屏幕半径只跟环几何/镜头/尺寸走；不依赖鼠标是否在预览里，
## 编辑器暂停或预览未悬停时 Path 缩放也不会停在启动默认值。
func _ensure_avg_radius(chart: Chart, beat: float) -> float:
	# 相机还没进场景（测试/重建途中）时 project_u 会报错，先保留上次的值。
	if _camera != null and not _camera.is_inside_tree():
		return _avg_radius_cache
	var mesh_key := _mesh_key(chart, beat)
	if _avg_radius_key.is_empty() or mesh_key != _avg_radius_mesh_key \
			or _last_view_key != _avg_radius_view_key or size != _avg_radius_size \
			or chart.note_version != _avg_radius_note_version \
			or chart.ring_version != _avg_radius_ring_version:
		_avg_radius_serial += 1
		_avg_radius_key = str(_avg_radius_serial)
		_avg_radius_mesh_key = mesh_key
		_avg_radius_view_key = _last_view_key
		_avg_radius_size = size
		_avg_radius_note_version = chart.note_version
		_avg_radius_ring_version = chart.ring_version
		var center_pt := project_design(Vector2.ZERO)
		var total := 0.0
		var counted := 0
		var samples := 12
		for i in samples:
			var sample_point := project_u(float(i) / float(samples), beat)
			if _valid_point(sample_point):
				total += sample_point.distance_to(center_pt)
				counted += 1
		_avg_radius_cache = total / float(maxi(1, counted)) if counted > 0 else 100.0
	return _avg_radius_cache


func _update_cursor() -> void:
	var chart := get_chart()
	if chart == null:
		return
	if playtest_mode:
		# 试玩完全按鼠标屏幕位置判定（osu 式自由移动），不再反解环上角度。
		# 平均半径每帧已在 _process 里算过，这里不再重复缓存检查。
		cursor_valid = true
		return
	var t := get_time_beat()
	_ensure_avg_radius(chart, t)
	# 鼠标和边界几何都没变时，直接复用上一帧的 u，避免每帧 96 次反解。
	var cache_key := "%s|%.1f|%.1f|%s" % [_mesh_key(chart, t), mouse_screen.x, mouse_screen.y, _last_view_key]
	if cache_key == _cursor_cache_key:
		return
	_cursor_cache_key = cache_key
	var result := BoundaryRuntime.nearest_u(chart, t, mouse_screen, func(point: Vector2) -> Vector2: return project_design(point), 48, _frame_for(chart, t))
	var u := float(result["u"])
	var distance := float(result["distance"])
	var center := project_design(Vector2.ZERO)
	var average := _avg_radius_cache
	# 判定环吸附范围：环内整片 + 环外再留一大段缓冲，边缘稍偏也不会失效。
	var threshold := maxf(64.0, average * 0.75)
	var inside_circle := mouse_screen.distance_to(center) <= average * 1.15
	var near_center := mouse_screen.distance_to(center) < average * 0.05
	var valid := (inside_circle or distance <= threshold) and not near_center
	if playtest_mode:
		# 外环：内圈外整片有效，鼠标离开环/舞台后仍按最近 u 判定。
		valid = mouse_screen.distance_to(center) >= average * 0.45
	elif not mouse_inside:
		valid = false
	cursor_u = u
	cursor_valid = valid
	if _last_cursor_emit.distance_to(Vector2(u, 1.0 if valid else 0.0)) > 0.0001:
		_last_cursor_emit = Vector2(u, 1.0 if valid else 0.0)
		cursor_changed.emit(u, valid)


func _screen_to_ring_plane(screen: Vector2) -> Vector2:
	if _camera == null or _ring_root == null:
		return Vector2(INF, INF)
	var normal := (_ring_root.transform.basis * Vector3(0, 0, 1)).normalized()
	var plane := Plane(normal, -normal.dot(_ring_root.transform.origin))
	var hit: Variant = plane.intersects_ray(_camera.project_ray_origin(screen), _camera.project_ray_normal(screen))
	if hit == null:
		return Vector2(INF, INF)
	var hit_point: Vector3 = hit
	var local: Vector3 = _ring_root.transform.affine_inverse() * hit_point
	return Vector2(local.x, local.y)


func project_design(point: Vector2) -> Vector2:
	if _camera == null or _ring_root == null:
		return Vector2.ZERO
	var world: Vector3 = _ring_root.transform * Vector3(point.x, point.y, 0.0)
	return _camera.unproject_position(world)


func _frame_for(chart: Chart, beat: float) -> BoundaryFrame:
	# 同一帧里会查几千次边界（每颗音符/光带/火花各采样十几次）。
	# _mesh_key 每次都要拼字符串，命中缓存也要付这笔钱；先按 chart+beat 直接返回。
	if _boundary_frame_cache != null and _boundary_frame_cache.chart == chart and _boundary_frame_beat == beat \
			and _boundary_frame_ring_version == chart.ring_version:
		return _boundary_frame_cache
	var key := _mesh_key(chart, beat)
	if _boundary_frame_cache == null or _boundary_frame_cache.chart != chart \
			or _boundary_frame_key != key or _boundary_frame_ring_version != chart.ring_version:
		if _boundary_frame_cache != null and _boundary_frame_cache.chart != chart:
			_max_design_radius = -1.0
			_last_fit_key = ""
			_path_local_cache.clear()
		_boundary_frame_cache = BoundaryFrame.new(chart, beat, _boundary_frame_cache)
		_boundary_frame_key = key
		_boundary_frame_ring_version = chart.ring_version
	# 即使形状键没变也要记下这次的拍号：别的调用者用另一拍查过一次后，
	# 这拍的后续几千次查询才不会再走 _mesh_key。
	_boundary_frame_beat = beat
	return _boundary_frame_cache


func _boundary_point(chart: Chart, u: float, beat: float) -> Dictionary:
	return _frame_for(chart, beat).point_at(u)


func _fx_ring_table(chart: Chart, beat: float) -> void:
	var frame := _frame_for(chart, beat)
	if frame == _fx_table_frame:
		return
	_fx_table_frame = frame
	var ring := frame.sample_ring(FX_RING_SAMPLES)
	_fx_table_points = (ring[0] as PackedVector2Array).duplicate()
	_fx_table_gaps = ring[1]
	for i in _fx_table_gaps.size():
		if _fx_table_gaps[i] != 0:
			_fx_table_points[i] = Vector2.ZERO


## 相机/后端是否可做原生投影（不依赖环表）。
func _native_camera_ok() -> bool:
	return NativeDraw.available() and _camera != null and _ring_root != null and _camera.is_inside_tree()


## 当前帧能否直接走原生环表采样：相机在树、后端可用、表已烘。
func _ring_arc_ready(chart: Chart, beat: float) -> bool:
	if chart == null or _camera == null or _ring_root == null or not _camera.is_inside_tree():
		return false
	if not NativeDraw.available():
		return false
	_fx_ring_table(chart, beat)
	return not _fx_table_points.is_empty()


## 环表按角度区间采样 + 投影；split=true 时按缺口切成多段。
func _ring_arc_runs(chart: Chart, beat: float, start: float, span: float, steps: int,
		scale: float, pull: float, split: bool) -> Array:
	return NativeDraw.arc_runs(_fx_table_points, _fx_table_gaps, start, span, steps, scale, pull,
		split, _ring_root.transform, _camera.get_camera_transform(), _camera.get_camera_projection(),
		_camera.get_viewport().get_visible_rect().size)


## 角度（度）→ 环上设计坐标；落在缺口里返回 Vector2.INF（绘制时跳过）。
func _fx_ring_point(chart: Chart, angle_deg: float, beat: float) -> Vector2:
	_fx_ring_table(chart, beat)
	var count := _fx_table_points.size()
	if count == 0:
		return Vector2.INF
	var u := fposmod(angle_deg, 360.0) / 360.0 * float(count)
	var index := int(u) % count
	if _fx_table_gaps[index] != 0:
		return Vector2.INF
	return _fx_table_points[index].lerp(_fx_table_points[(index + 1) % count], u - floorf(u))


func _fx_arc_point_scaled(angle: float, beat: float, scale: float) -> Vector2:
	var chart := get_chart()
	if chart == null:
		return Vector2.INF
	var point := _fx_ring_point(chart, angle, beat)
	if point == Vector2.INF:
		return Vector2.INF
	return project_design(point * scale)


func project_u(u: float, beat: float) -> Vector2:
	var chart := get_chart()
	if chart == null:
		return Vector2(INF, INF)
	var data := _boundary_point(chart, u, beat)
	if bool(data.get("gap", false)):
		return Vector2(INF, INF)
	return project_design(data.point)


func draw_overlay(canvas: Control) -> void:
	# 兼容路径：测试/离屏基准仍可以把所有层画进同一个 CanvasItem。
	_compat_drawing = true
	for layer in OVERLAY_LAYERS:
		draw_layer(layer, canvas)
	_compat_drawing = false
	_perf_frames += 1


## 只画一层。正常运行时每层是一个独立 CanvasItem，谁变化谁重绘。
func draw_layer(layer: String, canvas: Control) -> void:
	var chart := get_chart()
	var t := get_time_beat()
	if layer == "stage":
		# 显隐/滤镜 uniform 每帧写一次即可（子层不重复写）。
		_apply_filters(chart, t)
	if chart == null:
		_hud_hide_blit()
		return
	var pre := _pre_read_beats(chart, t)
	var draw_note_layers := show_notes and not ring_drag_low_detail
	var started_usec := Time.get_ticks_usec()
	match layer:
		"stage":
			if not use_3d_ring:
				_draw_flat_stage(canvas, chart, t)
				_draw_flat_ring(canvas, chart, t)
				_draw_bezel(canvas, chart, t)
		"track":
			if playtest_mode and track_glow:
				_draw_track_hover(canvas, chart, t)
		"bars":
			# 真实运行走 MultiMesh（在 _process 里更新）；兼容路径保留旧的直接绘制。
			if _compat_drawing:
				_draw_bar_lines(canvas, chart, t, pre)
		"combo":
			# Combo 单独压在音符层下面，下落音符可以盖住它；左右两列仍在 HUD 层。
			if playtest_mode and show_hud:
				_draw_play_combo_layer(canvas)
		"seek":
			if draw_note_layers:
				_draw_seeks(canvas, chart, t)
		"limit":
			_draw_red_regions(canvas, chart, t)
		"path":
			if draw_note_layers:
				# 爆点先画：星头/尾环本体随后压在上面，不会出现第二颗不透明的头。
				# 整层攒成一份几何，最后一次提交（顺序就是这个顺序）。
				var sink := _draw_sink("path", canvas)
				_draw_path_head_pops(sink)
				_draw_paths(sink, chart, t, pre)
				sink.flush()
		"hold":
			if draw_note_layers:
				var sink := _draw_sink("hold", canvas)
				_draw_holds(sink, chart, t, pre)
				sink.flush()
		"notes":
			if draw_note_layers:
				var sink := _draw_sink("notes", canvas)
				_draw_notes(sink, chart, t, pre)
				sink.flush()
			# 端点/中心点的实例缓冲在这里一次性提交，子节点随后绘制。
			_flush_caps()
		"preview":
			# 编辑器的起止拍时间尺和预览球：只在选中单段 Path 时出现。
			if draw_note_layers and not playtest_mode:
				_draw_path_preview(canvas, chart, t)
				_draw_time_ruler(canvas, chart)
		"fx":
			# 全屏色调与编辑引导要盖住音符（包括实例化的圆头）。
			_draw_alpha_commands(canvas, chart, t)
			if ring_edit_mode:
				_draw_selected_command_guides(canvas, chart, t)
			_draw_track_hits(canvas, t)
			if draw_note_layers:
				_draw_note_pops(canvas)
			_draw_pulses(canvas)
			# 特效圆点在这一层最后一次性提交（实例化 draw call）。
			_flush_fx_dots()
		"hud_live":
			_draw_onion(canvas, chart, t)
			_draw_boundary_controls(canvas, chart)
			if show_hud:
				_draw_hud_live(canvas, chart, t)
		"hud_static":
			if show_hud:
				_draw_hud_static(canvas, chart, t)
			else:
				_hud_hide_blit()
		"hud_bake":
			_draw_hud_columns(canvas, chart, t)
			if show_debug:
				_draw_debug(canvas, chart, t)
	var used := Time.get_ticks_usec() - started_usec
	_perf_draw_usec += used
	match layer:
		"seek":
			_perf_sections[0] += used
		"path":
			_perf_sections[1] += used
		"hold":
			_perf_sections[2] += used
		"notes":
			_perf_sections[3] += used
		"fx":
			_perf_sections[4] += used
		"hud_live", "hud_static":
			_perf_sections[5] += used
		"bars":
			_perf_sections[6] += used


var _atlases := {}
var _atlas_rev: int = 0
var _note_setup_rev: int = -1
var _note_setup_ns := NAN
var _note_setup: Dictionary = {}
var _atlas_ready := false
var _atlas_native := -1
var _atlas_skin_id := ""
var _atlas_note_key := 0
var _atlas_path_key := 0
var _atlas_hold_key := 0
var _atlas_anchor_key := 0
var _atlas_bell_key := 0
## 每层复用一个 DrawSink：flush 后原生 batch 的 vector 容量保留，不再每帧重建。
var _draw_sinks: Dictionary = {}


func _draw_sink(key: String, canvas: CanvasItem) -> DrawSink:
	var sink: DrawSink = _draw_sinks.get(key)
	if sink == null:
		sink = DrawSink.create(canvas, _draw_atlas())
		_draw_sinks[key] = sink
	else:
		sink.reuse(canvas, _draw_atlas())
	return sink


## 一层合批用的图集：横截面按当前缩放烘成固定列，字形是 64×64 图块。
## 键只跟皮肤/缩放有关，同一局里不变；缺口重建走 NoteSkin 的缓存。
func _draw_atlas() -> Dictionary:
	# 原生批次不可用时不要建图集：图集会把横截面/字形的贴图缓存提前烘出来，
	# 换掉 NoteSkin 的缓存历史（path_edge 这类按宽度烘的贴图会差半个纹素），
	# 纯 GDScript 回退就再也对不上基线了。
	if _atlas_native < 0:
		_atlas_native = 1 if NativeDraw.draw_batch_available() else 0
	if _atlas_native == 0:
		return {}
	var skin := _skin()
	var ns := _note_scale()
	var note_w := 18.0 * ns * float(skin["scale"]) * float(skin["band"])
	var path_w := 5.0 * PATH_SIZE_SCALE * path_head_scale() * float(skin["band"]) * 1.7 + 4.0
	var hold_w := 16.0 * ns
	# Anchor 用 maxf(1.0, ns) 的半径（编辑器缩到很小时不再变小），Bell 用真实缩放。
	var anchor_r := 9.0 * maxf(1.0, ns)
	var bell_r := 9.0 * ns
	var skin_id := String(skin.get("id", ""))
	var note_key := roundi(note_w * 2.0)
	var path_key := roundi(path_w * 2.0)
	var hold_key := roundi(hold_w * 2.0)
	var anchor_key := roundi(anchor_r * 2.0)
	var bell_key := roundi(bell_r * 2.0)
	if _atlas_ready and skin_id == _atlas_skin_id and note_key == _atlas_note_key \
			and path_key == _atlas_path_key and hold_key == _atlas_hold_key \
			and anchor_key == _atlas_anchor_key and bell_key == _atlas_bell_key:
		return _atlases
	_atlas_ready = true
	_atlas_skin_id = skin_id
	_atlas_note_key = note_key
	_atlas_path_key = path_key
	_atlas_hold_key = hold_key
	_atlas_anchor_key = anchor_key
	_atlas_bell_key = bell_key
	_atlases = NoteSkin.draw_atlas(skin, {"note": note_w, "path": path_w, "hold": hold_w,
		"anchor": anchor_r, "bell": bell_r})
	_atlas_rev += 1
	return _atlases


## 所有层都重画（判定/编辑状态变化时用；每帧路径只重画变化的那几层）。
func _redraw_all() -> void:
	for layer in OVERLAY_SCENE_LAYERS:
		var node: Control = _layer_nodes.get(layer)
		if node != null:
			node.queue_redraw()
	_invalidate_hud()


## HUD 两层跟主画面同帧重画。queue_redraw 每帧只合并一次，所以判定再密也只是一帧一次。
func _invalidate_hud() -> void:
	_invalidate_layers(["hud_live", "hud_static"])


## HUD 显示值签名：只有它变化才重画（见 `invalidate_hud_if_changed`）。
var _hud_state_key := ""


## 试玩 HUD 只在显示的东西变了才重画（不是降频：改的当帧就画）。
## 进度带按屏幕像素精度量化（环上每步不超过约 1 设计像素），避免 0.1% 量化造成的低刷新台阶；
## 文字/准度/评级仍按显示精度比较。
## 编辑器预览的 hud_live 层还画洋葱皮和边界手柄，跟播放头/选择耦合，保持同帧重画。
func invalidate_hud_if_changed(chart: Chart, t: float) -> void:
	if not playtest_mode:
		# 回到编辑器 HUD：下一次进试玩必须重画，键要失效。
		_hud_state_key = ""
		_invalidate_hud()
		return
	var key := hud_state_key(chart, t)
	if key == _hud_state_key:
		return
	_hud_state_key = key
	_invalidate_hud()


## HUD 显示值签名：数值 + 环的倾斜。进度环/准度弧是按环的投影画的，
## 鼠标倾斜变化也必须重画，否则环会「卡」在旧的倾角上。
func hud_state_key(chart: Chart, t: float) -> String:
	var progress := clampf(t / maxf(1.0, chart.duration_beats()), 0.0, 1.0)
	# 进度环半径随视口缩放，步数按短边像素取，保证头部圆点每步移动不足 1px。
	var progress_steps := maxf(4000.0, TAU * minf(size.x, size.y))
	return "%d|%d|%s|%s|%s|%s|%d|%d|%d|%d|%dx%d|%d|%d" % [
		roundi(progress * progress_steps), roundi(hud_accuracy * 100.0), hud_rating, hud_title,
		hud_difficulty, str(hud_options), int(hud_auto), int(show_hud),
		int(maxf(0.0, hud_ms) / 1000.0), int(maxf(0.0, hud_total_ms) / 1000.0),
		int(size.x), int(size.y), roundi(_tilt.x * 1000.0), roundi(_tilt.y * 1000.0)]


func _invalidate_layers(layers: Array) -> void:
	for layer in layers:
		var node: Control = _layer_nodes.get(layer)
		if node != null:
			node.queue_redraw()


## ── 着色器管线预热 ────────────────────────────────────────────────
## Godot 在某个材质/混合模式第一次被绘制时才编译管线。Estella 用
## GameplayPipelineWarmup + PrewarmProbe 在载入时分帧把材质"演"一遍，并用
## RENDERING_INFO_PIPELINE_COMPILATIONS_* 确认编译归零；这里同样分 3 组、
## 每帧一组，最后等计数器连续两帧不变（最多 12 帧）。
## READY 层不透明，预热用 1% alpha 绘制（alpha=0 会被整层剔除）。
var _warmup_state: Dictionary = {}
var _text_warmup: Control = null
var _warmup_chart: Chart = null
var _warmup_groups: Array = []
var _warmup_group: int = -1
var _warmup_frames: int = 0
var _warmup_stable: int = 0
var _warmup_compiles: Array = []
var _warmup_finished: bool = false


## 首次命中会触发字形栅格化 / 贴图上传。把这些工作藏到 READY 后面，
## 只增加一次加载时间，不改任何画面。
func prewarm_visuals(chart: Chart) -> void:
	_prewarm_skins(chart)
	_prewarm_text()
	warm_hud_labels()


func _prewarm_skins(chart: Chart) -> void:
	if chart == null:
		return
	var ns := _note_scale()
	var skin := _skin()
	var k := float(skin["scale"])
	var band := float(skin["band"])
	# 静态贴图：第一次 draw 时才创建 ImageTexture，提前触发。
	NoteSkin.white()
	NoteSkin.band_core()
	NoteSkin.dot_core()
	NoteSkin.ring_line()
	NoteSkin.soft_dot()
	NoteSkin.hold_gradient()
	NoteSkin.chevron()
	NoteSkin.path_ball_base()
	NoteSkin.path_ball_ring()
	NoteSkin.path_arrow()
	NoteSkin.seek_arrow()
	NoteSkin.limit_body_outer()
	NoteSkin.limit_body_inner()
	# 按当前音符缩放固定下来的横截面/圆头/条带贴图（1×64，很便宜）。
	NoteSkin.band_edge(skin, 18.0 * ns * k * band)
	NoteSkin.band_edge(skin, SEEK_BAND_WIDTH * ns * k * band)
	NoteSkin.band_atlas(skin, 18.0 * ns * k * band)
	NoteSkin.band_atlas(skin, SEEK_BAND_WIDTH * ns * k * band)
	# 合批图集：和逐条绘制共用同一批横截面贴图（同样的取整键），所以必须一起预热，
	# 否则首次绘制时才烘，取整桶和历史与逐条路径不同、白边位置会差一像素。
	_draw_atlas()
	var hold_w := 16.0 * ns
	NoteSkin.hold_cap_edge(hold_w, 6.0 * ns * 0.5)
	var path_band := 5.0 * PATH_SIZE_SCALE * path_head_scale() * band
	NoteSkin.path_edge(path_band * 1.7 + 4.0)
	# Anchor / Bell 的菱形中心：真正的 _bake 大图，提前烘掉。
	NoteSkin.diamond_fill(9.0 * ns * 0.40)
	NoteSkin.diamond_shell(9.0 * ns)

func _prewarm_text() -> void:
	if _text_warmup != null or not is_inside_tree():
		return
	var layer := TextWarmup.new()
	layer.preview = self
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.position = Vector2.ZERO
	layer.size = Vector2(640, 140)
	layer.modulate = Color(1, 1, 1, 0.001)
	layer.z_index = -100
	add_child(layer)
	layer.queue_redraw()
	_text_warmup = layer
	get_tree().create_timer(0.2).timeout.connect(_free_text_warmup)


func _free_text_warmup() -> void:
	if is_instance_valid(_text_warmup):
		_text_warmup.queue_free()
	_text_warmup = null


## 判定字用到的字号是「基准 × 1.25→1.0」的整数，第一颗命中会把这几档全部栅格化。
func _draw_text_warmup(canvas: Control) -> void:
	var hs := clampf(size.y / 900.0, 0.8, 1.8) 		* clampf(float(hud_options.get("scale", 100)) / 100.0, 0.5, 2.0)
	var base := 26.0 * hs
	var labels := ["CRITICAL", "PERFECT", "GREAT", "GOOD", "BAD", "MISS", "FULL", "FRAY", "LOST"]
	var bold := UITheme.bold_font()
	var regular := UITheme.FONT_REGULAR
	var sizes := {}
	for age in [0.0, 0.025, 0.05, 0.075, 0.1]:
		var fs := int(round(base * (1.0 + 0.25 * clampf(1.0 - age / 0.10, 0.0, 1.0))))
		sizes[fs] = true
	for fs in sizes:
		var pos := Vector2(12.0, float(fs) + 8.0)
		var outline := maxi(4, int(fs * 0.24))
		for label in labels:
			canvas.draw_string_outline(bold, pos, label, HORIZONTAL_ALIGNMENT_LEFT, -1,
				fs, outline, Color(0, 0, 0, 0.01))
			canvas.draw_string(bold, pos, label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
				Color(1, 1, 1, 0.01))
		for detail in ["FAST", "LATE"]:
			canvas.draw_string(regular, Vector2(12.0, 112.0), detail,
				HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.01))
	# 曲名/难度的 shaping 已由 warm_hud_labels 做掉；这里把缺字回退字形也栅格化。
	var metrics := _hud_column_metrics()
	if not metrics.is_empty():
		var s: float = metrics["s"]
		var col_w: float = metrics["col_w"]
		if not hud_title.is_empty():
			_hud_fit_line(hud_title, bold, int(round(19.0 * s)), col_w,
				HORIZONTAL_ALIGNMENT_RIGHT).draw(canvas.get_canvas_item(),
				Vector2(12.0, 20.0), Color(1, 1, 1, 0.01))
		if bool(hud_options.get("show_difficulty", true)) and not hud_difficulty.is_empty():
			var fs := maxi(10, int(round(11.0 * s)))
			_hud_fit_line(hud_difficulty, UITheme.mono_font(), fs, col_w - 14.0 * s).draw(
				canvas.get_canvas_item(), Vector2(12.0, 60.0), Color(1, 1, 1, 0.01))


func begin_shader_warmup() -> void:
	if not _warmup_state.is_empty():
		return
	var t := get_time_beat()
	_warmup_chart = DemoChart.make_empty({"title": "warmup", "bpm": 120.0})
	var g0: Array[Note] = [Note.new("tap", t, 0.0, 48.0)]
	var g1: Array[Note] = [Note.new("anchor", t, 180.0, 24.0), Note.new("bell", t, 300.0, 26.0)]
	var hold := Note.new("hold", t - 0.5, 240.0, 30.0)
	hold.end_beat = t + 1.0
	var seek := Note.new("seek", t, 0.0, 360.0)
	seek.seek_orien = 1
	var path := Note.new("path", t - 0.5, 60.0, 60.0)
	path.end_beat = t + 1.0
	path.space = "plane"
	path.tail_angle = 200.0
	path.generate_path_shape()
	var g2: Array[Note] = [hold, path, seek]
	_warmup_groups = [g0, g1, g2]
	var next_id := 900000
	for group in _warmup_groups:
		for note in group:
			note.id = next_id
			next_id += 1
	_warmup_state = {
		"chart": chart_override,
		"time": time_beat,
		"modulate": modulate,
		"follow_app": follow_app,
	}
	chart_override = _warmup_chart
	time_beat = t
	follow_app = false
	modulate = Color(1, 1, 1, 0.01)
	_warmup_group = -1
	_warmup_frames = 0
	_warmup_stable = 0
	_warmup_compiles = _compile_snapshot()
	_warmup_finished = false
	shader_warmup_step()


func shader_warmup_active() -> bool:
	return not _warmup_state.is_empty()


func shader_warmup_done() -> bool:
	return _warmup_finished


## 每帧推进一组；全部画完后等编译计数器连续两帧不变。
func shader_warmup_step() -> void:
	if _warmup_state.is_empty() or _warmup_finished:
		return
	_warmup_frames += 1
	if _warmup_group + 1 < _warmup_groups.size():
		_warmup_group += 1
		_warmup_chart.notes.assign(_warmup_groups[_warmup_group])
		_sorted_notes_chart = null
		if _warmup_group == _warmup_groups.size() - 1:
			var region := Region.new()
			region.kind = "limit"
			region.start_beat = time_beat - 1.0
			region.end_beat = time_beat + 1.0
			region.angle = 0.0
			region.width = 120.0
			_warmup_chart.regions.assign([region])
			add_note_pop("perfect", _warmup_groups[0][0], time_beat)
		_invalidate_layers(OVERLAY_LAYERS)
		return
	var now := _compile_snapshot()
	if now == _warmup_compiles:
		_warmup_stable += 1
	else:
		_warmup_stable = 0
		_warmup_compiles = now
	if _warmup_stable >= 2 or _warmup_frames >= 12:
		_warmup_finished = true


func _compile_snapshot() -> Array:
	return [
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_CANVAS),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_MESH),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SURFACE),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_DRAW),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SPECIALIZATION),
	]


## 卡顿日志用：把最近约 2 秒的渲染分段、管线编译、贴图/视频/特效状态打包。
func hitch_snapshot() -> Dictionary:
	var frames := maxi(1, _perf_frames)
	var sections: Array[float] = []
	for i in _perf_sections.size():
		sections.append(float(_perf_sections[i]) / float(frames) / 1000.0)
	var video_pos := -1.0
	if _media_active and _media != null:
		video_pos = float(int(_media.call("get_position_ms"))) / 1000.0
	elif _video != null and _video.stream != null:
		video_pos = _video.stream_position
	var vp := get_viewport() if is_inside_tree() else null
	var calls := 0
	if vp != null:
		calls = int(vp.get_render_info(Viewport.RENDER_INFO_TYPE_CANVAS,
			Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME))
	return {
		"frames": _perf_frames,
		"sections_ms": sections,
		"mesh_ms": float(_perf_mesh_usec) / float(frames) / 1000.0,
		"proc_ms": float(_perf_proc_usec) / float(frames) / 1000.0,
		"draw_ms": float(_perf_draw_usec) / float(frames) / 1000.0,
		"pipeline": _compile_snapshot(),
		"tex_cache": _tex_cache.size(),
		"tex_pending": _tex_pending.size(),
		"video_visible": _video_visible(),
		"video_pos": video_pos,
		"storyboard": _storyboard != null,
		"sparks": _track_sparks.size(),
		"pulses": _pulses.size(),
		"pops": _note_pops.size(),
		"track_hits": _track_hits.size(),
		"skin_cache": NoteSkin._cache.size(),
		"quality": quality_level,
		"ring_visible": _viewport_container != null and _viewport_container.visible,
		"frames_drawn": Engine.get_frames_drawn(),
		"draw_calls": calls,
		"objects": int(Performance.get_monitor(Performance.OBJECT_COUNT)),
	}


func end_shader_warmup() -> void:
	if _warmup_state.is_empty():
		return
	chart_override = _warmup_state["chart"]
	time_beat = float(_warmup_state["time"])
	follow_app = bool(_warmup_state["follow_app"])
	modulate = _warmup_state["modulate"]
	_note_pops.clear()
	_warmup_state.clear()
	_warmup_chart = null
	_warmup_groups.clear()
	_warmup_finished = true
	_invalidate_layers(OVERLAY_LAYERS)


## 光标层：鼠标移动时只重绘这里。
func draw_cursor_overlay(canvas: Control) -> void:
	var chart := get_chart()
	if chart == null:
		return
	var t_cursor := Time.get_ticks_usec()
	# 绘制中的原始鼠标轨迹：屏幕坐标直接用，不投影、不重绘整层预览。
	if _drawing_path and _path_points.size() > 1:
		var trail := PackedVector2Array(_path_points)
		canvas.draw_polyline(trail, Color(UITheme.CYAN.r, UITheme.CYAN.g, UITheme.CYAN.b, 0.28), 7.0, false)
		canvas.draw_polyline(trail, Color(UITheme.CYAN.r, UITheme.CYAN.g, UITheme.CYAN.b, 0.85), 2.0, false)
	_draw_cursor(canvas, chart, get_time_beat())
	_perf_sections[7] += Time.get_ticks_usec() - t_cursor


## 试玩把 _chart_ms 的耗时（含每次按键查询）累加进来，便于判断音频是不是瓶颈。
func note_audio_usec(usec: int) -> void:
	_perf_sections[8] += usec


## Match the timeline's bar grid, including local time-signature changes.
static func bar_line_beats(timing: TimingMap, beat: float, pre: float) -> Array[float]:
	var result: Array[float] = []
	if pre <= 0.0:
		return result
	# 打包版逐拍数组：不建中间 Dictionary（每帧 query 实测 ~15µs → ~3µs）。
	var packed := timing.beat_lines_packed(beat, beat + pre)
	var beats: PackedFloat64Array = packed[0]
	var flags: PackedByteArray = packed[4]
	for i in beats.size():
		if flags[i] != 0:
			result.append(beats[i])
	return result


## 小节线的预读窗口也按毫秒换算；跨 BPM 时窗口长度不会瞬间缩水。
static func bar_pre_beats(timing: TimingMap, beat: float, pre_ms: float) -> float:
	return maxf(0.0, timing.chart_ms_to_beat(timing.beat_to_chart_ms(beat) + maxf(0.0, pre_ms)) - beat)


func _draw_bar_lines(canvas: Control, chart: Chart, beat: float, _pre: float) -> void:
	if not bar_lines_visible:
		return
	var pre_ms := _pre_read_ms(chart, beat)
	var bars := bar_line_beats(chart.timing, beat, bar_pre_beats(chart.timing, beat, pre_ms))
	if bars.is_empty():
		return
	if _ring_arc_ready(chart, beat):
		for target in bars:
			var progress := chart.timing.approach(target, beat, pre_ms)
			var alpha := 0.92 * smoothstep(0.0, 0.15, progress)
			if alpha <= 0.001:
				continue
			for run in _ring_arc_runs(chart, beat, 0.0, 360.0, 72, progress, 1.0, true):
				if run.size() > 1:
					canvas.draw_polyline(run, Color(1, 1, 1, alpha), 1.2, true)
		return
	# Reuse the boundary evaluator for every ring; scale before camera projection
	# so the lines follow deformations and tilt exactly like the note bands.
	var frame := _frame_for(chart, beat)
	var boundary: Array[Dictionary] = []
	for i in 72:
		boundary.append(frame.point_at(float(i) / 72.0))
	# Reuse the exact start point: evaluating u=1 can select the first
	# segment but interpolate its far endpoint, leaving a spur at the seam.
	boundary.append(boundary[0])
	for target in bars:
		# 和音符一样按毫秒下落：跨 BPM 点时进度连续，不会抖一下再被踢出窗口。
		var progress := chart.timing.approach(target, beat, pre_ms)
		var alpha := 0.92 * smoothstep(0.0, 0.15, progress)
		if alpha <= 0.001:
			continue
		var run := PackedVector2Array()
		for item in boundary:
			var point := project_design((item["point"] as Vector2) * progress)
			if bool(item.get("gap", false)) or not _valid_point(point):
				if run.size() > 1:
					canvas.draw_polyline(run, Color(1, 1, 1, alpha), 1.2, true)
				run = PackedVector2Array()
			else:
				run.append(point)
		if run.size() > 1:
			canvas.draw_polyline(run, Color(1, 1, 1, alpha), 1.2, true)


## 小节线实例化：一帧的所有线段写进同一个 MultiMesh，只提交一次。
## 逐段四边形 + 着色器做 1.2px 抗锯齿，替代每条线一根 AA polyline。
var _bar_boundary := PackedVector2Array()
var _bar_gaps := PackedByteArray()
var _bar_progresses := PackedFloat64Array()
var _bar_colors := PackedColorArray()
var _bar_boundary_key: String = ""
var _bar_boundary_chart: Chart = null


func _update_bar_multimesh(chart: Chart, beat: float, shape_key: String) -> void:
	if _bars_multi == null:
		return
	if not bar_lines_visible:
		_bars_multi.visible_instance_count = 0
		return
	var pre_ms := _pre_read_ms(chart, beat)
	var bars := bar_line_beats(chart.timing, beat, bar_pre_beats(chart.timing, beat, pre_ms))
	if bars.is_empty():
		_bars_multi.visible_instance_count = 0
		return
	# 环的形状只在形变/镜头变化时变；不变的帧直接复用设计坐标采样，
	# 省掉每帧 144 次 point_at（每次都分配一个 Dictionary）。
	if _bar_boundary_key != shape_key or _bar_boundary_chart != chart:
		_bar_boundary_key = shape_key
		_bar_boundary_chart = chart
		var frame := _frame_for(chart, beat)
		_bar_boundary.resize(145)
		_bar_gaps.resize(145)
		# 144 段：段越短，实例化直线的接缝台阶越小。
		for i in 144:
			var sample := frame.point_at(float(i) / 144.0)
			_bar_boundary[i] = sample["point"]
			_bar_gaps[i] = 1 if bool(sample.get("gap", false)) else 0
		# 复用首点，避免 u=1 取到相邻段时在接缝处冒出一根小刺。
		_bar_boundary[144] = _bar_boundary[0]
		_bar_gaps[144] = _bar_gaps[0]
	var boundary := _bar_boundary
	var gaps := _bar_gaps
	var need := bars.size() * 144
	if _bars_capacity < need:
		_bars_capacity = maxi(need, maxi(256, _bars_capacity * 2))
		_bars_multi.instance_count = _bars_capacity
	# 原生一次算完 145 点缩放/投影/Transform2D 并直接写 MultiMesh 缓冲，GDScript 只按拍算 alpha。
	if NativeDraw.available() and _camera != null and _ring_root != null and _camera.is_inside_tree():
		_bar_progresses.clear()
		_bar_colors.clear()
		var progresses := _bar_progresses
		var colors := _bar_colors
		for target in bars:
			var progress := chart.timing.approach(target, beat, pre_ms)
			var alpha := 0.92 * smoothstep(0.0, 0.15, progress)
			if alpha <= 0.001:
				continue
			progresses.append(progress)
			colors.append(Color(0.82, 0.85, 0.89, alpha))
		var native := NativeDraw.bar_instances(boundary, gaps, progresses, colors,
			_bars_capacity, _ring_root.transform, _camera.get_camera_transform(),
			_camera.get_camera_projection(), _camera.get_viewport().get_visible_rect().size)
		var buffer: PackedFloat32Array = native.get("buffer", PackedFloat32Array())
		if not buffer.is_empty():
			_bars_multi.buffer = buffer
			_bars_multi.visible_instance_count = int(native.get("count", 0))
			return
	var count := 0
	for target in bars:
		var progress := chart.timing.approach(target, beat, pre_ms)
		var alpha := 0.92 * smoothstep(0.0, 0.15, progress)
		if alpha <= 0.001:
			continue
		# 纯白在深色背景上太抢眼，压一层浅灰；和判定环的冷白区分开。
		var color := Color(0.82, 0.85, 0.89, alpha)
		var previous := Vector2(INF, INF)
		# 整条边界一次投影，不再逐点跨语言调用。
		var scaled := PackedVector2Array()
		scaled.resize(145)
		for i in 145:
			scaled[i] = boundary[i] * progress
		var projected := _project_design_points_keep(scaled)
		for i in 145:
			var point := projected[i] if i < projected.size() else Vector2.INF
			if gaps[i] != 0 or not _valid_point(point):
				previous = Vector2(INF, INF)
				continue
			if _valid_point(previous):
				var delta := point - previous
				var length := delta.length()
				if length >= 0.01:
					# Y 固定 3px：着色器在里面画 1px 实体线，多出来的高度用于抗锯齿。
					var xf := Transform2D(delta.angle(), Vector2(length + 1.0, 3.0), 0.0, (previous + point) * 0.5)
					_bars_multi.set_instance_transform_2d(count, xf)
					_bars_multi.set_instance_color(count, color)
					count += 1
			previous = point
	_bars_multi.visible_instance_count = count


## 圆头贴图：壳 = 黑圈 + 白圈（烘焙成灰度+alpha），芯 = 白圆由实例颜色染色。
## 64px 够 24px 显示，AA 用 1.6px 过渡；只在首次构建时生成一次。
static func _cap_textures() -> Array:
	if _cap_shell_tex == null:
		var n := 64
		var shell := Image.create(n, n, false, Image.FORMAT_RGBA8)
		var core := Image.create(n, n, false, Image.FORMAT_RGBA8)
		var aa := 1.6 / (float(n) * 0.5)
		for y in n:
			for x in n:
				var p := (Vector2(float(x) + 0.5, float(y) + 0.5) / float(n)) * 2.0 - Vector2.ONE
				var r := p.length()
				var outer := 1.0 - smoothstep(1.0 - aa, 1.0, r)
				var inner := 1.0 - smoothstep(0.79 - aa, 0.79, r)
				var a_black := 0.66 * outer
				var a_white := 0.94 * inner
				var a_total := a_white + a_black * (1.0 - a_white)
				var gray := 0.0 if a_total <= 0.0001 else a_white / a_total
				shell.set_pixel(x, y, Color(gray, gray, gray, a_total))
				var c := 1.0 - smoothstep(0.5 - aa, 0.5, r)
				core.set_pixel(x, y, Color(1.0, 1.0, 1.0, c))
		_cap_shell_tex = ImageTexture.create_from_image(shell)
		_cap_core_tex = ImageTexture.create_from_image(core)
	return [_cap_shell_tex, _cap_core_tex]


## 命中特效用的硬边圆点：和 draw_circle 的边几乎一致（约 1px 抗锯齿），
## 但可以每个实例染色，整层特效只占一次 draw call。
static func _fx_dot_texture() -> Texture2D:
	if _fx_dot_tex == null:
		var n := 64
		var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
		var aa := 0.8 / (float(n) * 0.5)
		for y in n:
			for x in n:
				var p := (Vector2(float(x) + 0.5, float(y) + 0.5) / float(n)) * 2.0 - Vector2.ONE
				img.set_pixel(x, y, Color(1, 1, 1, 1.0 - smoothstep(1.0 - aa, 1.0, p.length())))
		_fx_dot_tex = ImageTexture.create_from_image(img)
	return _fx_dot_tex


func _make_dot_multimesh(colors: bool) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_2D
	mm.use_colors = colors
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	mm.mesh = quad
	mm.instance_count = 0
	return mm


func _dot_material(tex: Texture2D) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://charter/cap_dot.gdshader")
	mat.set_shader_parameter("dot_tex", tex)
	return mat


func _queue_cap(point: Vector2, radius: float, color: Color, alpha: float) -> void:
	_cap_pos.append(point)
	_cap_rad.append(radius)
	_cap_col.append(color)
	_cap_alpha.append(alpha)


## 把本帧收集到的圆头写进两个 MultiMesh；实例数只增不减，可见数按实际。
func _flush_caps() -> void:
	if _cap_shell_multi == null:
		return
	var count := _cap_pos.size()
	if _cap_capacity < count:
		_cap_capacity = maxi(64, maxi(count, _cap_capacity * 2))
		_cap_shell_multi.instance_count = _cap_capacity
		_cap_core_multi.instance_count = _cap_capacity
	if not NativeDraw.fill_caps(_cap_shell_multi, _cap_core_multi, _cap_pos, _cap_rad,
			_cap_col, _cap_alpha):
		for i in count:
			var diameter := _cap_rad[i] * 2.0
			var xf := Transform2D(0.0, Vector2(diameter, diameter), 0.0, _cap_pos[i])
			_cap_shell_multi.set_instance_transform_2d(i, xf)
			_cap_shell_multi.set_instance_color(i, Color(1, 1, 1, _cap_alpha[i]))
			_cap_core_multi.set_instance_transform_2d(i, xf)
			var c := _cap_col[i]
			_cap_core_multi.set_instance_color(i, Color(c.r, c.g, c.b, _cap_alpha[i]))
	_cap_shell_multi.visible_instance_count = count
	_cap_core_multi.visible_instance_count = count
	_cap_pos.resize(0)
	_cap_rad.resize(0)
	_cap_col.resize(0)
	_cap_alpha.resize(0)


## 命中特效圆点：`local_*` 是画在 canvas 当前变换下的坐标（可能已被缩放），
## 实例化需要的是绝对坐标，所以调用方同时给出 `point` 和 `scale`。
func _queue_fx_dot(canvas: Control, local_point: Vector2, local_radius: float,
		point: Vector2, scale: float, color: Color) -> void:
	if _fx_dot_multi == null:
		canvas.draw_circle(local_point, local_radius, color)
		return
	_fx_dot_pos.append(point)
	_fx_dot_rad.append(local_radius * scale)
	_fx_dot_col.append(color)


func _flush_fx_dots() -> void:
	if _fx_dot_multi == null:
		return
	var count := _fx_dot_pos.size()
	if _fx_dot_capacity < count:
		_fx_dot_capacity = maxi(64, maxi(count, _fx_dot_capacity * 2))
		_fx_dot_multi.instance_count = _fx_dot_capacity
	for i in count:
		var diameter := _fx_dot_rad[i] * 2.0
		var xf := Transform2D(0.0, Vector2(diameter, diameter), 0.0, _fx_dot_pos[i])
		_fx_dot_multi.set_instance_transform_2d(i, xf)
		_fx_dot_multi.set_instance_color(i, _fx_dot_col[i])
	_fx_dot_multi.visible_instance_count = count
	_fx_dot_pos.resize(0)
	_fx_dot_rad.resize(0)
	_fx_dot_col.resize(0)


func _screen_affine() -> Array:
	var center := project_design(Vector2.ZERO)
	var x_axis := project_design(Vector2(100, 0)) - center
	var y_axis := project_design(Vector2(0, 100)) - center
	return [center, x_axis / 100.0, y_axis / 100.0]


func _affine_point(point: Vector2, affine: Array) -> Vector2:
	var center: Vector2 = affine[0]
	var x_axis: Vector2 = affine[1]
	var y_axis: Vector2 = affine[2]
	return center + x_axis * point.x + y_axis * point.y


## 统一开关所有故事板图层（画布 + 加色 + 前景 + Overlay）。
func set_storyboard_visible(on: bool) -> void:
	show_storyboard = on
	for layer in [_storyboard_bg, _storyboard_add_bg, _storyboard_fg, _storyboard_top, _storyboard_add_fg]:
		if layer != null:
			layer.visible = on
	refresh_storyboard_layers()


## 编辑 / 换谱后重画所有故事板层（暂停时没有 time_changed，不会自动重绘）。
func refresh_storyboard_layers() -> void:
	# 宽屏/普通场是解析完才确定的，安全框矩形要跟着重算，否则会停在 640×480。
	_update_storyboard_clip_rects()
	# 换谱/解析完成时相机取景半径可能还没算过，这里补一次（和故事板开关无关）。
	var chart := get_chart()
	if chart != null:
		var view := current_view()
		_update_camera_fit(chart, float(view.get("zoom", 1.0)), float(view.get("ellipse", 1.0)),
			float(view.get("dolly", 1.0)))
	_queue_storyboard_redraw()


func _queue_storyboard_redraw() -> void:
	for layer in [_storyboard_bg, _storyboard_add_bg, _storyboard_fg, _storyboard_top, _storyboard_add_fg]:
		if layer != null:
			layer.queue_redraw()


## Drops GDScript texture refs and tells the native sampler to forget its RIDs.
func _drop_storyboard_native_texture_refs() -> void:
	var had_native := _sb_native_tex_generation >= 0
	_sb_native_textures.clear()
	_sb_native_sizes = PackedVector2Array()
	_sb_native_boost = PackedFloat64Array()
	_sb_native_tex_generation = -1
	if _storyboard != null and had_native:
		# Sampler skips set_textures when the version matches; bump so it clears.
		_tex_generation += 1
		_storyboard.set_textures([], PackedVector2Array(), PackedFloat64Array(), _tex_generation)


## Drops texture refs and the cached per-storyboard path/slot index.
func _clear_storyboard_native_textures() -> void:
	_drop_storyboard_native_texture_refs()
	_mm_reset()
	_sb_native_prefetch_gen = -1
	_sb_native_prefetch_pending = -1
	_sb_native_prefetch_count = -1
	_sb_native_paths = PackedStringArray()
	_sb_sprite_slots = PackedInt32Array()
	_mm_indices.clear()
	_sb_keepalive_paths = PackedStringArray()
	_sb_keepalive_live_ms = -INF


## 原生直绘的静态索引：素材路径去重、每层 sprite 下标。换谱时建一次。
func _build_storyboard_native_draw() -> void:
	_clear_storyboard_native_textures()
	_sb_native_draw = false
	_sb_layer_indices.clear()
	if _storyboard == null:
		return
	var refs := _storyboard.texture_paths()
	_sb_native_paths.resize(refs.size())
	var slots: Dictionary = {}
	for i in refs.size():
		_sb_native_paths[i] = _storyboard_asset_path(refs[i])
		slots[refs[i]] = i
	var buckets: Dictionary = {}
	var sprites := _storyboard.sprites
	_sb_sprite_slots.resize(sprites.size())
	for i in sprites.size():
		var sprite := sprites[i] as Storyboard.Sprite
		_sb_sprite_slots[i] = int(slots.get(sprite.path, -1))
		var layer_name: String = sprite.layer
		if not buckets.has(layer_name):
			buckets[layer_name] = []
		(buckets[layer_name] as Array).append(i)
	for layer_name in buckets:
		_sb_layer_indices[layer_name] = PackedInt32Array(buckets[layer_name])
	_mm_build_pass_indices()
	_sb_native_draw = _use_native_storyboard_draw and _storyboard.has_native_draw()


## 每个 MultiMesh pass 的 sprite 顺序：必须和 legacy 的图层循环顺序一致。
func _mm_build_pass_indices() -> void:
	_mm_indices.clear()
	var defs := [
		["bg", ["Video", "Background", "Fail", "Pass"]],
		["add_bg", ["Video", "Background", "Fail", "Pass"]],
		["fg", ["Foreground"]],
		["top", ["Overlay"]],
		["add_fg", ["Foreground", "Overlay"]],
	]
	for entry in defs:
		var merged := PackedInt32Array()
		var only_additive: bool = String(entry[0]).begins_with("add_")
		for layer_name in entry[1]:
			var layer_indices: PackedInt32Array = _sb_layer_indices.get(layer_name, PackedInt32Array())
			if not only_additive:
				merged.append_array(layer_indices)
				continue
			for idx in layer_indices:
				var sprite := _storyboard.sprites[idx] as Storyboard.Sprite
				if sprite.timeline.has("additive"):
					merged.append(idx)
		_mm_indices[entry[0]] = merged
	_mm_batch_supported = false
	_mm_sampler = null
	if _storyboard != null and _storyboard.has_native_multimesh_batch():
		var pass_lists: Array = []
		for key in MM_PASS_KEYS:
			pass_lists.append(_mm_indices.get(key, PackedInt32Array()))
		_mm_batch_supported = _storyboard.configure_multimesh_passes(
			pass_lists, PackedByteArray([0, 1, 0, 0, 1]))
		if _mm_batch_supported:
			_mm_sampler = _storyboard.native_sampler()


## 贴图缓存有变化时重排一次；数量是去重后的素材数，不是 sprite 数。
func _refresh_storyboard_native_textures() -> void:
	if _sb_native_tex_generation == _tex_generation:
		return
	_sb_native_tex_generation = _tex_generation
	var count := _sb_native_paths.size()
	if _sb_native_textures.size() != count:
		_sb_native_textures.resize(count)
		_sb_native_sizes.resize(count)
		_sb_native_boost.resize(count)
	var changed := false
	for i in count:
		var full := _sb_native_paths[i]
		var texture: Texture2D = storyboard_texture(full, false)
		if _sb_native_textures[i] != texture:
			changed = true
			_sb_native_textures[i] = texture
		var texture_size := texture.get_size() if texture != null else Vector2.ZERO
		if _sb_native_sizes[i] != texture_size:
			changed = true
			_sb_native_sizes[i] = texture_size
		var boost := float(_tex_boost.get(full, 1.0))
		if not is_equal_approx(_sb_native_boost[i], boost):
			changed = true
			_sb_native_boost[i] = boost
	if changed and _storyboard != null:
		_storyboard.set_textures(_sb_native_textures, _sb_native_sizes, _sb_native_boost,
			_sb_native_tex_generation)


## 谱面切换时重建 storyboard 缓存。
## 换谱/切标签后把故事板缓存清掉并重画（否则会一直显示上一个谱的故事板层）。
func invalidate_storyboard() -> void:
	_stop_video(true)
	_clear_storyboard_native_textures()
	_storyboard_chart = null
	_storyboard = null
	_storyboard_dir = ""
	_sb_waiting_dir = ""
	_storyboard_replaces_background = false
	_sb_sample_ms = -1.0e9
	_sb_queued_ms = -1.0e9
	_sb_priority_ms = INF
	_sb_priority_until = -INF
	_sb_all_textures_cached = false
	_sb_paths.clear()
	_sb_render_items = []
	_sb_layer_items.clear()
	_sb_additive_layer_items.clear()
	_sb_native_draw = false
	_sb_layer_indices.clear()
	_refresh_background_layering()
	_update_storyboard_clip_rects()
	# 五个故事板层都要重画：以前漏了 add_fg，切谱后加色元素会留在画面上。
	_queue_storyboard_redraw()
	if _overlay != null:
		_redraw_all()


func _ensure_storyboard(chart: Chart) -> void:
	if chart == _storyboard_chart:
		return
	_clear_storyboard_native_textures()
	_storyboard_chart = chart
	_storyboard = null
	_storyboard_dir = ""
	_sb_waiting_dir = ""
	_storyboard_replaces_background = false
	_sb_sample_ms = -1.0e9
	_sb_render_items = []
	_sb_queued_ms = -1.0e9
	_sb_priority_ms = INF
	_sb_priority.clear()
	_sb_priority_index = 0
	_sb_all_textures_cached = false
	_sb_paths.clear()
	_sb_layer_items.clear()
	_sb_additive_layer_items.clear()
	if chart == null:
		_refresh_background_layering()
		_queue_storyboard_redraw()
		return
	var dir := String(chart.metadata.get("storyboard", ""))
	if dir.is_empty():
		_refresh_background_layering()
		_queue_storyboard_redraw()
		return
	if not _board_cache.has(dir):
		_start_parse(dir)
		_sb_waiting_dir = dir
		_refresh_background_layering()
		return
	var board: Storyboard = _get_cached_storyboard(dir)
	if board == null:
		_refresh_background_layering()
		return
	_storyboard = board
	_storyboard_dir = dir
	_sb_wide_detected = _detect_wide(board)
	_update_storyboard_clip_rects()
	_storyboard_replaces_background = _storyboard.replaces_background(String(chart.metadata.get("background", "")))
	_storyboard.warm_native()
	_build_storyboard_native_draw()
	_refresh_background_layering()

## READY 等待开场素材。后续素材跟着时间轴提前请求。
func preload_storyboard_textures(opening_end_ms: float) -> bool:
	var chart: Chart = get_chart()
	if chart == null:
		return true
	return _update_storyboard_textures(chart, get_time_beat(), opening_end_ms)


func _update_storyboard_textures(chart: Chart, beat: float, opening_end_ms: float = -INF) -> bool:
	var now: int = Time.get_ticks_msec()
	if not show_storyboard:
		_trim_storyboard_textures(now)
		return true
	_finish_storyboard_parses()
	_ensure_storyboard(chart)
	if not _sb_waiting_dir.is_empty():
		_take_parsed_board()
	if _storyboard == null:
		_trim_storyboard_textures(now)
		return _sb_waiting_dir.is_empty()
	if now - _sb_keepalive_ms >= 500:
		_sb_keepalive_ms = now
		# CanvasItem keeps its draw commands while paused, so a visible
		# sprite can remain on screen without touching the texture getter.
		if _sb_native_draw:
			var live_ms: float = chart.timing.beat_to_chart_ms(beat) - chart.offset_ms
			# Reuse the visible path list while time/layer visibility is unchanged.
			if live_ms != _sb_keepalive_live_ms or _sb_keepalive_show_bg != show_storyboard_background:
				_sb_keepalive_live_ms = live_ms
				_sb_keepalive_show_bg = show_storyboard_background
				_sb_keepalive_paths = PackedStringArray()
				for state: Storyboard.State in _storyboard.sample_flat(live_ms).states:
					if show_storyboard_background or state.layer not in ["Background", "Video"]:
						_sb_keepalive_paths.append(_storyboard_asset_path(state.path))
			for full in _sb_keepalive_paths:
				keep_storyboard_texture(full, now)
		else:
			for state: Storyboard.State in _sb_render_items:
				if show_storyboard_background or state.layer not in ["Background", "Video"]:
					keep_storyboard_texture(_storyboard_asset_path(state.path), now)
		for full in _sb_priority:
			keep_storyboard_texture(full, now)
	if use_native_multimesh_storyboard \
			and (_tex_generation != _sb_native_prefetch_gen \
				or _tex_pending.size() != _sb_native_prefetch_pending \
				or _sb_native_paths.size() != _sb_native_prefetch_count):
		# 图集需要整份故事板的全部素材；提前把没请求过的槽排进解码队列。
		for full in _sb_native_paths:
			if Preview3D._tex_cache.has(full) or Preview3D._tex_pending.has(full):
				continue
			if Preview3D._tex_pending.size() >= STORYBOARD_DECODE_CONCURRENCY:
				break
			request_storyboard_texture(full)
		_sb_native_prefetch_gen = _tex_generation
		_sb_native_prefetch_pending = _tex_pending.size()
		_sb_native_prefetch_count = _sb_native_paths.size()
	pump_storyboard_textures()
	if _sb_texture_generation != _tex_generation:
		_sb_texture_generation = _tex_generation
		_queue_storyboard_redraw()
	if _sb_eviction_generation != _tex_eviction_generation:
		_sb_eviction_generation = _tex_eviction_generation
		_sb_priority_ms = INF
		_sb_all_textures_cached = false
	if _sb_all_textures_cached:
		return true
	var ms: float = chart.timing.beat_to_chart_ms(beat) - chart.offset_ms
	if absf(ms - _sb_priority_ms) >= Storyboard.BUCKET_MS or opening_end_ms > _sb_priority_until:
		_sb_priority_ms = ms
		_sb_priority.clear()
		_sb_priority_index = 0
		var end_ms: float = maxf(ms + 1000.0, opening_end_ms)
		_sb_priority_until = end_ms
		var seen: Dictionary = {}
		var has_missing_texture: bool = false
		if use_native_multimesh_storyboard and not _sb_native_paths.is_empty():
			# 原生图集需要全部素材，按去重后的路径表检查（134 条 vs 3936 个 sprite，
			# 一次 500ms 扫描从 ~3.4ms 降到 ~10µs）；同时刷新它们的 LRU，避免图集被逐出重建。
			for full in _sb_native_paths:
				if _tex_cache.has(full):
					_tex_last_used[full] = now
				else:
					has_missing_texture = true
					if not seen.has(full):
						seen[full] = true
						_sb_priority.append(full)
		else:
			var sprites := _storyboard.sprites
			for i in sprites.size():
				var sprite := sprites[i] as Storyboard.Sprite
				if sprite.commands.is_empty():
					continue
				var full: String = _sb_sprite_full_path(i)
				var cached: bool = _tex_cache.has(full)
				has_missing_texture = has_missing_texture or not cached
				if not show_storyboard_background and sprite.layer in ["Background", "Video"]:
					continue
				if sprite.start_time > end_ms or sprite.end_time < ms:
					continue
				if cached:
					_tex_last_used[full] = now
					continue
				if not seen.has(full):
					seen[full] = true
					_sb_priority.append(full)
		_sb_all_textures_cached = not has_missing_texture
	while _sb_priority_index < _sb_priority.size() and _tex_cache.has(_sb_priority[_sb_priority_index]):
		_sb_priority_index += 1
	if _sb_priority_index >= _sb_priority.size():
		return true
	for i in range(_sb_priority_index, mini(_sb_priority_index + STORYBOARD_DECODE_CONCURRENCY, _sb_priority.size())):
		request_storyboard_texture(_sb_priority[i])
	return false


func _sb_sprite_full_path(index: int) -> String:
	if index >= 0 and index < _sb_sprite_slots.size():
		var slot := _sb_sprite_slots[index]
		if slot >= 0 and slot < _sb_native_paths.size():
			return _sb_native_paths[slot]
	if _storyboard == null or index < 0 or index >= _storyboard.sprites.size():
		return ""
	return _storyboard_asset_path((_storyboard.sprites[index] as Storyboard.Sprite).path)


## 故事板图片路径：先按相对路径找（osu 的 sb/jpReg/x.png），找不到再退回扁平文件名
## （应用内的故事板导入会把图片拍平到目录根部，.osb 里仍写着 sb/x.png）。
## 只缓存确实存在的路径；缺失的先不缓存，等导入落盘后还能重新解析。
static var _sb_asset_cache: Dictionary = {}

static func storyboard_asset_path(dir: String, reference: String) -> String:
	if reference.contains(".."):
		return ""
	var key := dir + "\n" + reference
	var cached := String(_sb_asset_cache.get(key, ""))
	if not cached.is_empty():
		return cached
	var full := dir.path_join(reference)
	if FileAccess.file_exists(full):
		if _sb_asset_cache.size() >= STORYBOARD_ASSET_CACHE_LIMIT:
			_sb_asset_cache.erase(_sb_asset_cache.keys()[0])
		_sb_asset_cache[key] = full
		return full
	var flat := dir.path_join(reference.get_file())
	if FileAccess.file_exists(flat):
		if _sb_asset_cache.size() >= STORYBOARD_ASSET_CACHE_LIMIT:
			_sb_asset_cache.erase(_sb_asset_cache.keys()[0])
		_sb_asset_cache[key] = flat
		return flat
	return full


static func clear_asset_path_cache() -> void:
	_sb_asset_cache.clear()


func _storyboard_asset_path(reference: String) -> String:
	var hit := String(_sb_paths.get(reference, ""))
	if not hit.is_empty():
		return hit
	var resolved := storyboard_asset_path(_storyboard_dir, reference)
	if not resolved.is_empty() and FileAccess.file_exists(resolved):
		_sb_paths[reference] = resolved
	return resolved


static func invalidate_storyboard_source(dir: String) -> void:
	_board_cache.erase(dir)
	_parse_revisions[dir] = int(_parse_revisions.get(dir, 0)) + 1


## 后台解析：同一目录只排一次。
func _start_parse(dir: String) -> void:
	if _board_cache.has(dir) or _parse_pending.has(dir):
		return
	_parse_pending[dir] = {
		"task": WorkerThreadPool.add_task(_parse_board.bind(dir), false, "storyboard parse"),
		"revision": int(_parse_revisions.get(dir, 0)),
	}


static func _parse_board(dir: String) -> void:
	var board: Storyboard = Storyboard.load_file(dir.path_join("storyboard.osb"))
	if board != null and board.sprites.is_empty():
		board = null
	_parse_mutex.lock()
	_parse_done[dir] = board
	_parse_mutex.unlock()


static func _finish_storyboard_parses() -> void:
	if _parse_pending.is_empty():
		return
	for dir: String in _parse_pending.keys():
		var job: Dictionary = _parse_pending[dir]
		var task: int = job["task"]
		if not WorkerThreadPool.is_task_completed(task):
			continue
		WorkerThreadPool.wait_for_task_completion(task)
		_parse_pending.erase(dir)
		_parse_mutex.lock()
		if int(job["revision"]) == int(_parse_revisions.get(dir, 0)):
			_cache_storyboard(dir, _parse_done.get(dir))
		_parse_done.erase(dir)
		_parse_mutex.unlock()


## 主线程把解析结果换上来（只在同一个谱面/目录还在等的时候）。
func _take_parsed_board() -> void:
	var dir: String = _sb_waiting_dir
	if dir.is_empty():
		return
	if not _board_cache.has(dir):
		_start_parse(dir)
		return
	_sb_waiting_dir = ""
	var board: Storyboard = _get_cached_storyboard(dir)
	if board == null:
		return
	_storyboard = board
	_storyboard_dir = dir
	_sb_wide_detected = _detect_wide(board)
	_storyboard.warm_native()
	_build_storyboard_native_draw()
	var chart := get_chart()
	if chart != null:
		_storyboard_replaces_background = _storyboard.replaces_background(String(chart.metadata.get("background", "")))
	_refresh_background_layering()
	_update_storyboard_clip_rects()
	_queue_storyboard_redraw()


static func _cache_storyboard(dir: String, board: Storyboard) -> void:
	_board_cache.erase(dir)
	_board_cache[dir] = board
	if _board_cache.size() > STORYBOARD_BOARD_CACHE_LIMIT:
		_board_cache.erase(_board_cache.keys()[0])


static func _get_cached_storyboard(dir: String) -> Storyboard:
	var board: Storyboard = _board_cache[dir]
	_cache_storyboard(dir, board)
	return board


## Per-frame preview draws may pass touch_lru=false; visible items are touched by _update_storyboard_textures() every 500 ms.
static func storyboard_texture(full: String, touch_lru: bool = true) -> Texture2D:
	if not _tex_cache.has(full):
		request_storyboard_texture(full)
		return null
	if touch_lru:
		_tex_last_used[full] = Time.get_ticks_msec()
	return _tex_cache[full]


static func keep_storyboard_texture(full: String, now: int) -> void:
	if _tex_cache.has(full):
		_tex_last_used[full] = now


static func _cache_storyboard_texture(full: String, image: Image, boost: float, now: int) -> void:
	var bytes: int = 0
	var texture: Texture2D = null
	if image != null:
		texture = ImageTexture.create_from_image(image)
		# RGB images may occupy four bytes per pixel after upload.
		bytes = maxi(image.get_data_size(), image.get_width() * image.get_height() * 4)
		_tex_boost[full] = boost
	else:
		_tex_boost.erase(full)
	_tex_cache[full] = texture
	_tex_cache_bytes += bytes - _tex_sizes.get(full, 0)
	_tex_sizes[full] = bytes
	_tex_last_used[full] = now
	_tex_generation += 1


static func _trim_storyboard_textures(now: int, byte_budget: int = STORYBOARD_TEXTURE_BUDGET) -> void:
	if _tex_cache_bytes <= byte_budget and _tex_cache.size() <= STORYBOARD_TEXTURE_ENTRY_LIMIT:
		return
	if now < _tex_next_trim_ms:
		return
	_tex_next_trim_ms = now + 250
	# Allow a temporary overage if the current scene needs more than the budget.
	# Evicting recently drawn or prefetched sprites would force reloads mid-song.
	var paths: Array[String] = _tex_last_used.keys()
	paths.sort_custom(func(a: String, b: String) -> bool: return _tex_last_used[a] < _tex_last_used[b])
	for full in paths:
		if now - _tex_last_used[full] < STORYBOARD_TEXTURE_GRACE_MS:
			break
		_tex_cache_bytes -= _tex_sizes[full]
		_tex_sizes.erase(full)
		_tex_last_used.erase(full)
		_tex_boost.erase(full)
		_tex_cache.erase(full)
		_tex_eviction_generation += 1
		# Invalidate native sampler/texture arrays so evicted textures can be freed.
		_tex_generation += 1
		if _tex_cache_bytes <= byte_budget and _tex_cache.size() <= STORYBOARD_TEXTURE_ENTRY_LIMIT:
			break


## 把一张图排进后台解码队列（同一张只排一次）。
static func request_storyboard_texture(full: String) -> void:
	if _tex_cache.has(full) or _tex_pending.has(full):
		return
	if _tex_pending.size() >= STORYBOARD_DECODE_CONCURRENCY:
		return
	_tex_pending[full] = WorkerThreadPool.add_task(_decode_texture.bind(full), false, "storyboard texture")


## 所有消费者合计每帧按时间预算上传一批，避免开场/首帧一张一张等几秒。
static func pump_storyboard_textures() -> void:
	var now: int = Time.get_ticks_msec()
	_trim_storyboard_textures(now)
	if _tex_pending.is_empty():
		return
	var frame: int = Engine.get_process_frames()
	if _tex_upload_frame == frame:
		return
	var start := Time.get_ticks_usec()
	var uploads := 0
	for full: String in _tex_pending.keys():
		if uploads > 0 and (uploads >= STORYBOARD_UPLOAD_MAX \
				or Time.get_ticks_usec() - start >= STORYBOARD_UPLOAD_BUDGET_USEC):
			break
		var task: int = _tex_pending[full]
		if not WorkerThreadPool.is_task_completed(task):
			continue
		WorkerThreadPool.wait_for_task_completion(task)
		_tex_pending.erase(full)
		_tex_mutex.lock()
		var entry: Array = _tex_decoded.get(full, [])
		_tex_decoded.erase(full)
		_tex_mutex.unlock()
		var image: Image = entry[0] if not entry.is_empty() else null
		var boost: float = float(entry[1]) if image != null else 1.0
		_cache_storyboard_texture(full, image, boost, now)
		if image != null:
			uploads += 1
			_tex_upload_frame = frame


static func _decode_texture(full: String) -> void:
	var image: Image = null
	var boost := 1.0
	if FileAccess.file_exists(full):
		image = Image.load_from_file(ProjectSettings.globalize_path(full))
		if image != null and not image.is_empty():
			var longest := maxi(image.get_width(), image.get_height())
			if longest > STORYBOARD_TEX_MAX:
				boost = float(longest) / float(STORYBOARD_TEX_MAX)
				var ratio := float(STORYBOARD_TEX_MAX) / float(longest)
				image.resize(maxi(1, roundi(float(image.get_width()) * ratio)),
					maxi(1, roundi(float(image.get_height()) * ratio)), Image.INTERPOLATE_BILINEAR)
		else:
			image = null
	_tex_mutex.lock()
	_tex_decoded[full] = [image, boost]
	_tex_mutex.unlock()


## 把 storyboard 的 640x480 坐标场映射到预览区域：
## osu 是按 **高度** 缩放、场中心对齐屏幕中心（宽屏只是左右多露出来），
## 不是 cover——之前用 max() 会把 1920x540 这种横条撑满整屏，把背景图盖死。
func _storyboard_sample_interval() -> float:
	if storyboard_sample_hz > 0:
		return 1000.0 / float(storyboard_sample_hz)
	var cap := int(Engine.max_fps)
	if cap <= 0:
		# 不限帧/垂直同步：跟显示器刷新率走，别让故事板比音符慢半拍。
		# 每帧查刷新率在 X11 上要一次往返（实测 >0.1ms/帧），缓存 2 秒足够。
		var now := Time.get_ticks_msec()
		if _refresh_hz_ms < 0 or now - _refresh_hz_ms >= 2000:
			_refresh_hz_ms = now
			var hz := DisplayServer.screen_get_refresh_rate()
			_refresh_hz = hz if hz >= 30.0 else 120.0
		cap = int(roundf(_refresh_hz))
	cap = clampi(cap, 30, 240)
	return 1000.0 / float(cap)


func _storyboard_layout(view_size: Vector2) -> Dictionary:
	var field := _storyboard_field_width()
	# 绘制节点就是安全框：按高度缩放，场心 320,240 对齐自己的中心。
	var scale := view_size.y / Storyboard.FIELD_HEIGHT
	var field_center := Vector2(Storyboard.FIELD_WIDTH, Storyboard.FIELD_HEIGHT) * 0.5
	var offset := view_size * 0.5 - field_center * scale
	return {"scale": scale, "offset": offset}


## 加色 shader 必须先 shader_type 再 render_mode，否则 Godot 静默失效回退白图。
static func _mm_shader_code(additive: bool) -> String:
	return MM_SHADER_BODY.replace("shader_type canvas_item;",
		"shader_type canvas_item;\nrender_mode blend_add;") if additive else MM_SHADER_BODY


## ── 原生 MultiMesh 故事板（opt-in） ──────────────────────────────
## 贴图先合成一张带复制边的图集，C++ 直接按精灵顺序填写
## (TRANSFORM_2D + COLOR + CUSTOM_DATA 图集 UV) 缓冲；每个绘制 pass 一个
## MultiMeshInstance2D，挂在对应故事板绘制节点下，裁剪和层序由原节点保证。
func _mm_setup_nodes() -> void:
	if not _mm_nodes.is_empty() or _storyboard_bg == null:
		return
	var hosts := {
		"bg": _storyboard_bg, "add_bg": _storyboard_add_bg,
		"fg": _storyboard_fg, "top": _storyboard_top, "add_fg": _storyboard_add_fg,
	}
	var tint := Color(background_brightness, background_brightness, background_brightness, 1.0)
	if _mm_white_texture == null:
		# 4x4：1x1 的 CanvasItem texture 在这条路径下会被跳过不画（实测 4.7.2）。
		var white := Image.create_empty(4, 4, false, Image.FORMAT_RGBA8)
		white.fill(Color.WHITE)
		_mm_white_texture = ImageTexture.create_from_image(white)
	for key in MM_PASS_KEYS:
		var host: Control = hosts.get(key)
		if host == null:
			continue
		var additive: bool = key.begins_with("add_")
		var shader := Shader.new()
		shader.code = _mm_shader_code(additive)
		var material := ShaderMaterial.new()
		material.shader = shader
		var quad := QuadMesh.new()
		quad.size = Vector2(1.0, 1.0)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_2D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = quad
		mm.instance_count = 0
		mm.visible_instance_count = 0
		var node := MultiMeshInstance2D.new()
		node.name = "StoryboardMultiMesh_" + key
		node.multimesh = mm
		node.material = material
		# 给 CanvasItem 一张 4x4 白图：shader 自己采样图集 uniform，built-in TEXTURE 保持中性。
		node.texture = _mm_white_texture
		node.self_modulate = tint
		# 先隐藏再在首次填缓冲后显示：instance_count 从 0 变非 0 时 4.7.2 不会
		# 自动把 CanvasItem 挂进渲染列表，可见性切一次才会真正开始画。
		node.visible = false
		host.add_child(node)
		_mm_nodes[key] = node
		_mm_meshes[key] = mm
		_mm_capacities[key] = 0
	_mm_mesh_list.clear()
	_mm_node_list.clear()
	for key in MM_PASS_KEYS:
		var list_mm := _mm_meshes.get(key) as MultiMesh
		if list_mm != null:
			_mm_mesh_list.append(list_mm)
		_mm_node_list.append(_mm_nodes.get(key))


func _mm_reset() -> void:
	var was_active := _mm_active
	_mm_active = false
	_mm_batch_supported = false
	_mm_sampler = null
	for key in _mm_meshes:
		var mm := _mm_meshes[key] as MultiMesh
		if mm != null:
			mm.visible_instance_count = 0
	for key in _mm_nodes:
		var node := _mm_nodes[key] as MultiMeshInstance2D
		if node != null:
			node.visible = false
			(node.material as ShaderMaterial).set_shader_parameter("atlas_tex", null)
	_mm_cancel_atlas_build()
	_mm_atlas_texture = null
	_mm_atlas_uv = PackedFloat32Array()
	_mm_atlas_ready = false
	_mm_atlas_failed = false
	_mm_atlas_failure_logged = false
	_mm_last_ms = NAN
	_mm_last_gen = -1
	_mm_last_view = Vector2.ZERO
	_mm_last_scale = NAN
	_mm_last_offset = Vector2.INF
	_mm_last_skip_bg = false
	_mm_last_field_w = -1.0
	if was_active and is_inside_tree():
		_queue_storyboard_redraw()


func _mm_deactivate(restore_legacy: bool) -> void:
	var was_active := _mm_active
	_mm_active = false
	for key in _mm_meshes:
		var mm := _mm_meshes[key] as MultiMesh
		if mm != null and mm.visible_instance_count != 0:
			mm.visible_instance_count = 0
	for key in _mm_nodes:
		var node := _mm_nodes[key] as MultiMeshInstance2D
		if node != null:
			node.visible = false
	_mm_last_ms = NAN
	if restore_legacy and was_active and is_inside_tree():
		_queue_storyboard_redraw()


## 货架打包：按高度降序，每个图块外圈留 MM_ATLAS_PAD 像素复制边。
static func _mm_shelf_pack(items: Array, side: int) -> Array:
	var placements: Array = []
	var x := 0
	var y := 0
	var row_h := 0
	var pad := MM_ATLAS_PAD
	for item in items:
		var w: int = int(item["w"])
		var h: int = int(item["h"])
		var rw := w + pad * 2
		var rh := h + pad * 2
		if rw > side:
			return []
		if x + rw > side:
			x = 0
			y += row_h
			row_h = 0
		if y + rh > side:
			return []
		placements.append([int(item["slot"]), x, y, w, h])
		x += rw
		row_h = maxi(row_h, rh)
	return placements


## 后台线程：直接从磁盘解码整份故事板素材并合成图集，避免主线程同步 50ms+ 卡顿。
## 结果放进 static _mm_atlas_done[build_id]，主线程只做最后的 4096² 纹理上传。
static func _mm_build_atlas_worker(paths: PackedStringArray, build_id: int) -> void:
	var result := {"ok": false}
	var count := paths.size()
	if count > 0:
		var items: Array = []
		var images: Dictionary = {}
		for i in count:
			var full := String(paths[i])
			var img: Image = null
			if not full.is_empty() and FileAccess.file_exists(full):
				img = Image.load_from_file(ProjectSettings.globalize_path(full))
			if img == null or img.is_empty():
				continue
			var longest := maxi(img.get_width(), img.get_height())
			if longest > STORYBOARD_TEX_MAX:
				var ratio := float(STORYBOARD_TEX_MAX) / float(longest)
				img.resize(maxi(1, roundi(float(img.get_width()) * ratio)),
					maxi(1, roundi(float(img.get_height()) * ratio)), Image.INTERPOLATE_BILINEAR)
			if img.is_compressed():
				img.decompress()
			if img.get_format() != Image.FORMAT_RGBA8:
				img.convert(Image.FORMAT_RGBA8)
			var w := img.get_width()
			var h := img.get_height()
			if w <= 0 or h <= 0:
				continue
			items.append({"slot": i, "w": w, "h": h})
			images[i] = img
		if not items.is_empty():
			items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
				if int(a["h"]) != int(b["h"]):
					return int(a["h"]) > int(b["h"])
				return int(a["w"]) > int(b["w"]))
			var side := 0
			var placements: Array = []
			for candidate in [1024, 2048, MM_ATLAS_MAX]:
				placements = _mm_shelf_pack(items, candidate)
				if not placements.is_empty():
					side = candidate
					break
			if side > 0:
				var atlas := Image.create_empty(side, side, false, Image.FORMAT_RGBA8)
				if atlas != null and not atlas.is_empty():
					atlas.fill(Color(0, 0, 0, 0))
					var pad := MM_ATLAS_PAD
					var uv := PackedFloat32Array()
					uv.resize(count * 4)
					for p in placements:
						var slot: int = int(p[0])
						var ax: int = int(p[1])
						var ay: int = int(p[2])
						var w: int = int(p[3])
						var h: int = int(p[4])
						var img: Image = images[slot]
						var cx := ax + pad
						var cy := ay + pad
						atlas.blit_rect(img, Rect2i(0, 0, w, h), Vector2i(cx, cy))
						for k in pad:
							var top_y := cy - 1 - k
							var bot_y := cy + h + k
							var left_x := cx - 1 - k
							var right_x := cx + w + k
							atlas.blit_rect(img, Rect2i(0, 0, w, 1), Vector2i(cx, top_y))
							atlas.blit_rect(img, Rect2i(0, h - 1, w, 1), Vector2i(cx, bot_y))
							atlas.blit_rect(img, Rect2i(0, 0, 1, h), Vector2i(left_x, cy))
							atlas.blit_rect(img, Rect2i(w - 1, 0, 1, h), Vector2i(right_x, cy))
							atlas.blit_rect(img, Rect2i(0, 0, 1, 1), Vector2i(left_x, top_y))
							atlas.blit_rect(img, Rect2i(w - 1, 0, 1, 1), Vector2i(right_x, top_y))
							atlas.blit_rect(img, Rect2i(0, h - 1, 1, 1), Vector2i(left_x, bot_y))
							atlas.blit_rect(img, Rect2i(w - 1, h - 1, 1, 1), Vector2i(right_x, bot_y))
						var inv := 1.0 / float(side)
						uv[slot * 4] = float(cx) * inv
						uv[slot * 4 + 1] = float(cy) * inv
						uv[slot * 4 + 2] = float(w) * inv
						uv[slot * 4 + 3] = float(h) * inv
					result = {"ok": true, "image": atlas, "uv": uv, "side": side}
	_mm_atlas_mutex.lock()
	_mm_atlas_done[build_id] = result
	_mm_atlas_mutex.unlock()


func _mm_cancel_atlas_build() -> void:
	if _mm_atlas_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_mm_atlas_task)
		_mm_atlas_task = -1
	if _mm_atlas_build_id != 0:
		Preview3D._mm_atlas_mutex.lock()
		Preview3D._mm_atlas_done.erase(_mm_atlas_build_id)
		Preview3D._mm_atlas_mutex.unlock()
		_mm_atlas_build_id = 0


func _mm_start_atlas_build() -> void:
	_mm_cancel_atlas_build()
	_mm_atlas_ready = false
	_mm_atlas_failed = false
	_mm_atlas_failure_logged = false
	_mm_atlas_texture = null
	_mm_atlas_uv = PackedFloat32Array()
	if _sb_native_paths.is_empty():
		_mm_atlas_failed = true
		return
	var id := Preview3D._mm_atlas_next_id
	Preview3D._mm_atlas_next_id = id + 1
	_mm_atlas_build_id = id
	var paths := _sb_native_paths.duplicate()
	_mm_atlas_task = WorkerThreadPool.add_task(
		_mm_build_atlas_worker.bind(paths, id), false, "storyboard atlas build")


## 返回 1=图集就绪，0=后台仍在构建，-1=失败。
func _mm_poll_atlas_build() -> int:
	if _mm_atlas_ready:
		return 1
	if _mm_atlas_failed:
		return -1
	if _mm_atlas_task < 0:
		return 0
	if not WorkerThreadPool.is_task_completed(_mm_atlas_task):
		return 0
	WorkerThreadPool.wait_for_task_completion(_mm_atlas_task)
	_mm_atlas_task = -1
	var id := _mm_atlas_build_id
	_mm_atlas_build_id = 0
	var result: Dictionary = {}
	Preview3D._mm_atlas_mutex.lock()
	result = Preview3D._mm_atlas_done.get(id, {})
	Preview3D._mm_atlas_done.erase(id)
	Preview3D._mm_atlas_mutex.unlock()
	var image: Image = result.get("image", null) as Image
	var uv: PackedFloat32Array = result.get("uv", PackedFloat32Array())
	if not bool(result.get("ok", false)) or image == null or image.is_empty() or uv.is_empty() \
			or _storyboard == null or not _storyboard.set_atlas_uv(uv, id):
		_mm_atlas_failed = true
		return -1
	var texture := ImageTexture.create_from_image(image)
	if texture == null:
		_mm_atlas_failed = true
		return -1
	_mm_atlas_texture = texture
	_mm_atlas_uv = uv
	_mm_atlas_ready = true
	_mm_last_ms = NAN
	for key in _mm_nodes:
		var node := _mm_nodes[key] as MultiMeshInstance2D
		if node != null:
			(node.material as ShaderMaterial).set_shader_parameter("atlas_tex", texture)
	return 1


func _update_storyboard_mm(chart: Chart, beat: float, sb_ms: float = NAN) -> void:
	if not use_native_multimesh_storyboard:
		if _mm_active:
			_mm_deactivate(true)
		return
	if not show_storyboard or _storyboard == null or chart == null:
		if _mm_active:
			_mm_deactivate(false)
		return
	if _mm_nodes.is_empty():
		_mm_setup_nodes()
		if _mm_nodes.is_empty():
			return
	if not _storyboard.has_native_multimesh():
		if _mm_active:
			_mm_deactivate(true)
		return
	if _sb_native_tex_generation != _tex_generation:
		_refresh_storyboard_native_textures()
	var gen := _sb_native_tex_generation
	if not _mm_atlas_ready:
		if not _mm_atlas_failed and _mm_atlas_task < 0:
			_mm_start_atlas_build()
		# 后台仍在构建时继续走旧的原生 canvas 绘制，不阻塞主线程。
		var atlas_state := _mm_poll_atlas_build()
		if atlas_state < 0:
			if not _mm_atlas_failure_logged:
				_mm_atlas_failure_logged = true
				print("[storyboard] MultiMesh atlas failed; falling back to legacy canvas")
			if _mm_active:
				_mm_deactivate(true)
			return
		if atlas_state == 0:
			if _mm_active:
				_mm_deactivate(true)
			return
	var view_size := _storyboard_bg_clip.size if _storyboard_bg_clip != null else size
	if view_size.x <= 0.0 or view_size.y <= 0.0:
		return
	# 布局只跟视口尺寸走：缓存住，避免每帧建 Dictionary。
	if view_size != _mm_layout_view:
		_mm_layout_view = view_size
		_mm_layout_scale = view_size.y / Storyboard.FIELD_HEIGHT
		var field_center := Vector2(Storyboard.FIELD_WIDTH, Storyboard.FIELD_HEIGHT) * 0.5
		_mm_layout_offset = view_size * 0.5 - field_center * _mm_layout_scale
	var field_scale: float = _mm_layout_scale
	var offset: Vector2 = _mm_layout_offset
	var ms: float = sb_ms if not is_nan(sb_ms) else chart.timing.beat_to_chart_ms(beat) - chart.offset_ms
	var skip_bg: bool = not show_storyboard_background
	var field_w: float = Storyboard.FIELD_WIDTH_WIDE if (bool(chart.metadata.get("widescreen", false)) or _sb_wide_detected) else Storyboard.FIELD_WIDTH
	if _mm_active and ms == _mm_last_ms and gen == _mm_last_gen \
			and view_size == _mm_last_view and field_scale == _mm_last_scale \
			and offset == _mm_last_offset and skip_bg == _mm_last_skip_bg \
			and field_w == _mm_last_field_w:
		return
	var t0 := Time.get_ticks_usec()
	if not _mm_active:
		_mm_active = true
		# 清掉旧 canvas 命令；之后这个 CanvasItem 的 _draw 什么也不画。
		_queue_storyboard_redraw()
	if _mm_batch_supported:
		var res: PackedInt32Array = _mm_sampler.fill_multimeshes(_mm_mesh_list, ms,
			field_scale, offset, view_size, skip_bg)
		if res.is_empty():
			_mm_deactivate(true)
			return
		mm_fill_us += int(res[res.size() - 2])
		mm_apply_us += int(res[res.size() - 1])
		for i in MM_PASS_KEYS.size():
			if int(res[i]) > 0:
				var node: MultiMeshInstance2D = _mm_node_list[i] as MultiMeshInstance2D
				if node != null and not node.visible:
					node.visible = true
	else:
		for key in MM_PASS_KEYS:
			var node: MultiMeshInstance2D = _mm_nodes.get(key) as MultiMeshInstance2D
			var mm: MultiMesh = _mm_meshes.get(key) as MultiMesh
			if node == null or mm == null:
				continue
			var indices: PackedInt32Array = _mm_indices.get(key, PackedInt32Array())
			if indices.is_empty():
				if mm.visible_instance_count != 0:
					mm.visible_instance_count = 0
				continue
			var additive: bool = key.begins_with("add_")
			var cap: int = int(_mm_capacities.get(key, 0))
			if cap <= 0:
				cap = mini(indices.size(), 512)
				if cap <= 0:
					cap = 1
			var done := false
			for _attempt in 2:
				if mm.instance_count != cap:
					mm.visible_instance_count = 0
					mm.instance_count = cap
					_mm_capacities[key] = cap
				var t_fill := Time.get_ticks_usec()
				var fill_res: Dictionary = _storyboard.fill_multimesh(indices, ms, field_scale, offset,
					additive, view_size, cap, skip_bg)
				mm_fill_us += Time.get_ticks_usec() - t_fill
				var count := int(fill_res.get("count", -1))
				if count < 0:
					fill_res.clear()
					_mm_deactivate(true)
					return
				if bool(fill_res.get("overflow", false)):
					var needed := int(fill_res.get("needed", cap * 2))
					cap = maxi(needed, cap * 2)
					if cap > indices.size():
						cap = maxi(indices.size(), 1)
					fill_res.clear()
					continue
				if count > 0:
					var t_apply := Time.get_ticks_usec()
					mm.buffer = fill_res.get("buffer", PackedFloat32Array())
					mm.visible_instance_count = count
					mm_apply_us += Time.get_ticks_usec() - t_apply
					if not node.visible:
						node.visible = true
				elif mm.visible_instance_count != 0:
					mm.visible_instance_count = 0
				fill_res.clear()
				done = true
				break
			if not done:
				mm.visible_instance_count = 0
	_mm_last_ms = ms
	_mm_last_gen = gen
	_mm_last_view = view_size
	_mm_last_scale = field_scale
	_mm_last_offset = offset
	_mm_last_skip_bg = skip_bg
	_mm_last_field_w = field_w
	mm_update_us += Time.get_ticks_usec() - t0


## osu 的宽屏故事板是 854x480，普通的是 640x480；用错会让整张图右移 107 单位。
func _storyboard_field_width() -> float:
	var chart := get_chart()
	if chart != null and bool(chart.metadata.get("widescreen", false)):
		return Storyboard.FIELD_WIDTH_WIDE
	return Storyboard.FIELD_WIDTH_WIDE if _sb_wide_detected else Storyboard.FIELD_WIDTH


## 老谱面导入时没存 WidescreenStoryboard：按内容猜一次。
## 854 场的故事板一定有 x > 640 的元素（4:3 的不会超过 640）。
## 老谱面导入时没存 WidescreenStoryboard：按内容猜一次。
## 注意解析后的命令名是 move/x，不是文件里的 M/MX；只查大写字母会永远判成 4:3，
## 结果试玩按 640×480 裁、把宽屏故事板两侧切掉。
static func _detect_wide(board: Storyboard) -> bool:
	for sprite in board.sprites:
		if sprite.pos.x > 641.0 or sprite.pos.x < -1.0:
			return true
		for command in sprite.commands:
			if command.kind_name in ["move", "x"]:
				for side in [command.from, command.to]:
					if side.size() > 0 and (float(side[0]) > 641.0 or float(side[0]) < -1.0):
						return true
			# shortcut: 没有 WidescreenStoryboard 的旧谱只能猜。
			# 宽屏故事板用 2×2 白点 + V 拉到 427（=854 设计宽）；4:3 的会拉 320。
			if command.kind_name == "vector":
				for side in [command.from, command.to]:
					if side.size() > 0 and float(side[0]) > 400.0:
						return true
	return false


##
## Background/Fail/Pass 在判定环下面，用一层黑色遮罩；
## Foreground/Overlay 在判定环上面，加黑色遮罩会把环也一起压掉，
## 所以这三层改成把自身颜色乘暗（self_modulate），只影响故事板自己的像素。
func draw_storyboard_background(canvas: Control) -> void:
	var chart := get_chart()
	if chart == null:
		return
	_draw_storyboard_layers(canvas, chart, get_time_beat(), ["Video", "Background", "Fail", "Pass"], false)


## 背景层的加色元素（粒子 / 光晕）。
func draw_storyboard_additive_background(canvas: Control) -> void:
	var chart := get_chart()
	if chart == null:
		return
	_draw_storyboard_layers(canvas, chart, get_time_beat(), ["Video", "Background", "Fail", "Pass"], true)


## Foreground 层：故事板内部顺序在背景之上，仍低于判定环/音符/HUD。
func draw_storyboard_front(canvas: Control) -> void:
	var chart := get_chart()
	if chart == null:
		return
	_draw_storyboard_layers(canvas, chart, get_time_beat(), ["Foreground"], false)


## Overlay 层：故事板内部最上层，仍低于判定环/音符/HUD。
func draw_storyboard_overlay(canvas: Control) -> void:
	var chart := get_chart()
	if chart == null:
		return
	_draw_storyboard_layers(canvas, chart, get_time_beat(), ["Overlay"], false)


## 前景的加色元素。
func draw_storyboard_additive_front(canvas: Control) -> void:
	var chart := get_chart()
	if chart == null:
		return
	_draw_storyboard_layers(canvas, chart, get_time_beat(), ["Foreground", "Overlay"], true)


## osu! storyboard 图层：按图层名过滤后绘制。
func _draw_storyboard_layers(canvas: Control, chart: Chart, t: float, layers: Array, additive_only: bool = false) -> void:
	if not show_storyboard:
		return
	if _mm_active:
		# MultiMesh 路径：真正的绘制在子 MultiMeshInstance2D，CanvasItem 只清空旧命令。
		return
	_ensure_storyboard(chart)
	if _storyboard == null:
		return
	var skip_background := not show_storyboard_background
	var ms := chart.timing.beat_to_chart_ms(t) - chart.offset_ms
	var view_size := canvas.size
	# 原生直绘：每层一次 C++ 调用，求值/剔除/变换/贴图都在原生层。
	# 采样、分桶和逐 sprite 的 draw_* 只在扩展缺失或测试强制回退时执行。
	if _sb_native_draw:
		_refresh_storyboard_native_textures()
		var native_layout := _storyboard_layout(view_size)
		var native_ok := true
		for layer_name in layers:
			if skip_background and (layer_name == "Background" or layer_name == "Video"):
				continue
			var indices: PackedInt32Array = _sb_layer_indices.get(layer_name, PackedInt32Array())
			if indices.is_empty():
				continue
			var drew := _storyboard.draw_layer(canvas.get_canvas_item(), indices, ms,
				float(native_layout["scale"]), native_layout["offset"], additive_only, view_size)
			if drew < 0:
				native_ok = false
				break
		if native_ok:
			return
	if absf(ms - _sb_sample_ms) >= maxf(0.0001, _sb_sample_interval):
		_sb_sample_ms = ms
		# 热路径：State 对象原地复用，不再每帧给每个对象建 Dictionary。
		_sb_render_items = _storyboard.sample_flat(ms).states
		_sb_layer_items.clear()
		_sb_additive_layer_items.clear()
		for state: Storyboard.State in _sb_render_items:
			var target := _sb_additive_layer_items if state.additive else _sb_layer_items
			var key: String = state.layer
			if not target.has(key):
				target[key] = []
			(target[key] as Array).append(state)
	var layout := _storyboard_layout(view_size)
	var scale: float = layout["scale"]
	var offset: Vector2 = layout["offset"]
	var source: Dictionary = _sb_additive_layer_items if additive_only else _sb_layer_items
	for layer_name in layers:
		var group: Array = source.get(layer_name, [])
		if skip_background and (layer_name == "Background" or layer_name == "Video"):
			continue
		for state: Storyboard.State in group:
			var full: String = _storyboard_asset_path(state.path)
			var texture: Texture2D = storyboard_texture(full, false)
			if texture == null:
				continue
			var sprite_size := Vector2(texture.get_width(), texture.get_height())
			var anchor := _storyboard_anchor(state.origin, sprite_size)
			var pos: Vector2 = offset + state.pos * scale
			var sprite_scale: Vector2 = state.scale * scale * float(_tex_boost.get(full, 1.0))
			var rotation := deg_to_rad(state.rotation)
			# 屏幕外的 sprite 直接丢掉：storyboard 里数百张图会一直“可见”，
			# 大部分已经被 M 命令挪出画面，不剔除的话每帧白画几百次。
			if not storyboard_sprite_intersects(view_size, pos, sprite_size, anchor, sprite_scale, rotation):
				continue
			var colour := storyboard_item_colour(state.colour, state.alpha, state.additive, sprite_size, sprite_scale, view_size)
			canvas.draw_set_transform(pos, rotation, sprite_scale)
			canvas.draw_texture(texture, -anchor, colour)
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


static func storyboard_sprite_intersects(view: Vector2, pos: Vector2, sprite_size: Vector2, anchor: Vector2, scale: Vector2, rotation: float) -> bool:
	var center: Vector2 = pos + ((sprite_size * 0.5 - anchor) * scale).rotated(rotation)
	var radius: float = (sprite_size * scale).length() * 0.5 + 4.0
	return Rect2(Vector2.ZERO, view).grow(radius).has_point(center)

## 故事板对象的最终颜色（画布和预览必须共用这一份，否则两边观感对不上）。
## osu 里 P,A 是真正的加色；这里统一压到 35%，否则几百张全屏图叠加会把画面刷白。
## shortcut: 加色统一 0.35 增益，osu 精确混合后再调；等有人反馈“闪光不够亮”再改。
static func storyboard_item_colour(base: Color, alpha: float, additive: bool,
		sprite_size: Vector2, sprite_scale: Vector2, canvas_size: Vector2) -> Color:
	var colour := base
	if colour.r > 0.94 and colour.g > 0.94 and colour.b > 0.94:
		# 2x2 的白点放大铺满屏幕：原本是纯白遮罩，按纯白画会在转场时刺眼。
		if sprite_size.x * sprite_size.y <= 16.0 and sprite_scale.x > canvas_size.x * 0.5:
			colour = Color(0.0, 0.0, 0.0, colour.a)
	colour.a = clampf(alpha, 0.0, 1.0) * colour.a
	if additive:
		colour.a *= 0.35
	return colour


static func _storyboard_anchor(origin: int, sprite_size: Vector2) -> Vector2:
	match origin:
		0:
			return Vector2.ZERO
		1:
			return Vector2(sprite_size.x * 0.5, 0.0)
		2:
			return Vector2(sprite_size.x, 0.0)
		3:
			return Vector2(0.0, sprite_size.y * 0.5)
		4:
			return sprite_size * 0.5
		5:
			return Vector2(sprite_size.x, sprite_size.y * 0.5)
		6:
			return Vector2(0.0, sprite_size.y)
		7:
			return Vector2(sprite_size.x * 0.5, sprite_size.y)
		8:
			return sprite_size
	return Vector2.ZERO


func _draw_flat_stage(canvas: Control, chart: Chart, t: float) -> void:
	var affine := _screen_affine()
	# 装饰不跟着判定环放大，换算回设计半径再投影。
	var decor := 1.0 / PLAY_RING_SCALE
	for radius in [360.0 * decor, 420.0 * decor, 620.0 * decor]:
		var points := PackedVector2Array()
		for i in 97:
			var a := TAU * float(i) / 96.0
			points.append(_affine_point(Vector2(cos(a), sin(a)) * radius, affine))
		if points.size() > 1:
			canvas.draw_polyline(points, Color(0.56, 0.62, 0.72, 0.08), 1.0, false)
	for angle in [-135.0, -45.0, 45.0, 135.0]:
		var a := deg_to_rad(angle)
		for offset in [-2.0, 2.0]:
			var normal: Vector2 = Vector2(-sin(a), cos(a)) * offset
			var p0 := _affine_point(Vector2(cos(a), sin(a)) * 520.0 * decor + normal, affine)
			var p1 := _affine_point(Vector2(cos(a), sin(a)) * 590.0 * decor + normal, affine)
			canvas.draw_line(p0, p1, Color(0.56, 0.62, 0.72, 0.10), 1.0, false)


func _draw_flat_ring(canvas: Control, chart: Chart, t: float) -> void:
	var ring := _frame_for(chart, t).sample_ring(192)
	var points: PackedVector2Array = ring[0]
	var gaps: PackedByteArray = ring[1]
	var jline := jline_state(chart, t)
	var main_color := Color(0.55, 0.60, 0.70, 0.95)
	var glow_color := Color(0.37, 0.85, 0.81, 0.10)
	var main_width := RING_WIDTH
	var glow_width := GLOW_WIDTH
	if bool(jline.get("active", false)):
		var color: Color = jline.get("color", Color.WHITE)
		var alpha := clampf(float(jline.get("alpha", 1.0)), 0.0, 1.0)
		main_color = Color(color.r, color.g, color.b, 0.95 * alpha)
		glow_color = Color(color.r, color.g, color.b, 0.16 * alpha)
		main_width = clampf(float(jline.get("width", RING_WIDTH)), 0.5, 24.0)
		glow_width = maxf(GLOW_WIDTH, main_width * 3.0 + float(jline.get("expand", 0.0)) * 24.0)
	var run := PackedVector2Array()
	var projected := _project_design_points_keep(points)
	for i in points.size():
		var point := projected[i] if i < projected.size() else Vector2.INF
		if gaps[i] != 0 or not _valid_point(point):
			if run.size() > 1:
				_draw_flat_ring_run(canvas, run, glow_color, glow_width, main_color, main_width)
			run = PackedVector2Array()
			continue
		run.append(point)
	if run.size() > 1:
		_draw_flat_ring_run(canvas, run, glow_color, glow_width, main_color, main_width)


func _draw_flat_ring_run(canvas: Control, run: PackedVector2Array, glow_color: Color,
		glow_width: float, main_color: Color, main_width: float) -> void:
	_aa_stack(canvas, run, PackedFloat64Array([glow_width, main_width, 1.0]),
		PackedColorArray([glow_color, main_color, Color(1, 1, 1, 0.18)]))


## 轨道光效：悬停弱光、按住强光都连续跟随光标；每次新输入只在按下的角度闪一下。
## 没有径向线，也没有贴环描边。
func _draw_track_hover(canvas: Control, chart: Chart, t: float) -> void:
	_wedge_pts.clear()
	_wedge_cols.clear()
	_wedge_idx.clear()
	var affine := _screen_affine()
	var center: Vector2 = affine[0]
	if not _valid_point(center):
		return
	var cyan := UITheme.CYAN
	var angle := _track_last_angle
	if _track_hover_fade > 0.001 and not is_nan(angle):
		var body := cyan.lightened(0.16) if track_pressed else cyan
		_track_fill_soft_wedge(canvas, chart, t, center, angle, TRACK_GLOW_SPAN,
			body, TRACK_HOVER_ALPHA * _track_hover_fade)
	for flash in _track_press_flashes:
		var fade := 1.0 - clampf(float(flash["age"]) / TRACK_FLASH_SEC, 0.0, 1.0)
		_track_fill_soft_wedge(canvas, chart, t, center, float(flash["angle"]), TRACK_GLOW_SPAN,
			Color(0.82, 1.0, 0.96), TRACK_PRESS_ALPHA * fade * fade)
	# 按住期间强光跟着光标；松开后只剩悬停弱光。
	if track_pressed and _track_hover_fade > 0.001 and not is_nan(angle):
		_track_fill_soft_wedge(canvas, chart, t, center, angle, TRACK_GLOW_SPAN,
			Color(0.82, 1.0, 0.96), TRACK_PRESS_ALPHA * _track_hover_fade)
	# 命中脉冲：只用轨道本体闪一下，判定环扇形仍由 _draw_track_hits 画。
	for light in _track_hits:
		var age := float(light.get("age", 0.0))
		var pulse_width := float(light.get("width", 0.0))
		if age >= TRACK_PULSE_SEC or pulse_width <= 0.05:
			continue
		var pulse_alpha := TRACK_PULSE_ALPHA * track_pulse_envelope(age)
		if pulse_alpha <= 0.001:
			continue
		var color: Color = light["color"]
		_track_fill_soft_wedge(canvas, chart, t, center, float(light["angle"]), pulse_width,
			color, pulse_alpha)
	if track_particles:
		_draw_track_sparks(canvas, chart, t)
	if not _wedge_pts.is_empty():
		RenderingServer.canvas_item_add_triangle_array(canvas.get_canvas_item(),
			_wedge_idx, _wedge_pts, _wedge_cols)


## 命中脉冲：30ms attack，之后 ease-out 到 0。
static func track_pulse_envelope(age: float) -> float:
	if age <= 0.0:
		return 0.0
	var attack := clampf(age / TRACK_PULSE_ATTACK_SEC, 0.0, 1.0)
	var decay := 1.0 - ease_out_cubic(clampf(
		(age - TRACK_PULSE_ATTACK_SEC) / maxf(0.001, TRACK_PULSE_SEC - TRACK_PULSE_ATTACK_SEC),
		0.0, 1.0))
	return attack * decay


## 柔光带：只取判定环外侧一段，内缘和外缘都靠 alpha 过渡；角度两侧按余弦衰减。
## 遇到红区/缺口自动断开，不画任何硬边。
func _track_fill_soft_wedge(canvas: Control, chart: Chart, t: float, center: Vector2,
		angle_deg: float, span_deg: float, color: Color, alpha: float) -> void:
	if alpha <= 0.001:
		return
	var half := deg_to_rad(clampf(span_deg, 1.0, 359.0) * 0.5)
	var base := deg_to_rad(angle_deg)
	var samples := maxi(14, int(span_deg / 3.0))
	var points := PackedVector2Array()
	var colors := PackedColorArray()
	if chart != null and _native_camera_ok():
		_fx_ring_table(chart, t)
		if not _fx_table_points.is_empty():
			var polys := NativeDraw.wedges(_fx_table_points, _fx_table_gaps, angle_deg, span_deg,
				samples, 1.005, TRACK_GLOW_INNER, color, alpha, _ring_root.transform,
				_camera.get_camera_transform(), _camera.get_camera_projection(),
				_camera.get_viewport().get_visible_rect().size)
			if not polys.is_empty():
				for poly in polys:
					_queue_track_poly(poly["points"], poly["colors"])
				return
	var projected := PackedVector2Array()
	if _camera != null and _camera.is_inside_tree():
		_fx_ring_table(chart, t)
		var angles := PackedFloat64Array()
		var scales := PackedFloat64Array()
		angles.resize(samples + 1)
		scales.resize(samples + 1)
		for i in samples + 1:
			var q := float(i) / float(samples) * 2.0 - 1.0
			angles[i] = rad_to_deg(base + q * half)
			scales[i] = 1.005
		projected = NativeDraw.project_ring(_fx_table_points, _fx_table_gaps, angles, scales,
			_ring_root.transform, _camera.get_camera_transform(), _camera.get_camera_projection(),
			_camera.get_viewport().get_visible_rect().size)
	for i in samples + 1:
		var q := float(i) / float(samples) * 2.0 - 1.0
		var p: Vector2
		if projected.size() == samples + 1:
			p = projected[i]
		else:
			var ring := _fx_ring_point(chart, rad_to_deg(base + q * half), t)
			p = project_design(ring * 1.005) if ring != Vector2.INF else Vector2.INF
		if not _valid_point(p):
			_flush_track_polygon(canvas, center, points, colors)
			points.clear()
			colors.clear()
			continue
		var envelope := pow(maxf(0.0, cos(q * PI * 0.5)), 1.5)
		points.append(p)
		colors.append(Color(color.r, color.g, color.b, alpha * envelope))
	_flush_track_polygon(canvas, center, points, colors)


## 当前实现只建一个多边形（外缘正向 + 内缘反向），不再为每条光带另建
## inner/color 数组再拼一次；顶点顺序与原来的 draw_polygon 完全一致。
## 注意：内缘会追加到入参，调用方 flush 后要 clear 才能复用。


func _flush_track_polygon(_canvas: Control, center: Vector2,
		points: PackedVector2Array, colors: PackedColorArray) -> void:
	var count := points.size()
	if count < 2:
		return
	assert(count == colors.size())
	for i in range(count - 1, -1, -1):
		var c := colors[i]
		points.append(center + (points[i] - center) * TRACK_GLOW_INNER)
		colors.append(Color(c.r, c.g, c.b, 0.0))
	_queue_track_poly(points, colors)


## 外缘正向 + 内缘反向的多边形，按条带直接生成三角形：省掉 draw_polygon 的
## 每次耳切三角化，并把整帧所有光带合成一次提交。
func _queue_track_poly(points: PackedVector2Array, colors: PackedColorArray) -> void:
	var count := points.size()
	if count < 4 or count % 2 != 0:
		return
	var half := count / 2
	var base := _wedge_pts.size()
	_wedge_pts.append_array(points)
	_wedge_cols.append_array(colors)
	for i in half - 1:
		var outer0 := base + i
		var outer1 := base + i + 1
		var inner1 := base + count - 2 - i
		var inner0 := base + count - 1 - i
		_wedge_idx.append(outer0)
		_wedge_idx.append(outer1)
		_wedge_idx.append(inner1)
		_wedge_idx.append(outer0)
		_wedge_idx.append(inner1)
		_wedge_idx.append(inner0)


## 光标角度：只在光标可见时有效；同时记住最后一个有效角度，供绘制使用。
func _track_cursor_angle() -> float:
	if not custom_cursor_visible or not mouse_inside:
		return NAN
	if _track_angle_cache_ok and mouse_screen == _track_angle_mouse \
			and _last_view_key == _track_angle_view_key \
			and _last_fit_key == _track_angle_fit_key \
			and size == _track_angle_size and _max_design_radius == _track_angle_radius \
			and playtest_mode == _track_angle_playtest:
		return _track_last_angle
	var angle := _design_angle_at(mouse_screen, _screen_affine())
	if is_nan(angle):
		_track_angle_cache_ok = false
		return NAN
	_track_last_angle = fposmod(rad_to_deg(angle), 360.0)
	_track_angle_cache_ok = true
	_track_angle_mouse = mouse_screen
	_track_angle_view_key = _last_view_key
	_track_angle_fit_key = _last_fit_key
	_track_angle_size = size
	_track_angle_radius = _max_design_radius
	_track_angle_playtest = playtest_mode
	return _track_last_angle


## 每次新输入在按下的角度闪一下，并爆一簇火花；后续移动不会拖走这簇火花。
func pulse_track_press(angle_deg: float) -> void:
	if not track_glow:
		return
	var angle := angle_deg
	if is_nan(angle):
		angle = _track_last_angle
	if is_nan(angle):
		return
	angle = fposmod(angle, 360.0)
	_track_press_flashes.append({"angle": angle, "age": 0.0})
	# shortcut: 最多保留 12 个闪光，更密集的输入只留最近 12 个；火花仍逐个生成。
	while _track_press_flashes.size() > 12:
		_track_press_flashes.pop_front()
	if track_particles:
		for i in TRACK_PARTICLE_BURST:
			_spawn_track_spark(angle, TRACK_GLOW_SPAN, Color(0.82, 1.0, 0.96))
	_invalidate_layers(["track"])


## 粒子层：火花按环平面角度/半径存，每帧只推进和淘汰，投影在绘制时做。
func _update_track_particles(chart: Chart, delta: float) -> void:
	for i in range(_track_sparks.size() - 1, -1, -1):
		var spark := _track_sparks[i]
		spark.age += delta
		spark.radius -= spark.drift * delta
		if spark.age >= spark.life or spark.radius < 0.05:
			_track_sparks.remove_at(i)
	if not track_pressed:
		return
	var angle := _track_cursor_angle()
	if is_nan(angle):
		angle = _track_last_angle
	if is_nan(angle):
		return
	_track_spark_carry += TRACK_PARTICLE_RATE * delta
	while _track_spark_carry >= 1.0:
		_track_spark_carry -= 1.0
		_spawn_track_spark(angle, TRACK_GLOW_SPAN, Color(0.82, 1.0, 0.96))


func _spawn_track_spark(angle: float, width: float, color: Color) -> void:
	if _track_sparks.size() >= TRACK_PARTICLE_BUDGET:
		_track_sparks.pop_front()
	var spread := clampf(width, 4.0, 60.0) * 0.5
	var spark := TrackSpark.new()
	spark.angle = fposmod(angle + _track_rng.randf_range(-spread, spread), 360.0)
	spark.radius = _track_rng.randf_range(0.55, 0.98)
	spark.drift = _track_rng.randf_range(0.25, 0.7)
	spark.size = _track_rng.randf_range(1.2, 3.2)
	spark.life = TRACK_PARTICLE_LIFE * _track_rng.randf_range(0.6, 1.0)
	spark.color = color
	_track_sparks.append(spark)


## 粒子层只画火花；轨道光带统一由 _draw_track_hover 画，避免重复。
## 火花合成一次提交：一帧几百个 draw_circle 在密集段落里就是帧时间尖峰。
func _draw_track_sparks(canvas: Control, chart: Chart, t: float) -> void:
	if _track_sparks.is_empty():
		return
	assert(SPARK_OCTAGON.size() == 8)
	var count := _track_sparks.size()
	# 每个火花都要查一次边界表 + 透视投影，再铺 8 个角；逐点搬到原生层一次提交。
	if _camera != null and _camera.is_inside_tree():
		_fx_ring_table(chart, t)
		var angles := PackedFloat64Array()
		var radii := PackedFloat64Array()
		var sizes := PackedFloat64Array()
		var ages := PackedFloat64Array()
		var lives := PackedFloat64Array()
		var colors := PackedColorArray()
		angles.resize(count)
		radii.resize(count)
		sizes.resize(count)
		ages.resize(count)
		lives.resize(count)
		colors.resize(count)
		for i in count:
			var spark := _track_sparks[i]
			angles[i] = spark.angle
			radii[i] = spark.radius
			sizes[i] = spark.size
			ages[i] = spark.age
			lives[i] = spark.life
			colors[i] = spark.color
		var native := NativeDraw.sparks(_fx_table_points, _fx_table_gaps, angles, radii, sizes,
			ages, lives, colors, PackedVector2Array(SPARK_OCTAGON), _ring_root.transform,
			_camera.get_camera_transform(), _camera.get_camera_projection(),
			_camera.get_viewport().get_visible_rect().size)
		if not native.is_empty():
			var points: PackedVector2Array = native["points"]
			if not points.is_empty():
				RenderingServer.canvas_item_add_triangle_array(canvas.get_canvas_item(),
					native["indices"], points, native["colors"])
			return
	var verts := PackedVector2Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	verts.resize(count * 8)
	colors.resize(count * 8)
	indices.resize(count * 18)
	var v := 0
	var idx := 0
	for spark in _track_sparks:
		var design := _fx_ring_point(chart, spark.angle, t)
		if design == Vector2.INF:
			continue
		var p := project_design(design * spark.radius)
		if not _valid_point(p):
			continue
		var fade := 1.0 - spark.age / maxf(0.001, spark.life)
		var tint := Color(spark.color.r, spark.color.g, spark.color.b, fade * 0.85)
		var r := spark.size
		var base := v
		for corner in SPARK_OCTAGON:
			verts[v] = p + corner * r
			colors[v] = tint
			v += 1
		# 八边形 = 6 个三角形；索引直接写进预分配数组，避免每个火花新建一个 PackedInt32Array。
		for k in 6:
			indices[idx] = base
			indices[idx + 1] = base + k + 1
			indices[idx + 2] = base + k + 2
			idx += 3
	if v == 0:
		return
	verts.resize(v)
	colors.resize(v)
	indices.resize(idx)
	RenderingServer.canvas_item_add_triangle_array(canvas.get_canvas_item(), indices, verts, colors)


## 屏幕点反算成环平面角度：用当前相机/倾斜的仿射轴，鼠标在环外也能算。
static func _design_angle_at(screen: Vector2, affine: Array) -> float:
	var center: Vector2 = affine[0]
	var x_axis: Vector2 = affine[1]
	var y_axis: Vector2 = affine[2]
	var p := screen - center
	var det := x_axis.x * y_axis.y - x_axis.y * y_axis.x
	if absf(det) < 0.000001:
		return NAN
	var u := (p.x * y_axis.y - p.y * y_axis.x) / det
	var v := (x_axis.x * p.y - x_axis.y * p.x) / det
	return atan2(v, u)


func _draw_bezel(canvas: Control, chart: Chart, t: float) -> void:
	var affine := _screen_affine()
	var center: Vector2 = affine[0]
	if not _valid_point(center):
		return
	var points := PackedVector2Array()
	var offsets := PackedInt32Array()
	var widths := PackedFloat64Array()
	var colors := PackedColorArray()
	for radius in [470.0, 474.0, 478.0, 482.0]:
		var ring := NativeDraw.affine_arc(center, affine[1], affine[2], radius, 0.0, TAU, 96)
		if ring.is_empty():
			ring = PackedVector2Array()
			for i in 97:
				var angle := TAU * float(i) / 96.0
				ring.append(_affine_point(Vector2(cos(angle), sin(angle)) * radius, affine))
		if ring.size() > 1:
			offsets.append(points.size())
			offsets.append(points.size() + ring.size())
			points.append_array(ring)
			widths.append(1.0)
			colors.append(Color(1, 1, 1, 0.09))
	# 四圈装饰环合成一次提交（原来每圈一条 AA 折线 = 3 个 draw）。
	_aa_batch(canvas, points, offsets, widths, colors)
	_draw_affine_arcs(canvas, affine, [[20.0, 44.0], [137.0, 160.0]], 466.0, Color(UITheme.AMBER.r, UITheme.AMBER.g, UITheme.AMBER.b, 0.82), 1.8)
	_draw_affine_arcs(canvas, affine, [[-40.5, -10.0], [-4.0, 44.0], [138.0, 168.0], [174.0, 204.0], [210.0, 234.0]], 505.0, Color(1, 1, 1, 0.92), 9.8)
	for angle in [-101.0, -162.0, -37.0, 29.0, 141.0]:
		var a := deg_to_rad(angle)
		var p := _affine_point(Vector2(cos(a), sin(a)) * 462.0, affine)
		var outward := (_affine_point(Vector2(cos(a), sin(a)) * 470.0, affine) - p).normalized()
		var side := Vector2(-outward.y, outward.x) * 6.0
		canvas.draw_colored_polygon(PackedVector2Array([p + side, p - side, p + outward * 12.0]), Color(UITheme.ACCENT.r, UITheme.ACCENT.g, UITheme.ACCENT.b, 0.8))


func _draw_affine_arcs(canvas: Control, affine: Array, segments: Array, radius: float, color: Color, width: float) -> void:
	for segment in segments:
		var a0 := deg_to_rad(float(segment[0]))
		var a1 := deg_to_rad(float(segment[1]))
		var steps := maxi(8, int(absf(a1 - a0) * 18.0))
		var points := NativeDraw.affine_arc(affine[0], affine[1], affine[2], radius, a0, a1 - a0, steps)
		if points.is_empty():
			points = PackedVector2Array()
			for i in steps + 1:
				var a := a0 + (a1 - a0) * float(i) / float(steps)
				points.append(_affine_point(Vector2(cos(a), sin(a)) * radius, affine))
		if points.size() > 1:
			canvas.draw_polyline(points, color, width, false)


## Seek 的半径比例：和 Tap/Bell 共用 SPAWN_LENGTH_RATIO → 1 的下落曲线，
## 所以「出生点 / 到环时刻」与其它音符一致，不再是一整段最大半径。
static func seek_grow_scale(progress: float) -> float:
	return lerpf(Note.SPAWN_LENGTH_RATIO, 1.0, clampf(progress, 0.0, 1.0))


## x = 外沿半径，y = 内沿半径，z = 不透明度。Limit 在结束拍瞬间消失，没有退场动画。
static func limit_visual_state(approach: float) -> Vector3:
	var advance: float = smoothstep(0.0, 1.0, approach)
	var outer: float = lerpf(0.38, 1.0, advance)
	var depth: float = lerpf(0.025, 1.0 - LIMIT_INNER_SCALE, smoothstep(0.22, 1.0, approach))
	return Vector3(outer, outer - depth, smoothstep(0.0, 0.46, approach))


func _draw_red_regions(target: Control, chart: Chart, t: float) -> void:
	if chart.regions.is_empty():
		return
	var now_ms: float = chart.timing.beat_to_chart_ms(t)
	# 红区大多还在很远的将来，progress 为 0 时一个图元都不画。先按拍号把它们挡掉：
	# 否则每帧要为谱里全部 350 个区域各算一次 approach（实测 0.95ms）。
	var travel_ms: float = _pre_read_ms(chart)
	var horizon_ms: float = now_ms + travel_ms
	var canvas := _draw_sink("limit", target)
	for region in chart.regions:
		if t >= region.end_beat:
			continue
		var progress := 1.0
		if t < region.start_beat:
			var start_ms: float = chart.timing.beat_to_chart_ms(region.start_beat)
			if start_ms > horizon_ms:
				continue
			progress = clampf((now_ms - start_ms + travel_ms) / travel_ms, 0.0, 1.0)
		var state: Vector3 = limit_visual_state(progress)
		if state.z <= 0.001:
			continue
		_draw_limit_wall(canvas, region, t, state, smoothstep(0.78, 1.0, progress))
	canvas.flush()


func _draw_limit_wall(canvas: DrawSink, region: Region, beat: float, state: Vector3, warning: float) -> void:
	var chart := get_chart()
	var width: float = clampf(region.width, 0.1, 360.0)
	var steps: int = clampi(ceili(width / 6.0), 4, 60)
	var first_angle: float = region.angle - width * 0.5
	var bevel_scale: float = lerpf(state.x, state.y, 0.17)
	if _ring_arc_ready(chart, beat):
		var outer_runs := _ring_arc_runs(chart, beat, first_angle, width, steps, state.x, 1.0, true)
		var bevel_runs := _ring_arc_runs(chart, beat, first_angle, width, steps, bevel_scale, 1.0, true)
		var inner_runs := _ring_arc_runs(chart, beat, first_angle, width, steps, state.y, 1.0, true)
		if outer_runs.size() == bevel_runs.size() and outer_runs.size() == inner_runs.size():
			for i in outer_runs.size():
				_draw_limit_wall_run(canvas, outer_runs[i], bevel_runs[i], inner_runs[i], state.z, warning)
			return
	var outer: PackedVector2Array = PackedVector2Array()
	var bevel: PackedVector2Array = PackedVector2Array()
	var inner: PackedVector2Array = PackedVector2Array()
	for i in steps + 1:
		var angle: float = first_angle + width * float(i) / float(steps)
		var edge: Vector2 = _arc_point_scaled(angle, beat, state.x)
		var lip: Vector2 = _arc_point_scaled(angle, beat, bevel_scale)
		var back: Vector2 = _arc_point_scaled(angle, beat, state.y)
		if not (_valid_point(edge) and _valid_point(lip) and _valid_point(back)):
			_draw_limit_wall_run(canvas, outer, bevel, inner, state.z, warning)
			outer.clear()
			bevel.clear()
			inner.clear()
			continue
		outer.append(edge)
		bevel.append(lip)
		inner.append(back)
		# Keep polygons open on near-full-circle regions, sharing the cut sample.
		if i == (steps >> 1) and width > 180.0:
			_draw_limit_wall_run(canvas, outer, bevel, inner, state.z, warning)
			outer = PackedVector2Array([edge])
			bevel = PackedVector2Array([lip])
			inner = PackedVector2Array([back])
	_draw_limit_wall_run(canvas, outer, bevel, inner, state.z, warning)


func _draw_limit_wall_run(canvas: DrawSink, outer: PackedVector2Array, bevel: PackedVector2Array, inner: PackedVector2Array, alpha: float, warning: float) -> void:
	if outer.size() < 2:
		return
	var size: float = _note_scale()
	# 配色：外沿是热的警示珊瑚红，墙体向圆心沉成深酒红并变透，
	# 这样红区又不抢音符，又比一整块实心红更立体。
	# 两条带分别覆盖 bevel→inner 和 outer→bevel；外层原有的警示斜纹已删。
	var body := Color(1, 1, 1, alpha)
	if not canvas.pairs(bevel, inner, "limit_inner", body):
		canvas.flush()
		NoteBand.draw_pairs(canvas.direct(), bevel, inner, NoteSkin.limit_body_inner(), body)
	if not canvas.pairs(outer, bevel, "limit_outer", body):
		canvas.flush()
		NoteBand.draw_pairs(canvas.direct(), outer, bevel, NoteSkin.limit_body_outer(), body)
	# 外沿/内沿的描边按原顺序攒成一批：一段三点集，四条 AA 描边一次提交。
	# offsets 每两条一组（首、尾），所以下面每条描边两行。
	# shortcut: 三条弧由同一份 steps 生成、长度必然相同，取 min 只是防御性写法。
	var count := mini(outer.size(), mini(bevel.size(), inner.size()))
	var points := PackedVector2Array()
	points.append_array(outer.slice(0, count))
	points.append_array(bevel.slice(0, count))
	points.append_array(inner.slice(0, count))
	var offsets := PackedInt32Array()
	var widths := PackedFloat64Array()
	var colors := PackedColorArray()
	if warning > 0.01:
		# The inset rim still identifies the hazard while Seek shares the judgment line.
		offsets.append_array(PackedInt32Array([count, count * 2]))
		widths.append(2.4 * size)
		colors.append(Color(1.0, 0.46, 0.54, 0.80 * alpha * warning))
		offsets.append_array(PackedInt32Array([count * 2, count * 3]))
		widths.append(1.5 * size)
		colors.append(Color(0.90, 0.18, 0.24, 0.46 * alpha * warning))
	if note_glow:
		offsets.append_array(PackedInt32Array([0, count]))
		widths.append(9.0 * size)
		colors.append(Color(0.95, 0.14, 0.24, 0.16 * alpha))
	offsets.append_array(PackedInt32Array([0, count]))
	widths.append(2.0 * size)
	colors.append(Color(1.0, 0.68, 0.76, 0.92 * alpha))
	offsets.append_array(PackedInt32Array([count * 2, count * 3]))
	widths.append(1.2 * size)
	colors.append(Color(0.92, 0.20, 0.26, 0.32 * alpha))
	_aa_batch(canvas, points, offsets, widths, colors)


## 红区激活期间的判定多边形（外弧 + 内弧）。
func red_region_polygon(region: Region, beat: float) -> PackedVector2Array:
	var outer := _arc_points_scaled(region.angle, region.width, beat, 40, 1.0)
	var inner := _arc_points_scaled(region.angle, region.width, beat, 40, LIMIT_INNER_SCALE)
	if outer.size() < 2 or inner.size() < 2:
		return PackedVector2Array()
	var polygon := PackedVector2Array()
	for point in outer:
		polygon.append(point)
	for i in range(inner.size() - 1, -1, -1):
		polygon.append(inner[i])
	return polygon


func _arc_points_scaled(angle: float, width: float, beat: float, steps: int, scale: float) -> PackedVector2Array:
	var points := PackedVector2Array()
	var safe_width := clampf(width, 0.1, 360.0)
	var count := maxi(steps, 4)
	for i in count + 1:
		var a := angle - safe_width * 0.5 + safe_width * float(i) / float(count)
		var p := _arc_point_scaled(a, beat, scale)
		if _valid_point(p):
			points.append(p)
	return points


func _arc_point_scaled(angle: float, beat: float, scale: float) -> Vector2:
	var data := _boundary_point(get_chart(), fposmod(angle, 360.0) / 360.0, beat)
	if bool(data.get("gap", false)):
		return Vector2(INF, INF)
	return project_design((data.point as Vector2) * scale)


func _pick_visual_node(screen_position: Vector2) -> int:
	if _app == null:
		return -1
	var note: Note = _app.get_selected_note()
	if note == null or note.type not in ["path", "hold"]:
		return -1
	var chart := get_chart()
	if chart == null:
		return -1
	var t := get_time_beat()
	if note.type == "hold":
		for i in note.visual_pts.size():
			var point: Dictionary = note.visual_pts[i]
			var p := _hold_node_screen(chart, note, float(point.get("db", 0.0)), float(point.get("da", 0.0)), t)
			if _valid_point(p) and p.distance_to(screen_position) <= 12.0:
				return i
		return -1
	for i in note.trace_pts.size():
		var point: Dictionary = note.trace_pts[i]
		var local := Vector2(float(point.get("x", 0.0)), float(point.get("y", 0.0)))
		var p := _path_local_screen(chart, local, t)
		if _valid_point(p) and p.distance_to(screen_position) <= 12.0:
			return i
	# 中间设计判定点用轨迹时间定位，单独编号排在平面点之后。
	for i in note.visual_pts.size():
		var point: Dictionary = note.visual_pts[i]
		var p := _path_screen_point(chart, note, float(point.get("db", 0.0)), t)
		if _valid_point(p) and p.distance_to(screen_position) <= 10.0:
			return note.trace_pts.size() + i
	return -1


## 音符最终颜色：单音符覆盖 > 配色组 > 类型默认；预览与试玩共用同一条路径。
func _note_tint(note: Note, fallback: Color) -> Color:
	var chart := get_chart()
	return note.resolved_color(chart, fallback)


func _invalidate_path_index() -> void:
	_indexed_path_chart = null
	_indexed_path_roots = []
	_path_index.clear()
	_path_prefix_end.clear()
	_path_strokes.clear()
	_path_overlap_samples.clear()
	_overlap_paths.clear()
	_overlap_any = false


func _update_path_index(chart: Chart) -> void:
	var roots: Array[Note] = chart.path_roots()
	var stamp := chart.note_version
	if chart == _indexed_path_chart and stamp == _indexed_path_version and is_same(roots, _indexed_path_roots):
		return
	_invalidate_path_index()
	_path_local_cache.clear()
	_indexed_path_chart = chart
	_indexed_path_version = stamp
	_indexed_path_roots = roots
	var by_id := chart.notes_by_id()
	for root in roots:
		var entry := VisiblePath.new()
		var part: Note = root
		var seen := {}
		while part != null and not seen.has(part.id):
			seen[part.id] = true
			entry.parts.append(part)
			entry.first_beat = minf(entry.first_beat, part.beat)
			entry.last_beat = maxf(entry.last_beat,
				part.end_beat + path_visible_past_beats(chart.timing.bpm_at(part.end_beat)))
			part = by_id.get(part.path_next_id) if part.path_next_id >= 0 else null
		if entry.parts.size() == 1:
			entry.note = root
		_path_index.append(entry)
	_path_index.sort_custom(func(a: VisiblePath, b: VisiblePath) -> bool: return a.first_beat < b.first_beat)
	var latest_end: float = -INF
	for entry in _path_index:
		latest_end = maxf(latest_end, entry.last_beat)
		_path_prefix_end.append(latest_end)


## 提前建好 Path 索引，避免第一次进试玩时在首帧里一次建完（万音符谱约十几毫秒）。
func warm_path_index() -> void:
	var chart := get_chart()
	if chart != null:
		_update_path_index(chart)


func _visible_paths(chart: Chart, beat: float) -> Array[Note]:
	_update_path_index(chart)
	# 复用同一个数组：_draw_paths 每次调用后就用完，别再每帧新建。
	var visible: Array[Note] = _visible_paths_buf
	visible.clear()
	# Find the first interval that can still be on screen, including chains
	# whose root is far behind the current beat.
	var first: int = _path_prefix_end.bsearch(beat)
	var timing: TimingMap = chart.timing
	var latest_head: float = timing.chart_ms_to_beat(
		_chart_ms_at(chart, beat) + _pre_read_ms(chart) * _max_group_speed_ratio(chart)) + 0.000001
	for i in range(first, _path_index.size()):
		var entry: VisiblePath = _path_index[i]
		if entry.first_beat > latest_head:
			break
		if entry.last_beat < beat:
			continue
		for part in entry.parts:
			var part_state := _note_static(chart, part)
			var spawn_beat := part_state.spawn_beat
			var tail_beat := part.end_beat + path_visible_past_beats(part_state.end_bpm)
			if beat > tail_beat or beat < spawn_beat:
				continue
			if entry.note == null:
				entry.note = build_path_chain_note(entry.parts[0], entry.parts)
			visible.append(entry.note)
			break
	return visible


func _draw_path_trail(canvas: DrawSink, chart: Chart, note: Note, t: float,
		visible_count: int, trail_accent: Color, count: int, progress: float, trail_dim: float,
		active: bool) -> void:
	var stroke: PathStroke = _path_strokes.get(note)
	if stroke == null:
		return
	var runs: Array[PackedVector2Array] = _path_stroke_runs_live(chart, note, t, count)
	var run_offsets := stroke.run_offsets
	var stroke_total := stroke.run_total
	var ns := path_head_scale()
	var band_width := 5.0 * PATH_SIZE_SCALE * ns * float(_skin()["band"])
	var dense_paths := visible_count > 24
	var chevron_size := 12.0 * ns * PATH_SIZE_SCALE
	var chevron_spacing := maxf(36.0, chevron_size * 2.3)
	if path_style == "tread":
		chevron_spacing *= 2.2
	# 密集时不再关掉方向提示：活跃 Path 保持密间距，其余按重叠数量放大间距，
	# 每条的四边形数量有界，合批路径不变。
	if dense_paths:
		if active:
			chevron_spacing *= 1.6
		else:
			chevron_spacing *= 3.0 + clampf(float(visible_count - 24) * 0.08, 0.0, 4.0)
	var future := Color(trail_accent.r, trail_accent.g, trail_accent.b, 0.98 * trail_dim)
	var passed := Color(trail_accent.r, trail_accent.g, trail_accent.b, 0.14 * trail_dim)
	var edge_width := band_width * 1.7 + 4.0
	var edge_color := Color(1, 1, 1, trail_dim)
	var upper_color := Color(trail_accent.r, trail_accent.g, trail_accent.b, 0.95 * trail_dim)
	# 整条轨迹的条带一次提交：每条 run 依次 edge →（可选 glow）→ core。
	# 缺口切开的 run 在屏幕空间互不相交，先画完所有条带不影响先后关系。
	var native := canvas.atlas.size() > 0
	var outline_native := native
	var outline_color := Color(1, 1, 1, 0.34 * trail_dim)
	if native:
		var flat := PackedVector2Array()
		var offsets := PackedInt32Array([0])
		var halves := PackedFloat64Array()
		var colors := PackedColorArray()
		var us := PackedFloat64Array()
		var vms := PackedFloat64Array()
		var vps := PackedFloat64Array()
		var edge_u := canvas.section_u("path_edge")
		var edge_v := canvas.section_v("path_edge")
		var white := canvas.white_uv()
		var white_v := canvas.section_v("white")
		var ribbon := path_style == "ribbon"
		for i in runs.size():
			var piece: PackedVector2Array = runs[i]
			if piece.size() < 2:
				continue
			flat.append_array(piece)
			offsets.append(flat.size())
			halves.append(edge_width * 0.5)
			colors.append(edge_color)
			us.append(edge_u)
			vms.append(edge_v.x)
			vps.append(edge_v.y)
			if ribbon:
				flat.append_array(piece)
				offsets.append(flat.size())
				halves.append(band_width * 1.55 * 0.5)
				colors.append(Color(trail_accent.r, trail_accent.g, trail_accent.b,
					0.40 * trail_dim))
				us.append(white.x)
				vms.append(white_v.x)
				vps.append(white_v.y)
				flat.append_array(piece)
				offsets.append(flat.size())
				halves.append(band_width * 0.42 * 0.5)
				colors.append(upper_color)
				us.append(white.x)
				vms.append(white_v.x)
				vps.append(white_v.y)
			else:
				flat.append_array(piece)
				offsets.append(flat.size())
				halves.append(band_width * 1.7 * 0.5)
				colors.append(upper_color)
				us.append(white.x)
				vms.append(white_v.x)
				vps.append(white_v.y)
		if visible_count > 1:
			# 重叠时统一加一圈白描边；活跃 Path 不再额外加亮加宽。
			var outline_points := PackedVector2Array()
			var outline_offsets := PackedInt32Array([0])
			var outline_widths := PackedFloat64Array()
			var outline_colors := PackedColorArray()
			for piece: PackedVector2Array in runs:
				if piece.size() < 2:
					continue
				outline_points.append_array(piece)
				outline_offsets.append(outline_points.size())
				outline_widths.append(band_width * 1.7 + 8.0)
				outline_colors.append(outline_color)
			outline_native = canvas.polylines_runs(outline_points, outline_offsets,
				outline_widths, outline_colors, true)
		if not canvas.band_runs(flat, offsets, halves, colors, us, vms, vps):
			native = false
	for i in runs.size():
		var piece: PackedVector2Array = runs[i]
		if piece.size() < 2:
			continue
		var run_offset: float = run_offsets[i] if i < run_offsets.size() else 0.0
		if visible_count > 1 and not outline_native:
			canvas.draw_polyline(piece, outline_color, band_width * 1.7 + 8.0, true)
		if not native:
			var edge_band := _path_band(stroke, i, piece, edge_width)
			if not canvas.strip(edge_band, "path_edge", edge_color):
				canvas.flush()
				NoteBand.draw_strip(canvas.direct(), edge_band, NoteSkin.path_edge(edge_width), edge_color)
			if path_style == "ribbon":
				var glow_color := Color(trail_accent.r, trail_accent.g, trail_accent.b, 0.40 * trail_dim)
				if not canvas.strip(_path_band(stroke, i, piece, band_width * 1.55), "white", glow_color):
					canvas.flush()
					NoteBand.draw_strip(canvas.direct(), _path_band(stroke, i, piece, band_width * 1.55),
						NoteSkin.band_core(), glow_color)
				var core_band := _path_band(stroke, i, piece, band_width * 0.42)
				if not canvas.strip(core_band, "white", upper_color):
					canvas.flush()
					NoteBand.draw_strip(canvas.direct(), core_band, NoteSkin.band_core(), upper_color)
			else:
				var core_band := _path_band(stroke, i, piece, band_width * 1.7)
				if not canvas.strip(core_band, "white", upper_color):
					canvas.flush()
					NoteBand.draw_strip(canvas.direct(), core_band, NoteSkin.band_core(), upper_color)
		if path_style != "ribbon" and not dense_paths:
			_draw_tread_marks(stroke, i, piece, band_width * 1.7,
				Color(0.04, 0.05, 0.08, 0.45 * trail_dim), run_offset, stroke_total)
		var chevron_list := _path_chevron_samples(stroke, i, piece, chevron_spacing,
			chevron_size * 1.9, run_offset, stroke_total, chevron_size)
		if chevron_list.is_empty():
			continue
		var chevron_quads: PackedVector2Array = stroke.chevrons[i].get("quads", PackedVector2Array())
		if chevron_quads.is_empty():
			chevron_quads = _chevron_quad_points(chevron_list, chevron_size)
			stroke.chevrons[i]["quads"] = chevron_quads
		var quad_count := chevron_quads.size() / 4
		if quad_count <= 0:
			continue
		var groups: Array = []
		var tints := PackedColorArray()
		if playtest_mode:
			# 试玩里所有箭头同色，整段就是一个颜色组，不再逐只比较。
			groups.append(Vector2i(0, quad_count))
			tints.append(future)
		else:
			var quad_at := 0
			for sample in chevron_list:
				if sample.direction.normalized().length_squared() < 0.1:
					continue
				var color := passed if sample.fraction < progress else future
				if groups.is_empty() or tints[tints.size() - 1] != color:
					groups.append(Vector2i(quad_at, quad_at + 1))
					tints.append(color)
				else:
					var last: Vector2i = groups[groups.size() - 1]
					last.y += 1
					groups[groups.size() - 1] = last
				quad_at += 1
		var cbase := _chevron_points.size() / 4
		_chevron_points.append_array(chevron_quads)
		var at := 0
		for gi in groups.size():
			var span: Vector2i = groups[gi]
			_chevron_add_span(cbase + at, span.y - span.x, tints[gi])
			at += span.y - span.x
		_flush_chevrons(canvas)


func _draw_paths(canvas: DrawSink, chart: Chart, t: float, _pre: float) -> void:
	var visible: Array[Note] = _visible_paths(chart, t)
	if visible.is_empty():
		return
	# visible 是复用缓冲，比较用的旧集合必须留一份副本，否则永远是同一个数组。
	if visible != _overlap_paths:
		_overlap_paths = visible.duplicate()
		_overlap_any = _has_path_overlap(visible)
		for stroke: PathStroke in _path_strokes.values():
			stroke.overlap_shade = -1.0
		for note: Note in _path_strokes.keys():
			if not visible.has(note):
				_path_strokes.erase(note)
	# 接力高亮：还没划完的星里，只有尾判定最早的那条（或几条同时到点）保持全亮。
	var active_end := INF
	for note in visible:
		if t <= note.end_beat:
			active_end = minf(active_end, note.end_beat)
	var selected_note: Note = null
	if _app != null and not _app.selected_notes.is_empty():
		selected_note = _app.get_selected_note()
	_path_proj_mesh_key = _mesh_key(chart, t)
	_path_proj_view_key = _last_view_key
	_path_proj_size = size
	_path_proj_note_version = chart.note_version
	_path_proj_ring_version = chart.ring_version
	_path_setup_version = chart.version
	_path_setup_note_version = chart.note_version
	_path_setup_ring_version = chart.ring_version
	_path_setup_flow_scale = flow_scale
	_path_setup_fall_ms = chart.note_fall_ms()
	_path_now_ms = _chart_ms_at(chart, t)
	# 环心一帧只投一次；以前每条 Path 在自己的分支里各算一遍。
	var screen_center := project_design(Vector2.ZERO)
	# 重叠明度档按叠放顺序分配；活跃 Path 永远 0 档（最亮）并最后绘制。
	var overlap_rank := 0
	# Draw the active paths last while retaining their relative order and colors.
	for pass_index in 2:
		var active_pass := pass_index == 1
		for i in visible.size():
			var note: Note = visible[i]
			var active: bool = t <= note.end_beat and note.end_beat <= active_end + 0.05
			if active != active_pass:
				continue
			var tint: Color = _note_tint(note, Note.DEFAULT_PATH_COLOR)
			var trail_tint: Color = note.resolved_trail_color(chart, Note.DEFAULT_PATH_COLOR)
			if _overlap_any:
				var stroke: PathStroke = _path_strokes.get(note)
				if stroke != null:
					if not active and stroke.overlap_shade < 0.0:
						stroke.overlap_shade = PATH_OVERLAP_DARKEN * float(overlap_rank % PATH_OVERLAP_LEVELS)
						overlap_rank += 1
					var shade: float = 0.0 if active else maxf(0.0, stroke.overlap_shade)
					tint = tint.darkened(shade)
					trail_tint = trail_tint.darkened(shade)
			var dim: float = 1.0 if active else PATH_RELAY_DIM
			if not active and _overlap_any:
				# 重叠时非活跃轨迹再压暗一点，活跃那条才不会和等待星糊成一片。
				dim *= 0.82
			var selected: bool = selected_note != null and selected_note.id == note.id
			_draw_one_path(canvas, chart, note, t, visible.size(), tint, trail_tint,
				dim, active, selected, screen_center)



## 选中单段 Path 才出时间尺/预览球：多段链路由各段自己的时长决定，不在这里改。
func _selected_path_note() -> Note:
	if _app == null or playtest_mode:
		return null
	var note: Note = _app.get_selected_note()
	if note == null or note.type != "path":
		return null
	if note.path_part != 0 or note.path_next_id >= 0 or note.path_chain:
		return null
	return note


## 起止拍时间尺的矩形：贴在视口右侧。预览面板可能被拖得很窄，
## 宽度/边距/高度都按面板尺寸收，避免时间尺吃掉半个预览。
static func time_ruler_rect(canvas_size: Vector2) -> Rect2:
	var width := clampf(canvas_size.x * 0.14, 30.0, TIME_RULER_W)
	var margin := clampf(canvas_size.x * 0.04, 8.0, TIME_RULER_MARGIN)
	var height := clampf(canvas_size.y * 0.56, 120.0, 560.0)
	height = minf(height, maxf(60.0, canvas_size.y - 24.0))
	return Rect2(canvas_size.x - margin - width, (canvas_size.y - height) * 0.5, width, height)


## 显示范围：头拍上方 2 拍、尾拍下方 4 拍；范围跟着 end_beat 走，拖长不需要滚屏。
static func time_ruler_range(note: Note) -> Vector2:
	return Vector2(note.beat - 2.0, note.end_beat + 4.0)


static func time_ruler_y(rect: Rect2, beats: Vector2, beat: float) -> float:
	return lerpf(rect.position.y, rect.end.y,
		(beat - beats.x) / maxf(0.001, beats.y - beats.x))


## 命中哪个手柄：2 = 结束拍，1 = 起划拍，0 = 没点到。
func _time_ruler_hit(point: Vector2, note: Note) -> int:
	var rect := time_ruler_rect(size)
	if not rect.grow(6.0).has_point(point):
		return 0
	var beats := time_ruler_range(note)
	var center_x := rect.get_center().x
	if point.distance_to(Vector2(center_x, time_ruler_y(rect, beats, note.end_beat))) <= 11.0:
		return 2
	if point.distance_to(Vector2(center_x, time_ruler_y(rect, beats, note.slide_start_beat()))) <= 11.0:
		return 1
	return 0


## 拖动只改时间，不重算几何：起划手柄写 wait_beat，结束手柄按比例缩放轨迹。
func _time_ruler_drag(note: Note, point: Vector2, bypass: bool) -> void:
	if _app == null:
		return
	var rect := time_ruler_rect(size)
	# 用拖动开始时冻结的范围：手柄跟着鼠标走；拖出面板也继续延长，松手后再重新适配。
	var k := (point.y - rect.position.y) / maxf(0.001, rect.size.y)
	var raw := lerpf(_time_drag_range.x, _time_drag_range.y, k)
	var beat: float = raw if bypass else _app.snap_grid_beat(raw)
	if _time_drag == 1:
		note.wait_beat = clampf(beat - note.beat, 0.0,
			maxf(0.0, note.duration() - 0.001))
	else:
		note.rescale_path_end(maxf(beat, note.beat + note.wait_beat + 0.001))
	_app.touch_chart()
	_redraw_all()


## 时间尺：头拍是固定标记，青色手柄 = 起划拍（wait_beat），
## 橙色手柄 = 结束拍。拖手柄时整条轨迹按新时长整体调速。
func _draw_time_ruler(canvas: Control, chart: Chart) -> void:
	if _app == null:
		return
	var note := _selected_path_note()
	if note == null:
		return
	var rect := time_ruler_rect(canvas.size)
	var beats := _time_drag_range if _time_drag != 0 else time_ruler_range(note)
	canvas.draw_rect(rect, Color(0.02, 0.03, 0.05, 0.58))
	canvas.draw_rect(rect, Color(UITheme.CYAN.r, UITheme.CYAN.g, UITheme.CYAN.b, 0.30), false, 1.0)
	var step := 1.0 / float(maxi(1, _app.beat_subdivisions))
	var beat := ceilf(beats.x / step) * step
	var guard := 0
	while beat <= beats.y + 0.0001 and guard < 400:
		var y := time_ruler_y(rect, beats, beat)
		var whole := absf(beat - roundf(beat)) < 0.0005
		canvas.draw_line(Vector2(rect.position.x, y), Vector2(rect.end.x, y),
			Color(1, 1, 1, 0.26 if whole else 0.10), 1.0)
		if whole:
			canvas.draw_string(UITheme.mono_font(), Vector2(rect.position.x + 3.0, y - 2.0),
				"%d" % roundi(beat), HORIZONTAL_ALIGNMENT_LEFT, -1, 9,
				Color(1, 1, 1, 0.45))
		beat += step
		guard += 1
	var head_y := time_ruler_y(rect, beats, note.beat)
	canvas.draw_line(Vector2(rect.position.x - 4.0, head_y), Vector2(rect.end.x, head_y),
		Color(1, 1, 1, 0.55), 1.0)
	var center_x := rect.get_center().x
	var start_y := time_ruler_y(rect, beats, note.slide_start_beat())
	var end_y := time_ruler_y(rect, beats, note.end_beat)
	canvas.draw_line(Vector2(center_x, start_y), Vector2(center_x, end_y),
		Color(UITheme.CYAN.r, UITheme.CYAN.g, UITheme.CYAN.b, 0.35), 2.0)
	for pair in [[start_y, UITheme.CYAN, "起"], [end_y, UITheme.CORAL, "止"]]:
		var y: float = pair[0]
		var tint: Color = pair[1]
		canvas.draw_circle(Vector2(center_x, y), 8.0, Color(0, 0, 0, 0.65))
		canvas.draw_circle(Vector2(center_x, y), 6.5, tint)
		canvas.draw_string(UITheme.bold_font(), Vector2(center_x - 5.0, y + 3.5),
			pair[2], HORIZONTAL_ALIGNMENT_LEFT, -1, 8, UITheme.BG)


## 预览球：按真实时长循环（先等 wait_beat 再沿弧长走），拖手柄时下一帧就变速。
## 画在独立层里，避免为了一个球每帧重画整条 Path 层。
func _draw_path_preview(canvas: Control, chart: Chart, t: float) -> void:
	var note := _selected_path_note()
	if note == null:
		return
	var total := maxf(0.001, note.duration())
	var phase := _path_preview_phase
	if phase >= total:
		return
	var wait := note.slide_wait()
	var moving := phase > wait
	var rel := 0.0
	if moving:
		var q := clampf((phase - wait) / maxf(0.001, total - wait), 0.0, 1.0)
		var progress := 1.0 - pow(1.0 - q, maxf(0.05, note.path_speed))
		rel = note.path_motion_beat(progress)
	var point := _path_screen_point(chart, note, rel, t, false)
	if not _valid_point(point):
		return
	var width := path_head_ball_width()
	var tint := note.resolved_color(chart, Note.DEFAULT_PATH_COLOR)
	var alpha := 0.90 if moving else 0.60
	var pulse := 0.5 + 0.5 * sin(float(Time.get_ticks_msec()) * 0.008)
	canvas.draw_circle(point, width * 0.34, Color(0, 0, 0, 0.55 * alpha))
	canvas.draw_circle(point, width * 0.26 * (1.0 + 0.12 * pulse if not moving else 1.0),
		Color(tint.r, tint.g, tint.b, alpha))
	canvas.draw_arc(point, width * 0.42 * (1.0 + 0.18 * pulse if not moving else 1.0),
		0.0, TAU, 24, Color(1, 1, 1, 0.85 * alpha), 2.0, false)


## One synthetic Path for a part chain: one head, one guide ball, one tail.
## Shared by drawing and judgement so the whole chain is judged as drawn.
static func build_path_chain_note(root: Note, chain: Array[Note]) -> Note:
	var result := Note.new("path", root.beat, root.angle, root.width)
	result.id = root.id
	result.end_beat = chain[-1].end_beat
	result.tail_angle = chain[-1].tail_angle
	result.tail_width = chain[-1].tail_width
	result.path_speed = root.path_speed
	result.wait_beat = root.wait_beat
	result.samples_per_beat = root.samples_per_beat
	result.has_custom_color = root.has_custom_color
	result.custom_color = root.custom_color
	result.has_trail_color = root.has_trail_color
	result.trail_color = root.trail_color
	result.show_trail = root.show_trail
	result.path_custom_shape = root.path_custom_shape
	result.path_chain = true
	result.path_next_id = root.path_next_id
	result.trace_pts = []
	for part in chain:
		var total := maxf(0.001, part.duration())
		var count := maxi(6, int(total * 18.0))
		for i in count + 1:
			var rel := total * float(i) / float(count)
			var local := part.path_local_at(rel)
			result.trace_pts.append({
				"x": local.x,
				"y": local.y,
				"db": (part.beat - root.beat) + rel,
			})
	return result


func _overlap_samples(note: Note) -> PackedVector2Array:
	if _path_overlap_samples.has(note):
		return _path_overlap_samples[note]
	var duration: float = maxf(0.01, note.duration())
	var samples := PackedVector2Array()
	for i in 13:
		samples.append(note.path_local_at(duration * float(i) / 12.0))
	_path_overlap_samples[note] = samples
	return samples


func _has_path_overlap(visible: Array[Note]) -> bool:
	for i in visible.size():
		var first: Note = visible[i]
		for j in range(i + 1, visible.size()):
			var second: Note = visible[j]
			if first.end_beat < second.beat - 0.25:
				break
			if second.end_beat < first.beat - 0.25:
				continue
			var first_samples: PackedVector2Array = _overlap_samples(first)
			var second_samples: PackedVector2Array = _overlap_samples(second)
			for a in first_samples:
				for b in second_samples:
					if a.distance_squared_to(b) < 0.22 * 0.22:
						return true
	return false


## osu!lazer 的 snake-out 是按 ball 的精确位置裁轨迹，不是按采样点裁。
## 采样点被擦除后第一段可见 run 从 idx+1 开始，这里把它往回补到精确的切口。
func _trim_run_head_to_cut(stroke: PathStroke, note: Note, count: int) -> void:
	var cuts: Array = path_cuts.get(note.id, [])
	if cuts.size() != 1 or float(cuts[0].get("from", 0.0)) > 0.001:
		return
	var cut := clampf(float(cuts[0].get("to", 0.0)), 0.0, 1.0)
	if cut <= 0.0005 or cut >= 0.9995 or count <= 0:
		return
	var total := maxf(0.000001, note.duration())
	var idx := mini(count - 1, int(floor(cut * float(count))))
	var f0 := float(idx) / float(count)
	var f1 := float(idx + 1) / float(count)
	if stroke.sample_rel.size() >= count + 1:
		# 非均匀采样：二分找出切口落在哪两个采样点之间。
		idx = clampi(int(stroke.sample_rel.bsearch(cut * total, false)) - 1, 0, count - 1)
		f0 = float(stroke.sample_rel[idx]) / total
		f1 = float(stroke.sample_rel[idx + 1]) / total
	var a := stroke.points[idx]
	var b := stroke.points[idx + 1]
	if not is_finite(a.x) or not is_finite(b.x) or a.x > 1.0e9 or b.x > 1.0e9:
		return
	var k := clampf((cut - f0) / maxf(0.0001, f1 - f0), 0.0, 1.0)
	var head := a.lerp(b, k)
	for i in stroke.runs.size():
		if i < stroke.run_starts.size() and int(stroke.run_starts[i]) == idx + 1:
			var run: PackedVector2Array = stroke.runs[i]
			var patched := PackedVector2Array([head])
			patched.append_array(run)
			stroke.runs[i] = patched
			# 箭头按这个弧长排布；用采样点 idx+1 的距离会让整片箭头每跨一个
			# 采样就往后回跳一截，所以取切口在两点之间的精确插值。
			stroke.head_distance = lerpf(float(stroke.distances[idx]), float(stroke.distances[idx + 1]), k)
			return


static func split_path_runs(points: PackedVector2Array, erased: Array, starts: Array[int] = []) -> Array[PackedVector2Array]:
	# 只在真正擦除/无效点处分段；不再用像素距离阈值，避免长轨迹被误切。
	starts.clear()
	var result: Array[PackedVector2Array] = []
	var run := PackedVector2Array()
	for i in points.size():
		var point := points[i]
		var hidden := i < erased.size() and bool(erased[i])
		if hidden or not is_finite(point.x) or not is_finite(point.y) or point.x > 1.0e9 or point.y > 1.0e9:
			if run.size() > 1:
				result.append(run)
				starts.append(i - run.size())
			run = PackedVector2Array()
			continue
		run.append(point)
	if run.size() > 1:
		result.append(run)
		starts.append(points.size() - run.size())
	return result


## 曲率自适应采样：在本地设计坐标里按转弯角提高弯处的采样密度，再用等密度
## 积分把 count+1 个采样点重新分配到相对拍上（一次投影即用新采样，不额外投影）。
## 直线 / 等曲率（圆弧）保持均匀，几何和裁切结果与旧版逐点一致。
func _path_sample_rels(note: Note, total: float, count: int) -> PackedFloat32Array:
	var rels := PackedFloat32Array()
	rels.resize(count + 1)
	for i in count + 1:
		rels[i] = total * float(i) / float(count)
	if count < 4:
		return rels
	var probe := PackedVector2Array()
	probe.resize(count + 1)
	for i in count + 1:
		probe[i] = _path_local_at_cached(note, rels[i])
	var density := PackedFloat64Array()
	density.resize(count + 1)
	var bent := false
	for i in count + 1:
		var d := 1.0
		if i > 0 and i < count:
			var a: Vector2 = probe[i] - probe[i - 1]
			var b: Vector2 = probe[i + 1] - probe[i]
			if a.length_squared() > 0.000001 and b.length_squared() > 0.000001:
				var turn := absf(a.normalized().angle_to(b.normalized()))
				if turn > 0.01:
					bent = true
					d += PATH_CURVE_GAIN * turn / PI
		density[i] = d
	if not bent:
		return rels
	var cum := PackedFloat64Array()
	cum.resize(count + 1)
	for i in count:
		cum[i + 1] = cum[i] + 0.5 * (density[i] + density[i + 1])
	var span := cum[count]
	if span <= 0.000001:
		return rels
	rels[0] = 0.0
	rels[count] = total
	var at := 1
	for k in range(1, count):
		var want := span * float(k) / float(count)
		while at < count and cum[at] < want:
			at += 1
		var local := clampf((want - cum[at - 1]) / maxf(0.000001, cum[at] - cum[at - 1]), 0.0, 1.0)
		rels[k] = total * (float(at - 1) + local) / float(count)
	return rels


func _path_stroke_runs(chart: Chart, note: Note, beat: float, projection_key: String, count: int) -> Array[PackedVector2Array]:
	var stroke: PathStroke = _path_strokes.get(note)
	if stroke == null:
		stroke = PathStroke.new()
		_path_strokes[note] = stroke
	var count_changed: bool = count != stroke.count
	var reproject: bool = count_changed or projection_key != stroke.projection_key
	if reproject:
		stroke.projection_key = projection_key
		stroke.endpoints_key = projection_key
	return _apply_path_stroke(chart, note, beat, count, stroke, count_changed, reproject)


func _path_stroke_runs_live(chart: Chart, note: Note, beat: float, count: int) -> Array[PackedVector2Array]:
	var stroke: PathStroke = _path_strokes.get(note)
	if stroke == null:
		stroke = PathStroke.new()
		_path_strokes[note] = stroke
	var count_changed: bool = count != stroke.count
	var reproject: bool = count_changed or not _path_projection_matches(stroke)
	if reproject:
		stroke.proj_mesh_key = _path_proj_mesh_key
		stroke.proj_view_key = _path_proj_view_key
		stroke.proj_size = _path_proj_size
		stroke.proj_note_version = _path_proj_note_version
		stroke.proj_ring_version = _path_proj_ring_version
	return _apply_path_stroke(chart, note, beat, count, stroke, count_changed, reproject)


func _path_projection_matches(stroke: PathStroke) -> bool:
	return stroke.proj_mesh_key == _path_proj_mesh_key \
		and stroke.proj_view_key == _path_proj_view_key \
		and stroke.proj_size == _path_proj_size \
		and stroke.proj_note_version == _path_proj_note_version \
		and stroke.proj_ring_version == _path_proj_ring_version


func _apply_path_stroke(chart: Chart, note: Note, beat: float, count: int, stroke: PathStroke,
		count_changed: bool, reproject: bool) -> Array[PackedVector2Array]:
	var cut_version: int = int(path_cut_versions.get(note.id, 0))
	var recut: bool = count_changed or cut_version != stroke.cut_version
	var total: float = note.duration()
	if reproject:
		stroke.points.resize(count + 1)
		var rels := stroke.sample_rel
		if rels.size() != count + 1 or not is_equal_approx(stroke.sample_total, total):
			rels = _path_sample_rels(note, total, count)
			stroke.sample_rel = rels
			stroke.sample_total = total
		var screen := _path_screen_points(chart, note, rels, beat)
		for i in count + 1:
			stroke.points[i] = screen[i] if i < screen.size() else Vector2.INF
		stroke.head_screen = stroke.points[0]
		stroke.tail_screen = stroke.points[count]
	if recut:
		stroke.erased.resize(count + 1)
		for i in count + 1:
			var rel: float = stroke.sample_rel[i] if i < stroke.sample_rel.size() else total * float(i) / float(count)
			stroke.erased[i] = path_erased(note, rel)
		stroke.cut_version = cut_version
	if reproject or recut:
		stroke.head_distance = -1.0
		var metrics := NativeDraw.path_metrics(stroke.points, stroke.erased)
		if not metrics.is_empty():
			stroke.distances = metrics["distances"]
			stroke.runs.clear()
			for run in metrics["runs"]:
				stroke.runs.append(run)
			stroke.run_starts.clear()
			for start in metrics["starts"]:
				stroke.run_starts.append(int(start))
		else:
			stroke.distances.resize(count + 1)
			var distance: float = 0.0
			for i in count + 1:
				var point: Vector2 = stroke.points[i]
				if i > 0 and _valid_point(point) and _valid_point(stroke.points[i - 1]):
					distance += point.distance_to(stroke.points[i - 1])
				stroke.distances[i] = distance
			stroke.runs = split_path_runs(stroke.points, stroke.erased, stroke.run_starts)
		_trim_run_head_to_cut(stroke, note, count)
		stroke.build_run_grid()
		stroke.count = count
		stroke.clear_geometry()
	return stroke.runs


## 条带三角网格按 run + 宽度缓存：build_strip 每帧要为黑边和色芯各遍历一遍顶点，
## 宽度只在视口缩放/皮肤变化时才变，几何只在重新投影/裁切时才变。
static func _path_band(stroke: PathStroke, run: int, piece: PackedVector2Array, width: float) -> Dictionary:
	while stroke.bands.size() <= run:
		stroke.bands.append({})
	var by_width: Dictionary = stroke.bands[run]
	if by_width.has(width):
		return by_width[width]
	var strip := NativeDraw.strip(piece, width * 0.5)
	if strip.is_empty():
		strip = NoteBand.build_strip(piece, width * 0.5)
	by_width[width] = strip
	return strip


## 箭头/履带纹的采样点（弓形避让是 O(n²)，每帧重算是显性开销）。
static func _path_chevron_samples(stroke: PathStroke, run: int, piece: PackedVector2Array,
		spacing: float, min_gap: float, offset: float, total: float, quad_size: float = -1.0) -> Array[PathChevron]:
	while stroke.chevrons.size() <= run:
		stroke.chevrons.append({})
	var entry: Dictionary = stroke.chevrons[run]
	var same_size: bool = quad_size < 0.0 or (entry.has("quads") and float(entry.get("size", -1.0)) == quad_size)
	if not entry.is_empty() and float(entry["spacing"]) == spacing and float(entry["gap"]) == min_gap \
			and float(entry["offset"]) == offset and float(entry["total"]) == total and same_size:
		return entry["samples"]
	var samples := _chevron_samples(piece, spacing, min_gap, offset, total)
	entry = {"spacing": spacing, "gap": min_gap, "offset": offset, "total": total, "samples": samples}
	if quad_size > 0.0:
		entry["size"] = quad_size
		entry["quads"] = _chevron_quad_points(samples, quad_size)
	stroke.chevrons[run] = entry
	return samples


## 把采样点烘成展开的四边形角点（4 个/只）。几何只在采样重建时算一次，
## 每帧只重填颜色；长轨迹上百只箭头时省掉每只一次 normalize + 四次写入。
static func _chevron_quad_points(samples: Array[PathChevron], size: float) -> PackedVector2Array:
	var points := PackedVector2Array()
	var directions := PackedVector2Array()
	points.resize(samples.size())
	directions.resize(samples.size())
	for i in samples.size():
		points[i] = samples[i].point
		directions[i] = samples[i].direction
	if not samples.is_empty():
		var native := NativeDraw.chevron_quads(points, directions, size)
		if not native.is_empty():
			return native
	var out := PackedVector2Array()
	out.resize(samples.size() * 4)
	var at := 0
	for sample in samples:
		var dir := sample.direction.normalized()
		if dir.length_squared() < 0.1:
			continue
		var along := dir * size
		var across := Vector2(-dir.y, dir.x) * size
		var point := sample.point
		out[at] = point - along - across
		out[at + 1] = point + along - across
		out[at + 2] = point + along + across
		out[at + 3] = point - along + across
		at += 4
	if at < out.size():
		out.resize(at)
	return out


## 兼容测试/调试的读取口；热路径直接读 stroke.run_offsets，不再每帧建数组。
func _path_run_grid(note: Note) -> Array:
	var stroke: PathStroke = _path_strokes.get(note)
	var offsets: Array[float] = []
	if stroke == null:
		return [offsets, 0.0]
	for value in stroke.run_offsets:
		offsets.append(value)
	return [offsets, stroke.run_total]


func _prepare_path_stroke(chart: Chart, note: Note) -> PathStroke:
	var stroke: PathStroke = _path_strokes.get(note)
	if stroke == null:
		stroke = PathStroke.new()
		_path_strokes[note] = stroke
	if stroke.setup_stamp_version != _path_setup_version \
			or stroke.setup_stamp_note_version != _path_setup_note_version \
			or stroke.setup_stamp_ring_version != _path_setup_ring_version \
			or stroke.setup_stamp_flow_scale != _path_setup_flow_scale \
			or stroke.setup_stamp_fall_ms != _path_setup_fall_ms:
		stroke.setup_stamp_version = _path_setup_version
		stroke.setup_stamp_note_version = _path_setup_note_version
		stroke.setup_stamp_ring_version = _path_setup_ring_version
		stroke.setup_stamp_flow_scale = _path_setup_flow_scale
		stroke.setup_stamp_fall_ms = _path_setup_fall_ms
		stroke.setup_total = note.duration()
		stroke.setup_group_mul = chart.group_alpha(note.group_id) / 255.0
		stroke.setup_decorative = not chart.note_enabled(note)
		stroke.setup_trail_on = note.show_trail
		stroke.setup_bpm = chart.timing.bpm_at(note.end_beat)
		stroke.setup_end_span = path_exit_fade_beats(stroke.setup_bpm)
		stroke.setup_spawn = _spawn_beat(chart, note.beat, note.group_id)
		stroke.setup_fall = _fall_beat(chart, note.beat, note.group_id)
		stroke.setup_spawn_ms = chart.timing.beat_to_chart_ms(stroke.setup_spawn)
		stroke.setup_fall_ms = chart.timing.beat_to_chart_ms(stroke.setup_fall)
		stroke.setup_wait = clampf(note.wait_beat, 0.0, maxf(0.0, stroke.setup_total - 0.001))
	return stroke


func _draw_one_path(canvas: DrawSink, chart: Chart, note: Note, t: float,
		visible_count: int, accent: Color, trail_accent: Color, dim: float, active: bool,
		selected: bool, screen_center: Vector2) -> void:
	var stroke := _prepare_path_stroke(chart, note)
	var total := stroke.setup_total
	if total <= 0.001:
		return
	var group_mul := stroke.setup_group_mul
	var decorative := stroke.setup_decorative
	var trail_on := stroke.setup_trail_on
	# 尾判后 240ms 内整条轨迹（轨迹 / 进度球 / 头尾环）一起淡出，不再等到 end+0.5 拍硬消失。
	var end_span := stroke.setup_end_span
	var end_fade := path_exit_alpha(t - note.end_beat, stroke.setup_bpm)
	# 先铺轨迹，再落星星：轨迹从生成开始淡入，星星落下的那一刻正好铺满。
	var spawn_beat := stroke.setup_spawn
	var fall_beat := stroke.setup_fall
	var trail_fade := smoothstep(0.0, 1.0, clampf((_path_now_ms - stroke.setup_spawn_ms) / maxf(0.001, stroke.setup_fall_ms - stroke.setup_spawn_ms), 0.0, 1.0)) * group_mul
	if not trail_on:
		trail_fade = 0.0
	var hs := path_head_scale()
	var wait := stroke.setup_wait
	var q := clampf((t - note.beat - wait) / maxf(0.001, total - wait), 0.0, 1.0)
	var progress := 1.0 - pow(1.0 - q, maxf(0.05, note.path_speed))
	# 轨迹球：所有画法共用同一颗球，大小跟随「光标大小」。
	var ball_width: float = path_head_ball_width()
	# 颜色由 _draw_paths 统一分配（自定义优先，重叠时同色系压明度）。
	var trail_dim := dim * trail_fade * end_fade
	if trail_fade > 0.001 and end_fade > 0.0:
		var count: int = clampi(int(total * 12.0), 28, 64) if visible_count >= 4 else clampi(int(total * 18.0), 40, 96)
		_draw_path_trail(canvas, chart, note, t, visible_count, trail_accent,
			count, progress, trail_dim, active)
	if selected and trail_on:
		# 中间判定点只在选中时绘制，避免多星星铺满采样点拖慢编辑器。
		for sample_beat in note.path_sample_beats():
			var rel := clampf(sample_beat - note.beat, 0.0, total)
			if path_erased(note, rel):
				continue
			var p := _path_screen_point(chart, note, rel, t, true, 1.0)
			if _valid_point(p):
				canvas.draw_circle(p, 2.6 * hs, Color(0, 0, 0, 0.5))
				canvas.draw_circle(p, 1.8 * hs, Color(accent.r, accent.g, accent.b, 0.85))
		# 手动放置的中间设计点。
		for point in note.visual_pts:
			var rel := clampf(float(point.get("db", 0.0)), 0.0, total)
			if path_erased(note, rel):
				continue
			var p := _path_screen_point(chart, note, rel, t, true, 1.0)
			if _valid_point(p):
				_draw_diamond(canvas, p, 4.5, UITheme.GOLD)
	if selected and trail_on:
		for point in note.trace_pts:
			var node := _path_local_screen(chart, Vector2(float(point.get("x", 0.0)), float(point.get("y", 0.0))), t, 1.0)
			if _valid_point(node):
				_draw_diamond(canvas, node, 5.0, UITheme.CYAN)
				canvas.draw_circle(node, 1.8, UITheme.INK)
	# 星头和 Tap/Bell/Seek 用同一条下落曲线：出生 1/6 半径 → 判定拍落到环上。
	var fall_progress := _note_progress(chart, note, t)
	var fall_ratio: float = lerpf(Note.SPAWN_LENGTH_RATIO, 1.0, fall_progress)
	# 环上固定的落点（圆的中心）和滑动终点。
	var ring_head: Vector2
	var tail: Vector2
	if stroke.count > 0 and _path_projection_matches(stroke):
		ring_head = stroke.head_screen
		tail = stroke.tail_screen
	else:
		ring_head = _path_screen_point(chart, note, 0.0, t, true, 1.0)
		tail = _path_screen_point(chart, note, total, t, true, 1.0)
	# 尾点倒计时环：距尾判定 2 拍内从大圈收到尾环，贴合时正是尾判定时刻。
	# 多条星同时在场时，环先缩满的那条就是要先划完的。
	if _valid_point(tail) and trail_fade > 0.01 and end_fade > 0.01:
		# 终点端子：圆头短杠收住轨迹，密集时不会被误读成另一条的起点。
		var dir := (tail - _path_screen_point(chart, note, total - 0.05, t, true, 1.0)).normalized()
		if dir.length_squared() < 0.1:
			dir = Vector2.UP
		var normal := Vector2(-dir.y, dir.x)
		var half := 7.0 * hs * PATH_SIZE_SCALE
		var cap_a := tail + normal * half
		var cap_b := tail - normal * half
		canvas.draw_line(cap_a, cap_b, Color(0, 0, 0, 0.55 * trail_dim), 7.0 * hs)
		canvas.draw_line(cap_a, cap_b, Color(trail_accent.r, trail_accent.g, trail_accent.b, 0.95 * trail_dim), 4.0 * hs)
		canvas.draw_circle(cap_a, 2.4 * hs, Color(trail_accent.r, trail_accent.g, trail_accent.b, 0.95 * trail_dim))
		canvas.draw_circle(cap_b, 2.4 * hs, Color(trail_accent.r, trail_accent.g, trail_accent.b, 0.95 * trail_dim))
		# 多颗星同时在场时，终点再补 3 个反向箭头：一眼看出这条往哪儿结束。
		if visible_count > 1:
			for k in 3:
				var at := tail - dir * float(k + 1) * 11.0 * hs
				_queue_chevron(at, -dir, Color(1, 1, 1, 0.75 * trail_dim), 9.0 * hs)
			_flush_chevrons(canvas)
	if _valid_point(ring_head) and t >= spawn_beat and fall_progress < 1.0:
		# 发车环：星头落到环上之前，一圈由大到小收进来。
		var landing_radius: float = 13.0 * hs
		var head_ring: float = lerpf(landing_radius + 33.0 * hs, landing_radius, fall_progress)
		canvas.draw_arc(ring_head, head_ring, 0.0, TAU, 32, Color(1, 1, 1, 0.55 * trail_fade * end_fade), 2.2, false)
	if trail_on and _valid_point(tail) and t >= note.beat - 0.15:
		var remain := note.end_beat - t
		if remain <= 2.0 and remain > -end_span:
			var k := clampf(1.0 - remain / 2.0, 0.0, 1.0)
			var ring_radius := lerpf(52.0, 14.0, k) * hs
			var ring_alpha := lerpf(0.10, 0.95, k * k) * maxf(dim, 0.75) * end_fade * group_mul
			canvas.draw_arc(tail, ring_radius, 0.0, TAU, 40, Color(trail_accent.r, trail_accent.g, trail_accent.b, ring_alpha), 2.6, false)
			if active:
				canvas.draw_arc(tail, ring_radius + 3.5, 0.0, TAU, 40, Color(1, 1, 1, 0.30 * ring_alpha), 1.2, false)
	# 星头拆成两部分：
	#   环上的圆 = 落点标记（预读出现，头判后淡出）
	#   下落的星星 = 星形 + 光晕（从圆心飞到圆上；击中后继续落到圆上再淡出，
	#   打空则停在圆上淡出）
	# 不传 {} 默认值：缺失时 get() 直接返回默认，不额外分配一个空字典。
	var head_state: Dictionary = _path_head_state.get(note.id, _empty_note_state)
	var state_beat := float(head_state.get("beat", note.beat))
	var head_hit := bool(head_state.get("hit", true))
	var fade_start := maxf(note.beat, state_beat) if head_hit else state_beat
	var note_static: NoteStaticState = _note_static(chart, note)
	var fade_beats := 0.3 * note_static.bpm / 60.0
	var head_alpha := 1.0 - clampf((t - fade_start) / maxf(0.001, fade_beats), 0.0, 1.0)
	# 假装饰星：轨迹常驻，星头从落点淡入后一直亮着。
	# 关掉轨迹：星头像 Tap 一样落下并淡出，没有轨迹参与。
	var head_fade := 0.0
	if not trail_on:
		head_fade = head_alpha * dim * group_mul * end_fade
	elif decorative:
		head_fade = clampf(t - note.beat, 0.0, 1.0) * dim * group_mul * end_fade
	else:
		head_fade = head_alpha * dim * trail_fade * group_mul * end_fade
	var ring_mul := 0.5 if note.path_chain else 1.0
	var wait_mode := String(_app.path_wait_indicator) if _app != null else "progress"
	var wait_state := path_wait_indicator_state(chart.timing, note, t)
	if wait_mode != "off" and wait_state.y > 0.0:
		# The landing circle becomes the countdown and survives the head-hit fade.
		head_fade = 0.0
	if head_fade > 0.01 and _valid_point(ring_head):
		_draw_path_circle(canvas, ring_head, hs * PATH_SIZE_SCALE * PATH_HEAD_SCALE, accent, head_fade, ring_mul)
		# 重叠 Path 用不同明度的外环区分星头。
		canvas.draw_arc(ring_head, 28.0 * hs * PATH_SIZE_SCALE * PATH_HEAD_SCALE * ring_mul * PATH_HEAD_GROW, 0.0, TAU, 30, Color(accent.r, accent.g, accent.b, 0.95 * head_fade), 2.4, false)
		# 音符编号只在编辑器和调试叠层里显示，试玩时不添乱。
		if not playtest_mode or show_debug:
			canvas.draw_string(UITheme.mono_font(), ring_head + Vector2(14, -13), "#%d" % note.id, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(accent.r, accent.g, accent.b, 0.9 * head_fade))
		# 头部的白色箭头指向轨迹内侧，进一步区分头和尾；没有轨迹时不画。
		var ahead := _path_screen_point(chart, note, minf(total, maxf(0.05, total * 0.08)), t, true, 1.0)
		if trail_on and _valid_point(ahead):
			_draw_arrowhead(canvas, ring_head + (ahead - ring_head).normalized() * 29.0 * hs * PATH_SIZE_SCALE * PATH_HEAD_GROW, ahead - ring_head, Color(1, 1, 1, 0.95 * head_fade))
		if show_debug:
			canvas.draw_string(UITheme.bold_font(), ring_head + Vector2(-12, -22), "PATH", HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(UITheme.CORAL.r, UITheme.CORAL.g, UITheme.CORAL.b, 0.85))
	# 星头球：判定前从圆心飞到落点，判定后沿轨迹前进。
	# 关掉轨迹时只在落点留一颗像 Tap 一样淡出的球。
	if t < note.beat:
		var point: Vector2 = _path_screen_point(chart, note, note.path_motion_beat(progress), t, false)
		var alpha: float = dim * end_fade * group_mul * head_alpha
		if alpha > 0.001 and _valid_point(point):
			# 下落途中只画素圆，不画箭头；箭头等星头落到环上、开始划了才出现。
			_draw_path_head_ball(canvas, screen_center.lerp(point, fall_ratio), Vector2.ZERO,
				ball_width, accent, alpha)
	elif not trail_on:
		var tap_fade: float = head_alpha * dim * group_mul * end_fade
		if tap_fade > 0.01 and _valid_point(ring_head):
			_draw_path_head_ball(canvas, ring_head, Vector2.ZERO, ball_width, accent, tap_fade)
	_draw_path_tail(canvas, tail, true, hs * PATH_SIZE_SCALE, trail_accent, dim * trail_fade * end_fade)
	# 轨迹球：到判定拍后沿轨迹前进；装饰星同样照走，只是不判定。
	if trail_on and t >= note.beat and t <= note.end_beat + end_span:
		var ball_dim := dim * end_fade * group_mul
		var rel := note.path_motion_beat(progress)
		var point := _path_screen_point(chart, note, rel, t, false)
		if ball_dim > 0.001 and _valid_point(point):
			var direction := _path_head_tangent(chart, note, t, rel, point)
			# 命中后的 0.24s 内球里先保留星星，让爆点看得清；打空的头保持原来的箭头。
			var pop_window := NOTE_POP_SEC * note_static.bpm / 60.0
			if head_hit and _path_head_state.has(note.id) and t < note.beat + pop_window:
				direction = Vector2.ZERO
			elif t < note.beat + wait:
				var inward: Vector2 = (screen_center - point).normalized()
				if not inward.is_zero_approx():
					var turn: float = 0.0 if direction.is_zero_approx() else inward.angle_to(direction)
					direction = inward.rotated(turn * smoothstep(0.0, 1.0, wait_state.x))
			_draw_path_head_ball(canvas, point, direction, ball_width, accent, ball_dim)
	if wait_mode != "off" and wait_state.y > 0.0 and _valid_point(ring_head):
		# Shrinking mode lands exactly on the original blue head ring; the progress
		# arc retains its larger radius so it remains readable outside the guide ball.
		var head_radius := 28.0 * hs * PATH_SIZE_SCALE * PATH_HEAD_SCALE * ring_mul * PATH_HEAD_GROW
		var wait_radius := head_radius if wait_mode == "shrink" else maxf(head_radius, 24.0 * hs * PATH_SIZE_SCALE * PATH_HEAD_GROW)
		_draw_path_wait_indicator(canvas, ring_head, wait_radius,
			wait_state.x, wait_state.y * dim * trail_fade, wait_mode, accent)



static func cursor_main_diameter(scale: float) -> float:
	return (2.0 * CURSOR_MAIN_RADIUS + CURSOR_MAIN_STROKE) * clampf(scale, 0.5, 2.0)


## Path 星头只跟投影后的环半径等比，不套音符那套 0.55–1.7 的夹取：
## 夹取在 1440p/4K 上会把星头压小、在小窗口里又放大，跨机器看起来不一致。
func path_head_scale() -> float:
	var base := _avg_radius_cache
	if base < 1.0:
		return 1.0
	return base / 330.0


## Path 星头按环的屏幕半径缩放：同一份谱在任何分辨率/比例下都占环的同一比例。
func path_head_ball_width() -> float:
	return cursor_main_diameter(cursor_scale) * path_head_scale() * PATH_HEAD_GROW


func _path_head_tangent(chart: Chart, note: Note, beat: float, relative: float, point: Vector2) -> Vector2:
	var total: float = note.duration()
	# Look ahead locally so an arrow turning around a corner describes the next movement.
	for offset: float in [0.008, 0.02, 0.065, 0.18, 0.5, 1.0]:
		if relative >= total:
			break
		var ahead: Vector2 = _path_screen_point(chart, note, minf(total, relative + total * offset), beat, false)
		if _valid_point(ahead) and ahead.distance_squared_to(point) > 0.16:
			return (ahead - point).normalized()
	for offset: float in [0.008, 0.02, 0.065, 0.18, 0.5, 1.0]:
		if relative <= 0.0:
			break
		var behind: Vector2 = _path_screen_point(chart, note, maxf(0.0, relative - total * offset), beat, false)
		if _valid_point(behind) and behind.distance_squared_to(point) > 0.16:
			return (point - behind).normalized()
	return Vector2.ZERO


func _draw_path_head_ball(canvas: DrawSink, point: Vector2, direction: Vector2, width: float,
		tint: Color, alpha: float) -> void:
	var radius: float = width * PATH_HEAD_BALL_RATIO * 0.5
	_blit_sized(canvas, NoteSkin.dot_core(), point, radius * 1.54, Color(tint.darkened(0.48), alpha))
	_blit_sized(canvas, NoteSkin.path_ball_base(), point, radius * 2.0, Color(1, 1, 1, alpha))
	if direction.is_zero_approx():
		# 旧版五角星回到圆球内部：下落/命中阶段是星星，起划后交给方向箭头。
		_draw_star_filled(canvas, point, radius * PATH_HEAD_STAR_RATIO, tint, alpha)
	_blit_sized(canvas, NoteSkin.path_ball_ring(), point, radius * 2.0,
		Color(tint.lerp(Color.WHITE, 0.52), 0.96 * alpha))
	if direction.is_zero_approx():
		return
	canvas.draw_set_transform(point, direction.angle(), Vector2.ONE)
	_blit_sized(canvas, NoteSkin.path_arrow(), Vector2.ZERO, radius * 2.0, Color(1.0, 0.99, 0.98, alpha))
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Use elapsed chart milliseconds so BPM changes inside the wait stay in sync.
## x = completion, y = opacity; no countdown for zero wait or before landing.
static func path_wait_indicator_state(timing: TimingMap, note: Note, beat: float) -> Vector2:
	var wait := clampf(note.wait_beat, 0.0, maxf(0.0, note.duration() - 0.001))
	if wait <= 0.0 or beat < note.beat:
		return Vector2.ZERO
	var start_ms := timing.beat_to_chart_ms(note.beat)
	var end_ms := timing.beat_to_chart_ms(note.beat + wait)
	var now_ms := timing.beat_to_chart_ms(beat)
	var completion := clampf((now_ms - start_ms) / maxf(0.001, end_ms - start_ms), 0.0, 1.0)
	var opacity := 1.0 - clampf((now_ms - end_ms) / 160.0, 0.0, 1.0)
	return Vector2(completion, opacity)


func _draw_path_wait_indicator(canvas: DrawSink, center: Vector2, radius: float, completion: float, opacity: float, mode: String, tint: Color = Color(0.55, 0.75, 1.0)) -> void:
	if mode == "shrink":
		var ring_radius := radius * lerpf(2.5, 1.0, completion)
		var alpha := opacity * completion
		canvas.draw_arc(center, ring_radius, 0.0, TAU, 64, Color(tint.r, tint.g, tint.b, 0.16 * alpha), 7.0, true)
		canvas.draw_arc(center, ring_radius, 0.0, TAU, 64, Color(tint.r, tint.g, tint.b, 0.95 * alpha), 2.4, true)
		return
	var color := Color(tint.r, tint.g, tint.b, 0.95 * opacity)
	canvas.draw_arc(center, radius, 0.0, TAU, 64, Color(0.02, 0.03, 0.05, 0.65 * opacity), 6.0, true)
	canvas.draw_arc(center, radius, 0.0, TAU, 64, Color(0.65, 0.75, 0.85, 0.22 * opacity), 2.4, true)
	if completion > 0.001:
		canvas.draw_arc(center, radius, -PI * 0.5, -PI * 0.5 + TAU * completion, 64, color, 3.2, true)


func path_point(note: Note, relative_beat: float, beat: float) -> Vector2:
	var chart := get_chart()
	if chart == null:
		return Vector2(INF, INF)
	return _path_screen_point(chart, note, relative_beat, beat, false)


static func path_erase_ranges(points: PackedVector2Array, from: Vector2, to: Vector2, radius: float) -> Array[Vector2]:
	# 返回被鼠标（或本帧鼠标扫过的线段）覆盖的时间比例区间。
	var ranges: Array[Vector2] = []
	if points.size() < 2:
		return ranges
	var segments := points.size() - 1
	var point_only := from.distance_to(to) < 0.5
	var start := -1
	for i in segments:
		var a := points[i]
		var b := points[i + 1]
		if not a.is_finite() or not b.is_finite():
			if start >= 0:
				ranges.append(Vector2(float(start) / float(segments), float(i) / float(segments)))
				start = -1
			continue
		var distance := INF
		if point_only:
			distance = from.distance_to(Geometry2D.get_closest_point_to_segment(from, a, b))
		else:
			var pair := Geometry2D.get_closest_points_between_segments(a, b, from, to)
			if pair.size() >= 2:
				distance = pair[0].distance_to(pair[1])
		if distance <= radius:
			if start < 0:
				start = i
		elif start >= 0:
			ranges.append(Vector2(float(start) / float(segments), float(i) / float(segments)))
			start = -1
	if start >= 0:
		ranges.append(Vector2(float(start) / float(segments), 1.0))
	return ranges


func _point_polyline_distance(points: PackedVector2Array, point: Vector2) -> float:
	var best := INF
	for i in points.size() - 1:
		var a := points[i]
		var b := points[i + 1]
		if not a.is_finite() or not b.is_finite():
			continue
		best = minf(best, point.distance_to(Geometry2D.get_closest_point_to_segment(point, a, b)))
	return best


static func merge_erase_ranges(ranges: Array, from_fraction: float, to_fraction: float) -> Array:
	var a := clampf(minf(from_fraction, to_fraction), 0.0, 1.0)
	var b := clampf(maxf(from_fraction, to_fraction), 0.0, 1.0)
	if a < 0.08:
		a = 0.0
	if b - a <= 0.002:
		return ranges
	var all: Array = ranges.duplicate(true)
	all.append({"from": a, "to": b})
	all.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return float(x.get("from", 0.0)) < float(y.get("from", 0.0)))
	var merged: Array = []
	for item in all:
		if merged.is_empty() or float(item.get("from", 0.0)) > float(merged[-1].get("to", 0.0)) + 0.035:
			merged.append({"from": float(item.get("from", 0.0)), "to": float(item.get("to", 0.0))})
		else:
			merged[-1]["to"] = maxf(float(merged[-1].get("to", 0.0)), float(item.get("to", 0.0)))
	return merged


func path_judgement_points(local_points: PackedVector2Array, beat: float) -> PackedVector2Array:
	var projected := PackedVector2Array()
	var chart := get_chart()
	if chart == null:
		return projected
	for point in local_points:
		projected.append(_path_local_screen(chart, point, beat))
	return projected


func path_judgement_scale() -> float:
	# Input tolerance follows the visible ring size, independently of cursor art.
	return maxf(1.0, _avg_radius_cache)


func set_path_erased_to(note: Note, fraction: float) -> void:
	# 试玩时只保留一个连续缺口：从头部到当前进度，轨迹始终是连续的一段。
	# 量化到 1/256：切口移动更细，采样缓存只在跨档时失效。
	var target := clampf(snappedf(fraction, 1.0 / 256.0), 0.0, 1.0)
	if target <= 0.004:
		return
	var current: Array = path_cuts.get(note.id, [])
	if current.size() == 1 and absf(float(current[0].get("to", -1.0)) - target) <= 0.001:
		return
	path_cuts[note.id] = [{"from": 0.0, "to": target}]
	path_cut_versions[note.id] = int(path_cut_versions.get(note.id, 0)) + 1
	if _overlay != null:
		_redraw_all()


func _add_path_erase_range(note: Note, from_fraction: float, to_fraction: float) -> void:
	var merged := merge_erase_ranges(path_cuts.get(note.id, []), from_fraction, to_fraction)
	if merged == path_cuts.get(note.id, []):
		return
	path_cuts[note.id] = merged
	path_cut_versions[note.id] = int(path_cut_versions.get(note.id, 0)) + 1
	if _overlay != null:
		_redraw_all()


func path_erased(note: Note, relative_beat: float) -> bool:
	if note.erased_at(relative_beat):
		return true
	var total := maxf(0.000001, note.duration())
	var p := clampf(relative_beat / total, 0.0, 1.0)
	for gap in path_cuts.get(note.id, []):
		if p >= float(gap.get("from", 0.0)) and p <= float(gap.get("to", 1.0)):
			return true
	for gap in path_sector_cuts.get(note.id, []):
		if p >= float(gap.get("from", 0.0)) and p <= float(gap.get("to", 1.0)):
			return true
	return false


## 8 分区（45°，边界在 22.5° + 45°k），和 8 个按键 / 车道对齐。
static func ring_sector(angle_deg: float) -> int:
	return int(floor((fposmod(angle_deg, 360.0) + 22.5) / 45.0)) % 8


## 一条 Path 的轨迹按环分区切出的分数区间：sector -> [{from,to}]。
## 结果缓存到 note 上，轨迹不变就不用重算。
func path_sector_ranges(note: Note) -> Dictionary:
	if _path_sector_cache.has(note):
		return _path_sector_cache[note]
	var result := {}
	var total := maxf(0.000001, note.duration())
	var pts: Array = note.trace_pts
	if pts.size() >= 2:
		var current := -1
		var start := 0.0
		var last_frac := 0.0
		for i in pts.size():
			var point: Dictionary = pts[i]
			var angle := fposmod(rad_to_deg(atan2(float(point.get("y", 0.0)), float(point.get("x", 0.0)))), 360.0)
			var sector := ring_sector(angle)
			var frac := clampf(float(point.get("db", 0.0)) / total, 0.0, 1.0)
			if sector != current:
				if current >= 0:
					if not result.has(current):
						result[current] = []
					(result[current] as Array).append({"from": start, "to": last_frac})
				current = sector
				start = frac
			last_frac = frac
		if current >= 0:
			if not result.has(current):
				result[current] = []
			(result[current] as Array).append({"from": start, "to": last_frac})
	_path_sector_cache[note] = result
	return result


## 星星扫到某个分区时，把该分区里这条 Path 的中段擦掉（头 10% / 尾 15% 保留）。
func cut_path_sector(note: Note, sector: int) -> void:
	var ranges: Array = (path_sector_ranges(note) as Dictionary).get(sector, [])
	if ranges.is_empty():
		return
	var cuts: Array = path_sector_cuts.get(note.id, [])
	var changed := false
	for span in ranges:
		var a := maxf(0.10, float(span.get("from", 0.0)))
		var b := minf(0.85, float(span.get("to", 0.0)))
		if b - a <= 0.01:
			continue
		var duplicate := false
		for old in cuts:
			if absf(float(old.get("from", 0.0)) - a) < 0.005 and absf(float(old.get("to", 0.0)) - b) < 0.005:
				duplicate = true
				break
		if duplicate:
			continue
		cuts.append({"from": a, "to": b})
		changed = true
	if not changed:
		return
	path_sector_cuts[note.id] = cuts
	path_cut_versions[note.id] = int(path_cut_versions.get(note.id, 0)) + 1
	if _overlay != null:
		_redraw_all()


func _path_local_screen(chart: Chart, local: Vector2, t: float, scale: float = 1.0) -> Vector2:
	var radius := local.length()
	if radius <= 0.0001:
		return project_design(Vector2.ZERO)
	var degrees := fposmod(rad_to_deg(atan2(local.y, local.x)), 360.0)
	var point := _fx_ring_point(chart, degrees, t)
	if point == Vector2.INF:
		return Vector2(INF, INF)
	return project_design(point * radius * clampf(scale, 0.0, 1.0))


## 批量投影 Path 采样；子类可覆盖这个 seam（测试用相对拍当屏幕坐标）。
func _path_screen_points(chart: Chart, note: Note, rels: PackedFloat32Array, beat: float) -> PackedVector2Array:
	var locals := PackedVector2Array()
	locals.resize(rels.size())
	for i in rels.size():
		locals[i] = _path_local_at_cached(note, rels[i])
	if _ring_arc_ready(chart, beat):
		var native := NativeDraw.local_points(_fx_table_points, _fx_table_gaps, locals,
			_ring_root.transform, _camera.get_camera_transform(), _camera.get_camera_projection(),
			_camera.get_viewport().get_visible_rect().size)
		if native.size() == locals.size():
			return native
	var design := PackedVector2Array()
	design.resize(rels.size())
	for i in rels.size():
		design[i] = _path_local_design(chart, locals[i], beat)
	return _project_design_points_keep(design)


func _path_local_at_cached(note: Note, relative_beat: float) -> Vector2:
	if not _path_local_cache.has(note):
		_path_local_cache[note] = {}
	var samples: Dictionary = _path_local_cache[note]
	if not samples.has(relative_beat):
		samples[relative_beat] = note.path_local_at(relative_beat)
	return samples[relative_beat]


func _path_screen_point(chart: Chart, note: Note, relative_beat: float, t: float, cache_sample: bool = true, scale: float = 1.0) -> Vector2:
	var local: Vector2
	if cache_sample:
		local = _path_local_at_cached(note, relative_beat)
	else:
		# The moving marker has a new relative time every frame; do not retain it.
		local = note.path_local_at(relative_beat)
	return _path_local_screen(chart, local, t, scale)


## 只有一套内置皮肤；条带/圆头的粗细都从这里读，不再提供切换。
static func skin_presets() -> Dictionary:
	return {
		"sticker": {"label": "街机贴纸", "scale": 1.28, "band": 1.20, "outline": 1.55, "glow": 0.15, "gloss": 0.0},
	}


func refresh_style() -> void:
	if _overlay != null:
		_redraw_all()


func _skin() -> Dictionary:
	if _skin_cache_key == note_skin and not _skin_cache.is_empty():
		return _skin_cache
	var presets := skin_presets()
	var chosen: Dictionary = presets.get(note_skin, {})
	if chosen.is_empty():
		chosen = presets["sticker"]
	_skin_cache = chosen.duplicate()
	_skin_cache["id"] = note_skin if presets.has(note_skin) else "sticker"
	_skin_cache_key = note_skin
	return _skin_cache


func _stroke_band(canvas, points: PackedVector2Array, color: Color, width: float, alpha: float = 1.0, size_scale: float = -1.0, glow_mul: float = 1.0) -> void:
	# 所有音符共用同一套描边/高光/发光，换肤只改参数，不改判定。
	# 条带本体一次三角带提交（见 NoteBand），横截面贴图负责黑边/白边/高光，
	# 中间透明区露出下面的纯色色芯。
	if points.size() < 2:
		return
	var skin := _skin()
	var k := float(skin["scale"]) if size_scale < 0.0 else size_scale
	var band := float(skin["band"]) if size_scale < 0.0 else 1.0
	var glow := float(skin["glow"])
	var w := width * k * band
	var core_width := maxf(3.0, w * 0.62)
	var glow_width := 0.0
	var glow_color := Color(0, 0, 0, 0)
	if glow > 0.01 and glow_mul > 0.01:
		glow_width = w + 18.0 * glow_mul
		glow_color = Color(color.r, color.g, color.b, 0.10 * glow * glow_mul * alpha)
	var core_color := Color(color.r, color.g, color.b, 0.94 * alpha)
	var edge_color := Color(1, 1, 1, alpha)
	var edge_width := NoteSkin.band_outer(skin, w)
	var sink: DrawSink = canvas if canvas is DrawSink else null
	var target: CanvasItem = sink.direct() if sink != null else canvas
	# 底光 + 色芯 + 白边攒进本层批次（同一张图集），整层一次提交。
	if sink != null and sink.band_merged(points, core_width, edge_width, core_color, edge_color,
			glow_width, glow_color):
		return
	if sink != null:
		sink.flush()
	if glow_width > 0.0:
		target.draw_polyline(points, glow_color, glow_width, false)
	NoteBand.draw(target, points, core_width, NoteSkin.band_core(), core_color)
	NoteBand.draw(target, points, edge_width, NoteSkin.band_edge(skin, w), edge_color)


## 同一折线的多条 AA 描边合成一次 triangle array 提交（外圈/芯/高光一次画完）。
## 后端缺失时逐条 draw_polyline，顺序和画面都与原来相同。
func _aa_stack(canvas, points: PackedVector2Array, widths: PackedFloat64Array,
		colors: PackedColorArray) -> void:
	# 合批层里逐条攒进同一份几何（原生 aa_stack 的几何完全相同）；否则走原生整批提交。
	if canvas is DrawSink:
		canvas.polyline_stack(points, widths, colors)
		return
	if points.size() >= 2:
		var batch := NativeDraw.aa_stack(points, widths, colors)
		if not batch.is_empty() and not (batch["points"] as PackedVector2Array).is_empty():
			RenderingServer.canvas_item_add_triangle_array(canvas.get_canvas_item(),
				batch["indices"], batch["points"], batch["colors"])
			return
	for i in widths.size():
		canvas.draw_polyline(points, colors[i], widths[i], true)


## 一批不同折线的 AA 描边：offsets 每两条一组（首、尾），折线之间可以共用点。
## 后端缺失时逐条 draw_polyline，顺序和画面都与原来相同。
func _aa_batch(canvas, points: PackedVector2Array, offsets: PackedInt32Array,
		widths: PackedFloat64Array, colors: PackedColorArray) -> void:
	if canvas is DrawSink:
		for i in widths.size():
			var run := points.slice(offsets[i * 2], offsets[i * 2 + 1])
			if run.size() >= 2:
				canvas.draw_polyline(run, colors[i], widths[i], true)
		return
	if not offsets.is_empty():
		var batch := NativeDraw.aa_batch(points, offsets, widths, colors)
		if not batch.is_empty() and not (batch["points"] as PackedVector2Array).is_empty():
			RenderingServer.canvas_item_add_triangle_array(canvas.get_canvas_item(),
				batch["indices"], batch["points"], batch["colors"])
			return
	for i in widths.size():
		var run := points.slice(offsets[i * 2], offsets[i * 2 + 1])
		if run.size() >= 2:
			canvas.draw_polyline(run, colors[i], widths[i], true)


## 环上的圆：星头的落点标记（不再包含星星本体）。
func _draw_path_circle(canvas: DrawSink, point: Vector2, scale: float, color: Color, alpha: float, ring_mul: float = 1.0) -> void:
	if not _valid_point(point):
		return
	var s := clampf(scale, 0.2, 2.0) * PATH_HEAD_GROW * float(_skin()["scale"]) * PATH_SIZE_SCALE * PATH_HEAD_SCALE
	_blit_sized(canvas, NoteSkin.soft_dot(), point, 62.0 * s * ring_mul, Color(color.r, color.g, color.b, 0.16 * alpha))
	_blit_sized(canvas, NoteSkin.dot_core(), point, 48.0 * s * ring_mul, Color(0, 0, 0, 0.30 * alpha))
	_blit_sized(canvas, NoteSkin.ring_line(), point, 48.0 * s * ring_mul, Color(1, 1, 1, 0.30 * alpha))


func _draw_star_filled(canvas: DrawSink, point: Vector2, radius: float, color: Color, alpha: float = 1.0) -> void:
	# 星形直接用多边形画：下落和爆点放大时半径每帧都在变，
	# 走贴图会为每个 2px 桶各烘一张（单张 5–10ms），正是“星星一出现就卡”的来源。
	if canvas.star(point, radius, color, alpha):
		return
	canvas.draw_colored_polygon(_star_polygon(point, radius * 1.05), Color(0, 0, 0, 0.80 * alpha))
	canvas.draw_colored_polygon(_star_polygon(point, radius), Color(1, 1, 1, alpha))
	canvas.draw_colored_polygon(_star_polygon(point, radius * 0.86), Color(color.r, color.g, color.b, alpha))
	canvas.draw_circle(point, radius * 0.22, Color(0, 0, 0, 0.82 * alpha))


static func _star_polygon(point: Vector2, radius: float) -> PackedVector2Array:
	var native := NativeDraw.spiky(point, -PI * 0.5, radius, radius * 0.45, 5)
	if not native.is_empty():
		return native
	var points := PackedVector2Array()
	for i in 10:
		var angle := -PI * 0.5 + TAU * float(i) / 10.0
		var r := radius if i % 2 == 0 else radius * 0.45
		points.append(point + Vector2(cos(angle), sin(angle)) * r)
	return points


func _blit_texture(canvas, texture: Texture2D, point: Vector2, color: Color) -> void:
	var half := Vector2(texture.get_size()) * 0.5
	canvas.draw_texture_rect(texture, Rect2(point - half, half * 2.0), false, color)


func _blit_sized(canvas: DrawSink, texture: Texture2D, point: Vector2, diameter: float, color: Color) -> void:
	var half := diameter * 0.5
	canvas.draw_texture_rect(texture, Rect2(point - Vector2(half, half), Vector2(diameter, diameter)), false, color)


func _draw_path_tail(canvas: DrawSink, point: Vector2, top: bool, scale: float = 1.0, color: Color = UITheme.GOLD, dim: float = 1.0) -> void:
	if not _valid_point(point):
		return
	var alpha := (1.0 if top else 0.45) * dim
	var s := clampf(scale, 0.2, 2.0) * float(_skin()["scale"]) * PATH_SIZE_SCALE
	# 尾部不再画星星，只留一个细环标记终点。
	_blit_sized(canvas, NoteSkin.soft_dot(), point, 16.0 * s, Color(color.r, color.g, color.b, 0.08 * alpha))
	_blit_sized(canvas, NoteSkin.ring_line(), point, 13.0 * s, Color(color.r, color.g, color.b, 0.70 * alpha))


func _hold_node_screen(chart: Chart, note: Note, relative_beat: float, relative_angle: float, t: float) -> Vector2:
	var duration := maxf(0.001, note.duration())
	var q := clampf(relative_beat / duration, 0.0, 1.0)
	var angle := fposmod(note.angle + relative_angle, 360.0)
	var data := _boundary_point(chart, angle / 360.0, t)
	if bool(data.get("gap", false)):
		return Vector2(INF, INF)
	var center := project_design(Vector2.ZERO)
	var boundary := project_design(data.point)
	return center.lerp(boundary, 0.25).lerp(boundary, q)


## Hold 头/尾共用的圆角金条贴图。strength 缩放白边和色芯（尾部略暗，形状完全一样）。
func _draw_hold_cap_band(canvas: DrawSink, band_a: Vector2, band_b: Vector2, fade: float,
		tint: Color = UITheme.GOLD, strength: float = 1.0) -> void:
	var ns := _note_scale()
	var band_w := 16.0 * ns
	var edge := 6.0 * ns * 0.5
	var a := fade * strength
	var cap_color := Color(1, 1, 1, a)
	var core_color := Color(tint.r, tint.g, tint.b, 0.95 * a)
	if canvas.atlas.size() > 0:
		# 白边 + 色芯两条横截面一次提交；端点圆头用同图集图块各一次。
		var cap_v := canvas.section_v("hold_cap")
		var white := canvas.white_uv()
		var white_v := canvas.section_v("white")
		var outer_w := NoteSkin.hold_cap_outer(band_w, edge)
		if canvas.band_runs(PackedVector2Array([band_a, band_b, band_a, band_b]),
				PackedInt32Array([0, 2, 4]),
				PackedFloat64Array([outer_w * 0.5, band_w * 0.31]),
				PackedColorArray([cap_color, core_color]),
				PackedFloat64Array([canvas.section_u("hold_cap"), white.x]),
				PackedFloat64Array([cap_v.x, white_v.x]),
				PackedFloat64Array([cap_v.y, white_v.y])):
			# 两个端点的盘/环按点交错画：端点靠得很近时，先盘后环的顺序不能变。
			for point in [band_a, band_b]:
				_blit_sized(canvas, NoteSkin.dot_core(), point, band_w,
					Color(tint.r, tint.g, tint.b, 0.95 * a))
				_blit_sized(canvas, NoteSkin.ring_line(), point, band_w,
					Color(1, 1, 1, 0.92 * a))
			canvas.lines(PackedVector2Array([
				band_a + Vector2(0, -band_w * 0.18), band_b + Vector2(0, -band_w * 0.18)]),
				PackedFloat64Array([band_w * 0.18]),
				PackedColorArray([Color(1, 1, 0.94, 0.45 * a)]))
			return
	if not canvas.section_band(PackedVector2Array([band_a, band_b]),
			NoteSkin.hold_cap_outer(band_w, edge), "hold_cap", cap_color):
		canvas.flush()
		NoteBand.draw(canvas.direct(), PackedVector2Array([band_a, band_b]),
			NoteSkin.hold_cap_outer(band_w, edge), NoteSkin.hold_cap_edge(band_w, edge), cap_color)
	if not canvas.section_band(PackedVector2Array([band_a, band_b]), band_w * 0.62, "white",
			core_color):
		canvas.flush()
		NoteBand.draw(canvas.direct(), PackedVector2Array([band_a, band_b]), band_w * 0.62,
			NoteSkin.band_core(), core_color)
	# 两端圆头：染色盘 + 白环，和整条的横截面同一套颜色。
	for point in [band_a, band_b]:
		_blit_sized(canvas, NoteSkin.dot_core(), point, band_w, Color(tint.r, tint.g, tint.b, 0.95 * a))
		_blit_sized(canvas, NoteSkin.ring_line(), point, band_w, Color(1, 1, 1, 0.92 * a))
	canvas.draw_line(band_a + Vector2(0, -band_w * 0.18), band_b + Vector2(0, -band_w * 0.18),
		Color(1, 1, 0.94, 0.45 * a), band_w * 0.18, false)


## 直长条 = 一个从圆心张开的扇形。整根条按**同一个径向速度**往判定环落：
## 头部（外缘）在 pre 拍内从圆心走到环上，尾部（内缘）晚 duration 拍跟随，
## 所以看起来是匀速下落，而不是"先快速长出来再慢慢收"。
## part 0 = 身体，1 = 头/尾/高亮；分两遍画，同角度的 Hold 头永远压在身体上层。
func _draw_hold_sector(canvas: DrawSink, fade: float, hide_head: bool, tint: Color, part: int,
		highlight: bool, inner_scale: float, outer_from: int, inner_from: int, geom_len: int,
		body_prefilled: bool) -> void:
	if geom_len < 2:
		return
	var outer_pts := _hold_arc_outer_pts
	var inner_pts := _hold_arc_inner_pts
	if canvas.atlas.size() > 0:
		if part == 0:
			var body_color := Color(tint.r, tint.g, tint.b, fade)
			var tail := geom_len > 1 and inner_scale > 0.002
			var tail_alpha := lerpf(0.35, 1.0, clampf(inner_scale, 0.0, 1.0)) if tail else 0.0
			if not body_prefilled:
				_hb_inner.append_array(inner_pts.slice(inner_from, inner_from + geom_len))
				_hb_inner_offsets.append(_hb_inner.size())
				_hb_outer.append_array(outer_pts.slice(outer_from, outer_from + geom_len))
				_hb_outer_offsets.append(_hb_outer.size())
			_hb_body_colors.append(body_color)
			_hb_outer_white.append(Color(1, 1, 1, 0.72 * fade))
			_hb_outer_tint.append(Color(tint.r, tint.g, tint.b, 0.95 * fade))
			_hb_inner_tint.append(Color(tint.r, tint.g, tint.b, tail_alpha * fade))
			_hb_inner_white.append(Color(1, 1, 1, 0.28 * tail_alpha * fade))
			_hb_has_tail.append(1 if tail else 0)
			_hb_edge_colors.append(Color(1, 1, 1, 0.30 * fade))
			_hb_has_edge.append(1 if geom_len > 1 else 0)
			return
		if not hide_head:
			_hc_a.append(outer_pts[outer_from])
			_hc_b.append(outer_pts[outer_from + geom_len - 1])
			_hc_fade.append(fade)
			_hc_tint.append(tint)
			_hc_highlight.append(1 if highlight else 0)
		if inner_scale > 0.002:
			_hc_a.append(inner_pts[inner_from])
			_hc_b.append(inner_pts[inner_from + geom_len - 1])
			_hc_fade.append(fade * HOLD_TAIL_CAP_STRENGTH)
			_hc_tint.append(tint)
			_hc_highlight.append(0)
		return
	var outer := outer_pts.slice(outer_from, outer_from + geom_len)
	var inner := inner_pts.slice(inner_from, inner_from + geom_len)
	if part == 0:
		# 身体是一张内暗外亮的横截面贴图，一条三角带画完；颜色和淡出走顶点色。
		var body_color := Color(tint.r, tint.g, tint.b, fade)
		var native_body := false
		if canvas.atlas.size() > 0 and inner.size() >= 2:
			native_body = canvas.pairs_runs(inner, PackedInt32Array([0, inner.size()]),
				outer, PackedInt32Array([0, outer.size()]),
				PackedColorArray([body_color]), "hold_grad")
		if native_body:
			var flat := PackedVector2Array()
			var offsets := PackedInt32Array([0])
			var widths := PackedFloat64Array()
			var cols := PackedColorArray()
			flat.append_array(outer)
			offsets.append(flat.size())
			widths.append(2.0)
			cols.append(Color(1, 1, 1, 0.72 * fade))
			flat.append_array(outer)
			offsets.append(flat.size())
			widths.append(1.0)
			cols.append(Color(tint.r, tint.g, tint.b, 0.95 * fade))
			var tail := inner.size() > 1 and inner_scale > 0.002
			var tail_alpha := 0.0
			if tail:
				tail_alpha = lerpf(0.35, 1.0, clampf(inner_scale, 0.0, 1.0))
				flat.append_array(inner)
				offsets.append(flat.size())
				widths.append(3.0)
				cols.append(Color(tint.r, tint.g, tint.b, tail_alpha * fade))
				flat.append_array(inner)
				offsets.append(flat.size())
				widths.append(1.2)
				cols.append(Color(1, 1, 1, 0.28 * tail_alpha * fade))
			canvas.polylines_runs(flat, offsets, widths, cols, false)
			if outer.size() == inner.size() and outer.size() > 1:
				var edge_alpha := 0.30 * fade
				canvas.lines(PackedVector2Array([outer[0], inner[0], outer[-1], inner[-1]]),
					PackedFloat64Array([1.0, 1.0]),
					PackedColorArray([Color(1, 1, 1, edge_alpha), Color(1, 1, 1, edge_alpha)]))
			return
		if not canvas.pairs(inner, outer, "hold_grad", body_color):
			canvas.flush()
			NoteBand.draw_pairs(canvas.direct(), inner, outer, NoteSkin.hold_gradient(), body_color)
		# 外弧：贴着判定环的高亮边。
		canvas.draw_polyline(outer, Color(1, 1, 1, 0.72 * fade), 2.0, false)
		canvas.draw_polyline(outer, Color(tint.r, tint.g, tint.b, 0.95 * fade), 1.0, false)
		# 内弧：长条尾端，往判定环方向收缩；越窄越亮。
		if inner.size() > 1 and inner_scale > 0.002:
			var tail_alpha := lerpf(0.35, 1.0, clampf(inner_scale, 0.0, 1.0))
			canvas.draw_polyline(inner, Color(tint.r, tint.g, tint.b, tail_alpha * fade), 3.0, false)
			canvas.draw_polyline(inner, Color(1, 1, 1, 0.28 * tail_alpha * fade), 1.2, false)
		# 两侧的径向边，让扇形边界清楚。
		if outer.size() == inner.size() and outer.size() > 1:
			var edge_alpha := 0.30 * fade
			canvas.draw_line(outer[0], inner[0], Color(1, 1, 1, edge_alpha), 1.0, false)
			canvas.draw_line(outer[-1], inner[-1], Color(1, 1, 1, edge_alpha), 1.0, false)
		return
	# 头部：圆角金条 + 白色内高光（世界计划式的圆润端头）；尾部虚化。
	if outer.size() > 1 and not hide_head:
		if highlight and canvas.atlas.size() > 0:
			# 下一颗要按的 Hold：头带外再垫一层柔光，叠在一起时先看它。
			canvas.lines(PackedVector2Array([outer[0], outer[outer.size() - 1],
				outer[0], outer[outer.size() - 1]]),
				PackedFloat64Array([30.0 * _note_scale(), 24.0 * _note_scale()]),
				PackedColorArray([Color(tint.r, tint.g, tint.b, 0.22 * fade),
					Color(1, 1, 1, 0.30 * fade)]))
		elif highlight:
			canvas.draw_line(outer[0], outer[outer.size() - 1], Color(tint.r, tint.g, tint.b, 0.22 * fade), 30.0 * _note_scale(), false)
			canvas.draw_line(outer[0], outer[outer.size() - 1], Color(1, 1, 1, 0.30 * fade), 24.0 * _note_scale(), false)
		_draw_hold_cap_band(canvas, outer[0], outer[outer.size() - 1], fade, tint)
	if inner.size() > 1 and inner_scale > 0.002:
		_draw_hold_cap_band(canvas, inner[0], inner[inner.size() - 1], fade, tint, HOLD_TAIL_CAP_STRENGTH)


## 同角度多颗 Hold 的深度：越晚到越淡，先到的保持实心；下限 0.65 保证还看得见。
static func hold_stack_alpha(lead_beats: float, pre_beats: float) -> float:
	var k := clampf(lead_beats / maxf(0.5, pre_beats * 2.0), 0.0, 1.0)
	return lerpf(1.0, 0.65, k)


func _draw_holds(canvas: DrawSink, chart: Chart, t: float, pre: float) -> void:
	_hb_inner.resize(0)
	_hb_outer.resize(0)
	_hb_inner_offsets.resize(0)
	_hb_inner_offsets.append(0)
	_hb_outer_offsets.resize(0)
	_hb_outer_offsets.append(0)
	_hb_body_colors.clear()
	_hb_outer_white.clear()
	_hb_outer_tint.clear()
	_hb_inner_tint.clear()
	_hb_inner_white.clear()
	_hb_edge_colors.clear()
	_hb_has_tail.clear()
	_hb_has_edge.clear()
	_hc_a.resize(0)
	_hc_b.resize(0)
	_hc_fade.resize(0)
	_hc_tint.clear()
	_hc_highlight.clear()
	_hold_notes_buf.clear()
	_hold_body_fades.clear()
	_hold_cap_fades.clear()
	_hold_hide_heads.clear()
	_hold_tints.clear()
	_hold_outer_scales.clear()
	_hold_inner_scales.clear()
	_hold_geom_outer_from.clear()
	_hold_geom_inner_from.clear()
	_hold_geom_len.clear()
	_hold_arc_starts.clear()
	_hold_arc_spans.clear()
	_hold_arc_steps.clear()
	_hold_arc_scales.clear()
	_hold_pulls_outer.clear()
	_hold_pulls_inner.clear()
	# 回溯窗口按真实最长音符算：写死 128 拍会白扫上千颗短音符。
	var back := pre * _max_group_speed_ratio(chart)
	# 按拍降序遍历排序缓存（等价于旧的 sort_custom，但不再每帧排序）。
	var slice := _notes_slice(chart, t - back - chart.max_note_length_beats(), t + pre + 0.3)
	var cache := _sorted_notes_cache
	var notes := _hold_notes_buf
	var next_id := -1
	var next_lead := INF
	for i in range(slice.y - 1, slice.x - 1, -1):
		var note: Note = cache[i]
		if note.type != "hold":
			continue
		var st := _hold_static(chart, note)
		if t < st.spawn_beat or t > note.end_beat + maxf(0.3, st.end_fade):
			continue
		var state := note_state(note.id)
		var tint := st.tint
		var group_mul := _group_alpha(chart, note.group_id)
		var fade_beats := st.end_fade
		var fade := 1.0
		if state == "hit":
			fade = clampf(1.0 - (t - float(note_state_beats.get(note.id, note.end_beat))) / fade_beats, 0.0, 1.0)
		elif state == "miss":
			if not note_state_beats.has(note.id):
				continue
			fade = clampf(1.0 - (t - float(note_state_beats[note.id])) / 0.24, 0.0, 1.0)
		elif t > note.end_beat:
			fade = clampf(1.0 - (t - note.end_beat) / fade_beats, 0.0, 1.0)
		if state == "slip":
			fade *= HOLD_SLIP_DIM
		fade *= group_mul
		if fade <= 0.01:
			continue
		var hide_head := state == "holding" or state == "slip" or t >= note.end_beat
		var lead := note.beat - t
		var depth := hold_stack_alpha(lead, pre)
		if lead >= -0.02 and lead < next_lead:
			next_lead = lead
			next_id = note.id
		# 视觉头和尾都要跟判定带一样吃 hs；否则 HS≠1 的导入谱上，头会画在判定位置后面。
		var outer_scale := clampf((t - st.spawn_beat) / st.hold_read * st.speed, 0.0, 1.0)
		if outer_scale <= 0.005:
			continue
		var inner_scale := clampf((t - note.beat - st.hold_duration + st.hold_read) / st.hold_read * st.speed, 0.0, 1.0)
		notes.append(note)
		_hold_body_fades.append(fade * depth)
		_hold_cap_fades.append(fade * lerpf(1.0, 0.85, clampf(lead / maxf(0.5, pre * 2.0), 0.0, 1.0)))
		_hold_hide_heads.append(1 if hide_head else 0)
		_hold_tints.append(tint)
		_hold_outer_scales.append(outer_scale)
		_hold_inner_scales.append(inner_scale)
		_hold_geom_outer_from.append(0)
		_hold_geom_inner_from.append(0)
		_hold_geom_len.append(0)
		_hold_arc_starts.append(note.angle - st.hold_half)
		_hold_arc_spans.append(st.hold_width)
		_hold_arc_steps.append(st.hold_steps)
		_hold_arc_scales.append(1.0)
		_hold_pulls_outer.append(outer_scale)
		_hold_pulls_inner.append(inner_scale)
	var count := notes.size()
	if count == 0:
		return
	var outer_pts := PackedVector2Array()
	var inner_pts := PackedVector2Array()
	var outer_offsets := PackedInt32Array()
	var inner_offsets := PackedInt32Array()
	var prefilled := false
	if _ring_arc_ready(chart, t):
		# 整层外缘/内缘各一次采样；split=false 时缺口点跳过、各保持一段。
		var ring_xform := _ring_root.transform
		var cam_xform := _camera.get_camera_transform()
		var cam_proj := _camera.get_camera_projection()
		var view_size := _camera.get_viewport().get_visible_rect().size
		var outer_layer := NativeDraw.arc_runs_layer(_fx_table_points, _fx_table_gaps,
			_hold_arc_starts, _hold_arc_spans, _hold_arc_steps, _hold_arc_scales,
			_hold_pulls_outer, false, ring_xform, cam_xform, cam_proj, view_size)
		if not outer_layer.is_empty():
			var inner_layer := NativeDraw.arc_runs_layer(_fx_table_points, _fx_table_gaps,
				_hold_arc_starts, _hold_arc_spans, _hold_arc_steps, _hold_arc_scales,
				_hold_pulls_inner, false, ring_xform, cam_xform, cam_proj, view_size)
			if not inner_layer.is_empty():
				outer_pts = outer_layer["points"]
				outer_offsets = outer_layer["offsets"]
				var oruns: PackedInt32Array = outer_layer["runs"]
				inner_pts = inner_layer["points"]
				inner_offsets = inner_layer["offsets"]
				var iruns: PackedInt32Array = inner_layer["runs"]
				for r in oruns.size():
					var e := oruns[r]
					if e < count:
						_hold_geom_outer_from[e] = outer_offsets[r]
				for r in iruns.size():
					var e := iruns[r]
					if e < count:
						_hold_geom_inner_from[e] = inner_offsets[r]
				var aligned := oruns.size() == count and iruns.size() == count
				if aligned:
					for r in count:
						if oruns[r] != r or iruns[r] != r:
							aligned = false
							break
				if aligned:
					for r in count:
						_hold_geom_len[r] = outer_offsets[r + 1] - outer_offsets[r]
					prefilled = true
				else:
					for r in oruns.size():
						var e := oruns[r]
						if e < count:
							_hold_geom_len[e] = outer_offsets[r + 1] - outer_offsets[r]
	# 个别缺口/无效元素走逐颗回退，几何追加到同一份点阵末尾。
	for e in count:
		if _hold_geom_len[e] < 2:
			var note := notes[e]
			var st := _hold_static(chart, note)
			var fallback_outer := PackedVector2Array()
			var fallback_inner := PackedVector2Array()
			var center := project_design(Vector2.ZERO)
			for j in st.hold_steps + 1:
				var angle := note.angle - st.hold_half + st.hold_width * float(j) / float(st.hold_steps)
				var data := _boundary_point(chart, fposmod(angle, 360.0) / 360.0, t)
				if bool(data.get("gap", false)):
					continue
				var edge := project_design(data.point)
				fallback_outer.append(center.lerp(edge, _hold_outer_scales[e]))
				fallback_inner.append(center.lerp(edge, _hold_inner_scales[e]))
			_hold_geom_outer_from[e] = outer_pts.size()
			outer_pts.append_array(fallback_outer)
			_hold_geom_inner_from[e] = inner_pts.size()
			inner_pts.append_array(fallback_inner)
			_hold_geom_len[e] = fallback_outer.size()
	_hold_arc_outer_pts = outer_pts
	_hold_arc_inner_pts = inner_pts
	if prefilled:
		_hb_inner = inner_pts
		_hb_outer = outer_pts
		_hb_inner_offsets = inner_offsets
		_hb_outer_offsets = outer_offsets
	# 身体按 beat 降序：先到的最后画，叠在上面；后到的整体更淡。
	for idx in count:
		_draw_hold_sector(canvas, _hold_body_fades[idx], _hold_hide_heads[idx] != 0,
			_hold_tints[idx], 0, false, _hold_inner_scales[idx],
			_hold_geom_outer_from[idx], _hold_geom_inner_from[idx], _hold_geom_len[idx], prefilled)
	if _hb_outer_offsets.size() > 1:
		canvas.hold_body_layer(_hb_inner, _hb_inner_offsets, _hb_outer, _hb_outer_offsets,
			_hb_body_colors, _hb_outer_white, _hb_outer_tint, _hb_inner_tint,
			_hb_inner_white, _hb_edge_colors, _hb_has_tail, _hb_has_edge, "hold_grad")
	# 头/尾/按住标记统一最后画：同角度叠在一起时，每个 Hold 的头都看得见。
	for idx in count:
		_draw_hold_sector(canvas, _hold_cap_fades[idx], _hold_hide_heads[idx] != 0,
			_hold_tints[idx], 1, notes[idx].id == next_id, _hold_inner_scales[idx],
			_hold_geom_outer_from[idx], _hold_geom_inner_from[idx], _hold_geom_len[idx], false)
	if not _hc_a.is_empty():
		var ns := _note_scale()
		var band_w := 16.0 * ns
		var edge := 6.0 * ns * 0.5
		canvas.hold_cap_layer(_hc_a, _hc_b, _hc_fade, _hc_tint, _hc_highlight, band_w,
			NoteSkin.hold_cap_outer(band_w, edge), ns)


func _draw_notes(canvas: DrawSink, chart: Chart, t: float, pre: float) -> void:
	var visible: Array[Note] = _visible_notes_buf
	visible.clear()
	# 试玩里音符留到判定出来为止（MISS 窗口最长 0.3s），编辑器预览仍只多留 0.3 拍。
	_collect_draw_notes(chart, t, 2.0 if playtest_mode else 0.3, visible)
	if _draw_notes_native(canvas, chart, t, visible):
		return
	for note in visible:
		if note_is_retired(note_state(note.id)):
			continue
		match note.type:
			"tap":
				_draw_tap_note(canvas, chart, note, t, pre)
			"anchor":
				_draw_anchor(canvas, chart, note, t)
			"bell":
				_draw_bell(canvas, chart, note, t)


## 整层音符一次原生提交：采样、条带、双押线、菱形都在原生层；
## 圆头仍由 MultiMesh 子节点提交，所以原生返回每颗的圆心/半径/颜色。
func _draw_notes_native(canvas: DrawSink, chart: Chart, t: float,
		visible: Array[Note]) -> bool:
	if canvas.atlas.is_empty() or not _ring_arc_ready(chart, t):
		return false
	var ns := _note_scale()
	if _note_setup_rev != _atlas_rev or _note_setup_ns != ns or _note_setup.is_empty():
		var skin := _skin()
		var band_width := 18.0 * ns * float(skin["scale"]) * float(skin["band"])
		var anchor_r := 9.0 * maxf(1.0, ns)
		var bell_r := 9.0 * ns
		var anchor_fill := NoteSkin.diamond_fill(anchor_r * 0.40)
		var anchor_shell := NoteSkin.diamond_shell(anchor_r)
		var bell_fill := NoteSkin.diamond_fill(bell_r * 0.40)
		var bell_shell := NoteSkin.diamond_shell(bell_r)
		_note_setup = {
			"band_width": band_width,
			"core_half": maxf(3.0, band_width * 0.62) * 0.5,
			"edge_half": NoteSkin.band_outer(skin, band_width) * 0.5,
			"cap_scale": ns * float(skin["scale"]),
			"glow": float(skin["glow"]),
			"white": canvas.white_uv(),
			"edge_v": canvas.section_v("note_edge"),
			"edge_u": canvas.section_u("note_edge"),
			"glyphs": {
				"anchor_fill_uv": canvas.atlas["tile"]["diamond_fill"],
				"anchor_fill_size": anchor_fill.get_size(),
				"anchor_shell_uv": canvas.atlas["tile"]["diamond_shell"],
				"anchor_shell_size": anchor_shell.get_size(),
				"bell_fill_uv": canvas.atlas["tile"]["diamond_fill_bell"],
				"bell_fill_size": bell_fill.get_size(),
				"bell_shell_uv": canvas.atlas["tile"]["diamond_shell_bell"],
				"bell_shell_size": bell_shell.get_size(),
			},
		}
		_note_setup_rev = _atlas_rev
		_note_setup_ns = ns
	var band_width: float = _note_setup["band_width"]
	var core_half: float = _note_setup["core_half"]
	var edge_half: float = _note_setup["edge_half"]
	var cap_scale: float = _note_setup["cap_scale"]
	var glow: float = _note_setup["glow"]
	var white: Vector2 = _note_setup["white"]
	var edge_v: Vector2 = _note_setup["edge_v"]
	var edge_u: float = _note_setup["edge_u"]
	var glyphs: Dictionary = _note_setup["glyphs"]
	var starts := _note_starts
	var spans := _note_spans
	var steps := _note_steps
	var scales := _note_scales
	var kinds := _note_kinds
	var tints := _note_tints
	var alphas := _note_alphas
	var link_a := _note_link_a
	var link_b := _note_link_b
	var partner_alphas := _note_partner_alphas
	starts.clear()
	spans.clear()
	steps.clear()
	scales.clear()
	kinds.clear()
	tints.clear()
	alphas.clear()
	link_a.clear()
	link_b.clear()
	partner_alphas.clear()
	var current_ms := _chart_ms_at(chart, t)
	var sweep_bells: Array[Note] = _sweep_bells_buf
	sweep_bells.clear()
	for note in visible:
		if _has_sweep_chain and note.type == "bell" \
				and bool(path_judgement_states.get(note.id, {}).get("sweep_chain", false)):
			sweep_bells.append(note)
		if note_is_retired(note_state(note.id)):
			continue
		var st: NoteStaticState = _note_static(chart, note)
		var kind := st.kind
		if kind < 0:
			continue
		var angle := st.angle
		var width := st.width
		# 零宽 Tap 只画一个点，交回旧路径。
		if width <= 0.05:
			return false
		var tint: Color = st.tint
		var alpha: float = _group_alpha(chart, note.group_id)
		var partner_alpha := 0.0
		var la := Vector2(INF, INF)
		var lb := Vector2(INF, INF)
		if kind == 1:
			if alpha <= 0.001 or not _valid_point(_anchor_screen_point(chart, note, t)):
				continue
			var partner: Note = chart.anchor_partner(note)
			if partner != null and note.id < partner.id 					and not note_is_retired(note_state(partner.id)):
				var landing: Vector2 = _anchor_screen_point(chart, note, t)
				var partner_point: Vector2 = _anchor_screen_point(chart, partner, t)
				var offset: Vector2 = partner_point - landing
				if _valid_point(landing) and _valid_point(partner_point) 						and offset.length_squared() > 4.0:
					var inset: Vector2 = offset.limit_length(68.0 * maxf(1.0, ns)) * 0.25
					la = landing + inset
					lb = partner_point - inset
					partner_alpha = _group_alpha(chart, partner.group_id)
		starts.append(angle - width * 0.5)
		spans.append(width)
		steps.append(st.steps)
		scales.append(_note_visual_radius_state(note, st, current_ms))
		kinds.append(kind)
		tints.append(tint)
		alphas.append(alpha)
		link_a.append(la)
		link_b.append(lb)
		partner_alphas.append(partner_alpha)
	if starts.is_empty():
		return false
	var result := canvas.note_layer(_fx_table_points, _fx_table_gaps, starts, spans, steps,
		scales, kinds, tints, alphas, link_a, link_b, partner_alphas, core_half, edge_half,
		band_width, glow, 0.35 if note_glow else 0.0, white.x, white.y,
		edge_u, edge_v.x, edge_v.y, ANCHOR_LINK_WIDTH * maxf(1.0, ns), cap_scale, glyphs,
		_ring_root.transform, _camera.get_camera_transform(),
		_camera.get_camera_projection(), _camera.get_viewport().get_visible_rect().size)
	if result.is_empty():
		return false
	var cap_pos: PackedVector2Array = result["cap_pos"]
	var cap_rad: PackedFloat64Array = result["cap_rad"]
	var cap_col: PackedColorArray = result["cap_col"]
	var cap_alpha: PackedFloat64Array = result["cap_alpha"]
	_cap_pos.append_array(cap_pos)
	_cap_col.append_array(cap_col)
	for i in cap_rad.size():
		_cap_rad.append(cap_rad[i])
		_cap_alpha.append(cap_alpha[i])
	# 扫键串的铃判定圈仍在这里补画（原生层没有判定状态）。
	for note in sweep_bells:
		var alpha := chart.group_alpha(note.group_id) / 255.0
		var st: NoteStaticState = _note_static(chart, note)
		var halo := _bell_ring_point(chart, note.angle, t,
			_note_visual_radius_state(note, st, current_ms))
		if halo.is_finite():
			var tint: Color = st.tint
			canvas.draw_arc(halo, BELL_CHAIN_TOLERANCE * ns, 0.0, TAU, 64,
				Color(tint.r, tint.g, tint.b, 0.2 * alpha), 1.6, true)
	var centers: PackedVector2Array = result["centers"]
	if show_debug:
		for e in centers.size():
			if kinds[e] != 0 or not _valid_point(centers[e]):
				continue
			var note: Note = visible[e] if e < visible.size() else null
			var tint := tints[e]
			canvas.draw_string(UITheme.bold_font(), centers[e] + Vector2(-12, -22),
				"TAP", HORIZONTAL_ALIGNMENT_LEFT, -1, 9,
				Color(tint.r, tint.g, tint.b, 0.85))
	return true


## Tap/Anchor/Bell 的可见集合：按拍降序遍历排序缓存；同拍插到层级较低的音符后面，
## 等价于旧的 sort_custom(拍降序, rank 升序)，但拍号降序时只比一次就停。
func _collect_draw_notes(chart: Chart, t: float, tail_beats: float, out: Array[Note]) -> void:
	var window := _beat_window(chart, t, 0.1, 0.1)
	var slice := _notes_slice(chart, window.x, window.y)
	var cache := _sorted_notes_cache
	for i in range(slice.y - 1, slice.x - 1, -1):
		var note: Note = cache[i]
		var kind := note.type
		if kind == "path" or kind == "hold" or kind == "seek":
			continue
		if t < _note_static(chart, note).spawn_beat or t > note.beat + tail_beats:
			continue
		var at := out.size()
		if at > 0 and is_equal_approx(out[at - 1].beat, note.beat):
			var rank := _note_layer_rank(note.type)
			while at > 0:
				var prev: Note = out[at - 1]
				if not is_equal_approx(prev.beat, note.beat) or _note_layer_rank(prev.type) <= rank:
					break
				at -= 1
		if at == out.size():
			out.append(note)
		else:
			out.insert(at, note)


## 同拍叠放次序（数字小的先画，在下层）：Anchor 宝石最大压底，Tap 次之，Bell 的金键最上。
static func _note_layer_rank(type: String) -> int:
	match type:
		"anchor":
			return 0
		"tap":
			return 1
	return 2


## 双押线两端贴着两颗锚键当前的位置：和胶囊共用 1/6 → 1 的下落曲线，
## 所以线从环心跟着音符一起长出来，而不是提前挂在判定环上。
func _anchor_screen_point(chart: Chart, note: Note, beat: float) -> Vector2:
	var data := _boundary_point(chart, fposmod(note.angle, 360.0) / 360.0, beat)
	if bool(data.get("gap", false)):
		return Vector2(INF, INF)
	return project_design((data.point as Vector2) * _note_visual_radius(note, beat))


func _draw_anchor(canvas: DrawSink, chart: Chart, note: Note, beat: float) -> void:
	var alpha: float = chart.group_alpha(note.group_id) / 255.0
	var landing: Vector2 = _anchor_screen_point(chart, note, beat)
	if alpha <= 0.001 or not _valid_point(landing):
		return
	var ns: float = maxf(1.0, _note_scale())
	var tint: Color = note.resolved_color(chart, UITheme.VIOLET)
	var partner: Note = chart.anchor_partner(note)
	if partner != null and note.id < partner.id and not note_is_retired(note_state(partner.id)):
		var partner_point: Vector2 = _anchor_screen_point(chart, partner, beat)
		var offset: Vector2 = partner_point - landing
		if _valid_point(partner_point) and offset.length_squared() > 4.0:
			var inset: Vector2 = offset.limit_length(68.0 * ns) * 0.25
			var start: Vector2 = landing + inset
			var end: Vector2 = partner_point - inset
			var line_alpha: float = minf(alpha, chart.group_alpha(partner.group_id) / 255.0)
			var tip: Color = Color(tint, 0.80 * line_alpha)
			var middle: Color = Color(tint, 0.24 * line_alpha)
			canvas.draw_polyline_colors(PackedVector2Array([start, start.lerp(end, 0.20), start.lerp(end, 0.80), end]),
				PackedColorArray([tip, middle, middle, tip]), ANCHOR_LINK_WIDTH * ns, true)
	# 本体和 Tap 完全同一条胶囊（同一条 1/6 → 1 的下落曲线），只把中心圆点换成菱形。
	var q: float = _note_visual_radius(note, beat)
	var center_point: Vector2 = _draw_length_band(canvas, chart, note.angle, note.anchor_width(), q, beat, tint, alpha)
	if _valid_point(center_point):
		_draw_anchor_diamond(canvas, center_point, 9.0 * ns, tint, alpha)


## 中间菱形：层次和 Tap 的中心圆点一致（黑边 + 白面 + 类型色芯）。
func _draw_anchor_diamond(canvas, point: Vector2, radius: float, tint: Color, alpha: float) -> void:
	_blit_texture(canvas, NoteSkin.diamond_fill(radius * 0.40), point, Color(tint.r, tint.g, tint.b, alpha))
	_blit_texture(canvas, NoteSkin.diamond_shell(radius), point, Color(1, 1, 1, alpha))


func _draw_tap_note(canvas: DrawSink, chart: Chart, note: Note, t: float, pre: float) -> void:
	# 长度系统：普通 Tap = 0.5 l，大小 Tap = size_ratio × l；条带随半径从 1/6 长到 1。
	# 修饰：HS 改变下落进度；spawn 抬高出生半径；bounce 让落点外凸/内凹；alpha 整体淡出。
	var q := _note_visual_radius(note, t)
	var tint := _note_tint(note, UITheme.PINK)
	var center_point := _draw_length_band(canvas, chart, note.angle, note.arc_width(), q, t, tint,
		chart.group_alpha(note.group_id) / 255.0)
	if show_debug and _valid_point(center_point):
		var ns := _note_scale()
		canvas.draw_string(UITheme.bold_font(), center_point + Vector2(-12, -22), "TAP %.0f°%s" % [note.arc_width(), " ×l %.2f" % note.size_ratio if note.sized else ""], HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(tint.r, tint.g, tint.b, 0.85))


## Tap 与 Hold 头共用的“长度条”：一段按 radius_scale 缩放的弧带 + 两端圆头 + 中心点。
## 返回中心点屏幕坐标（可能为 INF）。
## 路径本地坐标 → 设计坐标；不投影，供整批投影使用。
func _path_local_design(chart: Chart, local: Vector2, t: float) -> Vector2:
	var radius := local.length()
	if radius <= 0.0001:
		return Vector2.ZERO
	var degrees := fposmod(rad_to_deg(atan2(local.y, local.x)), 360.0)
	var point := _fx_ring_point(chart, degrees, t)
	if point == Vector2.INF:
		return Vector2.INF
	return point * radius


## 设计坐标整批投影，保持输入长度（缺口/无效点写 INF），供 Path 等连续折线使用。
func _project_design_points_keep(design: PackedVector2Array) -> PackedVector2Array:
	if _camera == null or _ring_root == null:
		var fallback := PackedVector2Array()
		fallback.resize(design.size())
		for i in design.size():
			fallback[i] = project_design(design[i])
		return fallback
	var native := NativeDraw.project_points(design, _ring_root.transform,
		_camera.get_camera_transform(), _camera.get_camera_projection(),
		_camera.get_viewport().get_visible_rect().size)
	if native.size() == design.size():
		return native
	var out := PackedVector2Array()
	out.resize(design.size())
	for i in design.size():
		out[i] = project_design(design[i])
	return out


func _draw_length_band(canvas: DrawSink, chart: Chart, angle: float, width: float, radius_scale: float, t: float, color: Color, alpha: float = 1.0) -> Vector2:
	var ns := _note_scale()
	var radius := maxf(0.0, radius_scale)
	if width <= 0.05:
		# 长度为 0 的大小 Tap 仍然占一个位置，留一个点提示它存在。
		var tip := _boundary_point(chart, fposmod(angle, 360.0) / 360.0, t)
		if bool(tip.get("gap", false)):
			return Vector2(INF, INF)
		var dot := project_design((tip.point as Vector2) * radius)
		if _valid_point(dot):
			_blit_sized(canvas, NoteSkin.dot_core(), dot, 14.0 * ns,
				Color(color.r, color.g, color.b, 0.90 * alpha))
		return dot
	# 省电档也只是降采样，不能再低到把长条画成折线。
	var steps := clampi(int(width / (4.0 if note_detail_fine else 6.0)), 16, 96)
	# 缺口必须把长条切成多段：以前 split=false 会在断口上画一条直线，
	# 光标也按那条弦判定。正常无缺口时 runs.size()==1，走和以前完全相同的路径。
	var runs: Array = []
	if _ring_arc_ready(chart, t):
		runs = _ring_arc_runs(chart, t, angle - width * 0.5, width, steps, radius, 1.0, true)
	if runs.is_empty():
		var design := _band_design
		design.clear()
		var current := PackedVector2Array()
		for i in steps + 1:
			var sample_angle := angle - width * 0.5 + width * float(i) / float(steps)
			var data := _boundary_point(chart, fposmod(sample_angle, 360.0) / 360.0, t)
			if bool(data.get("gap", false)):
				if current.size() > 1:
					runs.append(current)
				current = PackedVector2Array()
				continue
			current.append(data.point * radius)
		if current.size() > 1:
			runs.append(current)
		var projected_runs: Array = []
		for piece_design: PackedVector2Array in runs:
			var projected := _project_design_points(piece_design)
			if projected.size() >= 2:
				projected_runs.append(projected)
		runs = projected_runs
	if runs.is_empty():
		return Vector2(INF, INF)
	if runs.size() > 1:
		var longest: PackedVector2Array = runs[0]
		var center_point: Vector2 = longest[longest.size() / 2]
		var cap_scale := ns * float(_skin()["scale"])
		for piece: PackedVector2Array in runs:
			if piece.size() < 2:
				continue
			if piece.size() > longest.size():
				longest = piece
				center_point = piece[piece.size() / 2]
			_stroke_band(canvas, piece, color, 18.0 * ns, alpha, -1.0, 0.35 if note_glow else 0.0)
			if _compat_drawing:
				for cap in [piece[0], piece[-1]]:
					canvas.draw_circle(cap, 12.0 * cap_scale, Color(0, 0, 0, 0.66 * alpha))
					canvas.draw_circle(cap, 9.5 * cap_scale, Color(1, 1, 1, 0.94 * alpha))
					canvas.draw_circle(cap, 6.0 * cap_scale, Color(color.r, color.g, color.b, alpha))
			else:
				_queue_cap(piece[0], 12.0 * cap_scale, color, alpha)
				_queue_cap(piece[-1], 12.0 * cap_scale, color, alpha)
		if _compat_drawing:
			canvas.draw_circle(center_point, 8.0 * cap_scale, Color(0, 0, 0, 0.55 * alpha))
			canvas.draw_circle(center_point, 6.0 * cap_scale, Color(1, 1, 1, 0.96 * alpha))
			canvas.draw_circle(center_point, 3.0 * cap_scale, color)
		else:
			_queue_cap(center_point, 8.0 * cap_scale, color, alpha)
		return center_point
	var points: PackedVector2Array = runs[0]
	if points.size() < 2:
		return Vector2(INF, INF)
	# 胶囊本体（黑描边 + 白边 + 色带 + 高光）永远画；画质项只决定最外层柔光。
	# 之前把整次 _stroke_band 塞进 if note_glow，关光晕时 Tap / Hold 头只剩几个点。
	_stroke_band(canvas, points, color, 18.0 * ns, alpha, -1.0, 0.35 if note_glow else 0.0)
	var cap_scale := ns * float(_skin()["scale"])
	var center_point := points[points.size() / 2]
	# 两端圆头 + 中心命中点：真实运行走实例化贴片，兼容路径保留逐个 draw_circle。
	if _compat_drawing:
		for cap in [points[0], points[-1]]:
			canvas.draw_circle(cap, 12.0 * cap_scale, Color(0, 0, 0, 0.66 * alpha))
			canvas.draw_circle(cap, 9.5 * cap_scale, Color(1, 1, 1, 0.94 * alpha))
			canvas.draw_circle(cap, 6.0 * cap_scale, Color(color.r, color.g, color.b, alpha))
		canvas.draw_circle(center_point, 8.0 * cap_scale, Color(0, 0, 0, 0.55 * alpha))
		canvas.draw_circle(center_point, 6.0 * cap_scale, Color(1, 1, 1, 0.96 * alpha))
		canvas.draw_circle(center_point, 3.0 * cap_scale, color)
	else:
		_queue_cap(points[0], 12.0 * cap_scale, color, alpha)
		_queue_cap(points[-1], 12.0 * cap_scale, color, alpha)
		_queue_cap(center_point, 8.0 * cap_scale, color, alpha)
	return center_point


## 设计坐标整批投影：一次跨语言调用替代每点 project_design；后端缺失时回退。
func _project_design_points(design: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	if _camera == null or _ring_root == null:
		return out
	var viewport := _camera.get_viewport().get_visible_rect().size
	var native := NativeDraw.project_points(design, _ring_root.transform,
		_camera.get_camera_transform(), _camera.get_camera_projection(), viewport)
	if not native.is_empty():
		out.resize(native.size())
		var n := 0
		for p in native:
			if _valid_point(p):
				out[n] = p
				n += 1
		out.resize(n)
		return out
	out.resize(design.size())
	var n := 0
	for d in design:
		var p := project_design(d)
		if _valid_point(p):
			out[n] = p
			n += 1
	out.resize(n)
	return out


static func ease_out_cubic(x: float) -> float:
	x = clampf(x, 0.0, 1.0)
	return 1.0 - pow(1.0 - x, 3.0)


func _draw_seeks(canvas: Control, chart: Chart, t: float) -> void:
	if not _chart_has_seek(chart):
		return
	var now_ms: float = chart.timing.beat_to_chart_ms(t)
	_draw_seek_warnings(canvas, _seek_warnings(chart, t, now_ms))
	var cursor: Vector2 = auto_cursor if auto_cursor.is_finite() else mouse_screen
	_notes_around(chart, t, 2.0, 0.5, _seek_draw_notes)
	for note in _seek_draw_notes:
		if note.type != "seek" or t < _note_static(chart, note).spawn_beat:
			continue
		var state: String = note_state(note.id)
		var state_beat: float = float(note_state_beats.get(note.id, note.beat))
		var exit_ms: float = now_ms - chart.timing.beat_to_chart_ms(state_beat)
		var inward: bool = note.seek_orien == 1
		var color: Color = note.resolved_color(chart, UITheme.SEEK_IN if inward else UITheme.SEEK_OUT)
		var fade: float = 1.0
		var ring_scale: float = 1.0
		var push: float = 0.0
		if state == "hit" and exit_ms >= 0.0:
			# 和音符本体统一 0.24s；环形的缩放保持克制，避免整圈飞出屏幕。
			var p: float = clampf(exit_ms / (NOTE_POP_SEC * 1000.0), 0.0, 1.0)
			fade = 1.0 - p
			ring_scale = 1.0 + 0.06 * (1.0 - pow(1.0 - p, 2.0))
			push = 10.0 * ease_out_cubic(p)
		elif state == "miss" and exit_ms >= 0.0:
			fade = 1.0 - clampf(exit_ms / 120.0, 0.0, 1.0)
			color = UITheme.RED
		elif t > note.beat:
			fade = clampf((note.beat + 0.5 - t) / 0.5, 0.0, 1.0)
		fade *= chart.group_alpha(note.group_id) / 255.0
		if fade <= 0.001:
			continue
		var grow: float = _note_progress(chart, note, t)
		# 线宽和环半径都用同一条 1/6 → 1 的下落曲线，观感和 Tap 一致。
		var size: float = _note_scale() * seek_grow_scale(grow)
		var emphasis: float = smoothstep(0.38, 1.0, grow)
		var scale: float = seek_grow_scale(grow) * ring_scale
		_draw_seek_ring(canvas, note, t, scale, size, color, fade, push, emphasis,
			state == "miss" and exit_ms >= 0.0)
		# 就位提示：窄 Seek 的光标已经站在弧上、且进入判定窗口时收一圈亮环。
		if note.seek_width() < 359.5 and state.is_empty() \
				and absf(now_ms - chart.timing.beat_to_chart_ms(note.beat)) <= SEEK_ARM_MS \
				and seek_contains(note, t, cursor):
			var armed: PackedVector2Array = seek_arc_points(note, t, scale)
			if armed.size() >= 2:
				canvas.draw_polyline(armed, Color(1, 1, 1, 0.30 * fade), 20.0 * size, true)
				canvas.draw_polyline(armed, Color(color.lightened(0.55), 0.95 * fade), 2.6 * size, true)


func _chart_has_seek(chart: Chart) -> bool:
	if chart == _has_seek_chart and chart.note_version == _has_seek_version:
		return _has_seek_value
	var found := false
	for note in chart.notes:
		if note.type == "seek":
			found = true
			break
	_has_seek_chart = chart
	_has_seek_version = chart.note_version
	_has_seek_value = found
	return found


## 预告段：音符长出前一小节就把判定弧亮起来，亮度按余弦呼吸（最暗时留一层淡影，不熄灭）。
## 相位按拍位算，所以频率始终是播放头当刻 BPM 的一半；拖动播放头或换 BPM 都不会漂。
## 长出之后交给音符本体，最后 300ms 的就位高亮仍由 _seek_warnings 的 ramp 负责。
func _seek_previews(chart: Chart, beat: float) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	_notes_in_range(chart, beat, beat + SEEK_PREVIEW_SCAN_BEATS, _seek_preview_notes)
	for note in _seek_preview_notes:
		if note.type != "seek" or not chart.note_enabled(note):
			continue
		var alpha: float = chart.group_alpha(note.group_id) / 255.0
		if alpha <= 0.0 or note_is_retired(note_state(note.id)):
			continue
		var spawn_beat: float = _note_static(chart, note).spawn_beat
		var preview_start: float = spawn_beat - chart.timing.bar_length_at(note.beat)
		if beat < preview_start or beat >= spawn_beat:
			continue
		var phase: float = fmod(beat - preview_start, SEEK_PREVIEW_FLASH_BEATS) / SEEK_PREVIEW_FLASH_BEATS
		var breath: float = 0.5 + 0.5 * cos(TAU * phase)
		result.append({
			"angle": fposmod(note.angle, 360.0),
			"width": note.seek_width(),
			"orien": note.seek_orien,
			"strength": alpha * lerpf(SEEK_PREVIEW_DIM, 1.0, breath),
		})
	return result


## Use chart time so the warning survives BPM changes and follows a scrubbed playhead.
## 只警示最近一档：同一时刻的多颗 Seek（含反向）一起返回。
## 窄 Seek 带自己的中心角和弧宽，警示弧也只画在那一段上。
func _seek_warnings(chart: Chart, beat: float, now_ms: float) -> Array[Dictionary]:
	var result: Array[Dictionary] = _seek_previews(chart, beat)
	var first_beat: float = chart.timing.chart_ms_to_beat(now_ms - SEEK_WARNING_MS)
	var last_beat: float = chart.timing.chart_ms_to_beat(now_ms + SEEK_WARNING_MS)
	var previous_ms: float = -INF
	var target_ms: float = INF
	var targets: Array[Note] = []
	_notes_in_range(chart, first_beat, last_beat, _seek_warn_notes)
	for note in _seek_warn_notes:
		if note.type != "seek" or not chart.note_enabled(note):
			continue
		var alpha: float = chart.group_alpha(note.group_id) / 255.0
		if alpha <= 0.0:
			continue
		var note_ms: float = chart.timing.beat_to_chart_ms(note.beat)
		if note.beat <= beat:
			previous_ms = note_ms
			continue
		if note_is_retired(note_state(note.id)):
			continue
		if note_ms < target_ms - 0.5:
			targets.clear()
			target_ms = note_ms
		if note_ms > target_ms + 0.5:
			break
		targets.append(note)
	if targets.is_empty() or not is_finite(target_ms) or target_ms <= now_ms:
		return result
	var start_ms: float = maxf(target_ms - SEEK_WARNING_MS, previous_ms)
	var phase: float = (now_ms - start_ms) / maxf(1.0, target_ms - start_ms)
	var ramp: float = ease_out_cubic(phase / 0.85)
	for note in targets:
		result.append({
			"angle": fposmod(note.angle, 360.0),
			"width": note.seek_width(),
			"orien": note.seek_orien,
			"strength": chart.group_alpha(note.group_id) / 255.0 * ramp,
		})
	return result


## 整圈 Seek 按方向合并成半圈/整圈；窄 Seek 各画各的弧。
func _draw_seek_warnings(canvas: Control, warnings: Array[Dictionary]) -> void:
	var inward := 0.0
	var outward := 0.0
	for warning in warnings:
		var width: float = float(warning.get("width", 360.0))
		var strength: float = float(warning.get("strength", 0.0))
		if width < 359.5:
			_draw_seek_warning_arc(canvas,
				deg_to_rad(float(warning.get("angle", 0.0)) - width * 0.5), deg_to_rad(width),
				UITheme.SEEK_IN if int(warning.get("orien", 0)) == 1 else UITheme.SEEK_OUT, strength)
		elif int(warning.get("orien", 0)) == 1:
			inward = maxf(inward, strength)
		else:
			outward = maxf(outward, strength)
	if inward > 0.0 and outward > 0.0:
		# 上半圈 = 里（蓝），下半圈 = 外（橙），和整圈 Seek 本体一致。
		_draw_seek_warning_arc(canvas, -PI * 0.5, PI, UITheme.SEEK_IN, inward)
		_draw_seek_warning_arc(canvas, PI * 0.5, PI, UITheme.SEEK_OUT, outward)
	elif inward > 0.0 or outward > 0.0:
		_draw_seek_warning_arc(canvas, 0.0, TAU, UITheme.SEEK_IN if inward > 0.0 else UITheme.SEEK_OUT,
			maxf(inward, outward))


## 窄 Seek 的判定弧（屏幕折线）；整圈返回空数组，调用方走原来的整圈分支。
func seek_arc_points(note: Note, beat: float, scale: float = 1.0) -> PackedVector2Array:
	var points: PackedVector2Array = PackedVector2Array()
	var width: float = note.seek_width()
	if width >= 359.5:
		return points
	var steps: int = clampi(int(width / 4.0), 6, 96)
	var first: float = fposmod(note.angle, 360.0) - width * 0.5
	for i in steps + 1:
		var p: Vector2 = _arc_point_scaled(first + width * float(i) / float(steps), beat, scale)
		if _valid_point(p):
			points.append(p)
	return points


## 光标是否站在这段弧上（±55px，和 Bell 同一套容差）；整圈 Seek 恒为真。
func seek_contains(note: Note, beat: float, point: Vector2) -> bool:
	if note.seek_width() >= 359.5:
		return true
	if not point.is_finite():
		return false
	var arc: PackedVector2Array = seek_arc_points(note, beat)
	return arc.size() >= 2 and _point_polyline_distance(arc, point) <= BELL_RADIAL_TOLERANCE


## 弧的中点（AUTO 光标和判定字都落在这里）。
func seek_screen(note: Note, beat: float) -> Vector2:
	return _arc_point_scaled(fposmod(note.angle, 360.0), beat, 1.0)


## 所见即所得：窄 Seek 的滚轮方向按箭头在屏幕上的上下决定（下=1 下滑，上=0 上滑）。
## radial 是光标相对环心的屏幕向量；箭头几乎横向时，按弧心在水平轴上/下来定。
static func seek_wheel_orien(radial: Vector2, orien: int, arc_radial: Vector2) -> int:
	var r := radial
	if r.length() < 0.001:
		r = arc_radial
	if r.length() < 0.001:
		return orien
	r = r.normalized()
	var inward := orien == 1
	var direction := r if inward else -r
	if absf(direction.y) < 0.2:
		# 弧在左右两侧时箭头是横的：用弧心的竖直位置决定上下。
		var side := signf(arc_radial.y)
		if side == 0.0:
			return orien
		direction = Vector2(0.0, -side if not inward else side)
	return 1 if direction.y > 0.0 else 0


func seek_required_orien(note: Note, beat: float, point: Vector2) -> int:
	var center: Vector2 = project_design(Vector2.ZERO)
	var mid: Vector2 = seek_screen(note, beat)
	var radial: Vector2 = (point - center) if point.is_finite() else (mid - center)
	return seek_wheel_orien(radial, note.seek_orien, mid - center)


func _draw_seek_warning_arc(canvas: Control, angle: float, span: float, tint: Color, alpha: float) -> void:
	var points: PackedVector2Array = PackedVector2Array()
	var steps: int = roundi(96.0 * span / TAU)
	if _native_camera_ok():
		points = NativeDraw.circle_points(478.0, angle, span, steps, _ring_root.transform,
			_camera.get_camera_transform(), _camera.get_camera_projection(),
			_camera.get_viewport().get_visible_rect().size)
	if points.is_empty():
		for i in steps + 1:
			var p: Vector2 = project_design(Vector2.from_angle(angle + span * float(i) / float(steps)) * 478.0)
			if not _valid_point(p):
				return
			points.append(p)
	var size: float = _note_scale()
	var widths := PackedFloat64Array()
	var colors := PackedColorArray()
	if note_glow:
		widths.append(30.0 * size)
		colors.append(Color(tint, 0.19 * alpha))
		widths.append(21.0 * size)
		colors.append(Color(tint, 0.32 * alpha))
	widths.append(17.0 * size)
	colors.append(Color(tint.darkened(0.73), 0.91 * alpha))
	widths.append(12.0 * size)
	colors.append(Color(tint, 0.98 * alpha))
	widths.append(4.0 * size)
	colors.append(Color(tint.lightened(0.44), 0.94 * alpha))
	_aa_stack(canvas, points, widths, colors)


func _draw_seek_ring(canvas: Control, note: Note, beat: float, scale: float, size: float, color: Color, alpha: float, push: float, emphasis: float, red: bool = false) -> void:
	var center: Vector2 = project_design(Vector2.ZERO)
	var band_alpha: float = alpha * lerpf(0.72, 1.0, emphasis)
	var arrow_alpha: float = alpha * lerpf(0.68, 1.0, emphasis)
	var inward: bool = note.seek_orien == 1
	var width: float = note.seek_width()
	var first: float = fposmod(note.angle, 360.0) - width * 0.5
	var full: bool = width >= 359.5
	var chart := get_chart()
	var native_ok := _ring_arc_ready(chart, beat)
	# 弧带：整圈是一个闭合的圆（材质和 Tap 一样，只换颜色）；窄弧画成一整段。
	if full:
		# 整圈：上里下外两色，箭头一律朝圆心；判定两向都收。
		var ring_steps: int = 96 if note_detail_fine else 72
		var half := ring_steps >> 1
		if native_ok:
			for run in _ring_arc_runs(chart, beat, 0.0, 180.0, half, scale, 1.0, true):
				_draw_seek_band(canvas, run, size, color if red else UITheme.SEEK_IN, band_alpha, true)
			for run in _ring_arc_runs(chart, beat, 180.0, 180.0, half, scale, 1.0, true):
				_draw_seek_band(canvas, run, size, color if red else UITheme.SEEK_OUT, band_alpha, true)
		else:
			var lower := PackedVector2Array()
			var upper := PackedVector2Array()
			for j in ring_steps + 1:
				var angle: float = 360.0 * float(j) / float(ring_steps)
				var p: Vector2 = _arc_point_scaled(angle, beat, scale)
				if not _valid_point(p):
					_draw_seek_band(canvas, lower, size, color, band_alpha, true)
					_draw_seek_band(canvas, upper, size, color, band_alpha, true)
					lower.clear()
					upper.clear()
					continue
				if angle <= 180.0:
					lower.append(p)
				# 180° 同时属于两段：只给上半圈会让正左方缺半个采样间隔。
				if angle >= 180.0:
					upper.append(p)
			_draw_seek_band(canvas, lower, size, color if red else UITheme.SEEK_IN, band_alpha, true)
			_draw_seek_band(canvas, upper, size, color if red else UITheme.SEEK_OUT, band_alpha, true)
	else:
		var steps: int = clampi(int(width / 3.0), 8, 96)
		if native_ok:
			for run in _ring_arc_runs(chart, beat, first, width, steps, scale, 1.0, true):
				_draw_seek_band(canvas, run, size, color, band_alpha)
		else:
			var run: PackedVector2Array = PackedVector2Array()
			for j in steps + 1:
				var p: Vector2 = _arc_point_scaled(first + width * float(j) / float(steps), beat, scale)
				if not _valid_point(p):
					_draw_seek_band(canvas, run, size, color, band_alpha)
					run.clear()
					continue
				run.append(p)
			_draw_seek_band(canvas, run, size, color, band_alpha)
	# 箭头：整圈 16 组；窄弧按 45° 一组，至少给一组。
	var arrows: int = 16 if full else clampi(roundi(width / 45.0), 1, 16)
	var spots: Array[Vector2] = []
	if native_ok and arrows > 1:
		var spot_runs := _ring_arc_runs(chart, beat, first + width * 0.5 / float(arrows),
			width * float(arrows - 1) / float(arrows), arrows - 1, scale, 1.0, false)
		if not spot_runs.is_empty() and (spot_runs[0] as PackedVector2Array).size() == arrows:
			for p in spot_runs[0]:
				spots.append(p)
	if spots.size() != arrows:
		spots.clear()
		for i in arrows:
			var angle: float = fposmod(note.angle, 360.0) if arrows == 1 \
				else first + width * (float(i) + 0.5) / float(arrows)
			var anchor: Vector2 = _arc_point_scaled(angle, beat, scale)
			if _valid_point(anchor):
				spots.append(anchor)
	# 超过半圈时只在下半侧画箭头，上半侧留白，免得整圈都是箭头；
	# 弧整体在上半侧时至少留最靠下的一组，否则读不出方向。
	for spot in spots:
		var radial: Vector2 = (spot - center)
		if radial.is_zero_approx():
			continue
		radial = radial.normalized()
		# 箭头整组贴在环带外侧（Seek In，尖朝环外）或内侧（Seek Out，尖朝圆心），
		# 都在环带外 16px 起步、60px 长，WACCA 式高挑箭形。
		var depth: float = 60.0 * size
		var tip: Vector2
		var arrow_color := color
		if full:
			# 整圈：内外都不重要，箭头一律朝圆心，颜色跟上/下半环。
			tip = spot - radial * (16.0 * size + depth - push * size)
			arrow_color = color if red else (UITheme.SEEK_IN if spot.y < center.y else UITheme.SEEK_OUT)
			_draw_seek_chevron(canvas, tip, -radial, depth, arrow_color, arrow_alpha)
			continue
		if inward:
			tip = spot + radial * (16.0 * size + push * size + depth)
		else:
			tip = spot - radial * (16.0 * size + depth - push * size)
		var direction: Vector2 = radial if inward else -radial
		_draw_seek_chevron(canvas, tip, direction, depth, arrow_color, arrow_alpha)


## 高挑的箭形：黑外描边 + 白壳 + 主题色芯（层次和 Tap 弧带一致），尾部留凹口。
func _draw_seek_chevron(canvas: Control, tip: Vector2, direction: Vector2, depth: float, color: Color, alpha: float) -> void:
	var shape := NativeDraw.chevron(tip, direction, depth)
	if shape.is_empty():
		var back: Vector2 = tip - direction * depth
		var wing: Vector2 = direction.orthogonal() * (0.42 * depth)
		shape = PackedVector2Array([
			tip, back + wing, back + wing * 0.52, tip - direction * (0.58 * depth), back - wing * 0.52, back - wing,
		])
	var centre := Vector2.ZERO
	for p in shape:
		centre += p
	centre /= float(shape.size())
	var scaled := func(k: float) -> PackedVector2Array:
		var out := PackedVector2Array()
		for p in shape:
			out.append(centre + (p - centre) * k)
		return out
	# 主题色芯在下，黑/白壳走贴图（贴图中心透明，正好露出色芯）。
	canvas.draw_colored_polygon(scaled.call(0.70), Color(color.r, color.g, color.b, alpha))
	canvas.draw_set_transform(tip, direction.angle(), Vector2.ONE)
	canvas.draw_texture_rect(NoteSkin.seek_arrow(), Rect2(-depth, -depth, depth * 2.0, depth * 2.0), false,
		Color(1, 1, 1, alpha))
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## 判定环上的 Seek 弧带：材质和 Tap 完全相同（同样的 _stroke_band、同样的圆头），
## 只是颜色按朝向区分；整圈是闭合的圆，没有端头。
func _draw_seek_band(canvas: Control, points: PackedVector2Array, size: float, color: Color, alpha: float, closed: bool = false) -> void:
	if points.size() < 2:
		return
	_stroke_band(canvas, points, color, SEEK_BAND_WIDTH * size, alpha, -1.0, 0.35 if note_glow else 0.0)
	if closed:
		return
	var cap_scale: float = size * float(_skin()["scale"])
	for cap in [points[0], points[-1]]:
		canvas.draw_circle(cap, 12.0 * cap_scale, Color(0, 0, 0, 0.66 * alpha))
		canvas.draw_circle(cap, 9.5 * cap_scale, Color(1, 1, 1, 0.94 * alpha))
		canvas.draw_circle(cap, 6.0 * cap_scale, Color(color.r, color.g, color.b, alpha))


func _draw_onion(canvas: Control, chart: Chart, beat: float) -> void:
	if onion_shapes.is_empty():
		return
	for item in onion_shapes:
		if not (item is BoundaryShape):
			continue
		var shape: BoundaryShape = item
		var run := PackedVector2Array()
		for i in 97:
			var data := shape.point_at(float(i) / 96.0)
			if bool(data.get("gap", false)):
				if run.size() > 1:
					canvas.draw_polyline(run, Color(1, 1, 1, 0.16), 1.0, true)
				run = PackedVector2Array()
				continue
			var p := project_design(data.point)
			if _valid_point(p):
				run.append(p)
		if run.size() > 1:
			canvas.draw_polyline(run, Color(1, 1, 1, 0.16), 1.0, true)


func _draw_boundary_controls(canvas: Control, chart: Chart) -> void:
	# 试玩只认 show_debug：环编辑器开着 boundary_mode 时，这几百个 draw_rect
	# 会跟着进试玩，每帧白烧一截帧时间。
	if not show_debug and (playtest_mode or _app == null or not _app.boundary_mode):
		return
	var shape := _active_shape()
	if shape == null:
		return
	var sorted := shape.sorted_segments()
	var points := shape.vertices()
	var selected: int = -1 if _app == null else int(_app.selected_segment_index)
	for index in points.size():
		var color := UITheme.CORAL if index == selected else UITheme.CYAN
		var p := project_design(points[index])
		if _valid_point(p):
			var rect := Rect2(p - Vector2(5, 5), Vector2(10, 10))
			canvas.draw_rect(rect, Color(color.r, color.g, color.b, 0.95))
			canvas.draw_rect(rect, UITheme.BG, false, 1.0)
		if index == selected and index < sorted.size():
			_draw_segment_highlight(canvas, sorted[index], selected)


func _draw_segment_highlight(canvas: Control, segment: BoundarySegment, _index: int) -> void:
	var points := PackedVector2Array()
	for i in 33:
		var p := project_design(segment.point_at(float(i) / 32.0))
		if _valid_point(p):
			points.append(p)
	if points.size() > 1:
		canvas.draw_polyline(points, Color(UITheme.CORAL.r, UITheme.CORAL.g, UITheme.CORAL.b, 0.45), 6.0, false)


func _draw_cursor(canvas: Control, chart: Chart, t: float) -> void:
	if not custom_cursor_visible or (not mouse_inside and not playtest_mode):
		return
	var sink := _draw_sink("cursor", canvas)
	_draw_player_cursor(sink)
	if not playtest_mode:
		var p := project_u(cursor_u, t)
		if cursor_valid and _valid_point(p):
			sink.draw_circle(p, 7.0, Color(UITheme.CORAL.r, UITheme.CORAL.g, UITheme.CORAL.b, 0.22))
			sink.draw_arc(p, 6.5, 0.0, TAU, 24, UITheme.CORAL, 1.6, false)
			sink.draw_circle(p, 1.8, UITheme.CORAL)
			if show_debug:
				sink.draw_string(UITheme.mono_font(), p + Vector2(12, 22), "u %.1f°" % (cursor_u * 360.0), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, UITheme.MUTED)
	sink.flush()


func _draw_player_cursor(canvas: DrawSink) -> void:
	var accent := UITheme.CYAN if cursor_valid or playtest_mode else UITheme.MUTED
	var cs := clampf(cursor_scale, 0.5, 2.0)
	var trail_life := maxf(0.001, _trail_life)
	var centers := PackedVector2Array()
	var radii := PackedFloat64Array()
	var colors := PackedColorArray()
	if not _cursor_trail.is_empty():
		# osu 风格拖尾：连续线段填补采样空隙，越靠近光标越大、越亮，停手后自然消失。
		var line_points := PackedVector2Array()
		var line_widths := PackedFloat64Array()
		var line_colors := PackedColorArray()
		for i in range(1, _cursor_trail.size()):
			var previous: Dictionary = _cursor_trail[i - 1]
			var current: Dictionary = _cursor_trail[i]
			var life := clampf(1.0 - float(current.get("age", 0.0)) / trail_life, 0.0, 1.0)
			if life <= 0.01:
				continue
			var ratio := float(i) / float(maxi(1, _cursor_trail.size() - 1))
			line_points.append(previous["pos"])
			line_points.append(current["pos"])
			line_widths.append(lerpf(2.5, 9.0, ratio) * cs)
			line_colors.append(Color(accent.r, accent.g, accent.b, 0.10 * life))
		if not line_points.is_empty():
			canvas.lines(line_points, line_widths, line_colors)
		for i in _cursor_trail.size():
			var item: Dictionary = _cursor_trail[i]
			var age := float(item.get("age", 0.0))
			var life := clampf(1.0 - age / trail_life, 0.0, 1.0)
			if life <= 0.01:
				continue
			var ratio := float(i + 1) / float(maxi(1, _cursor_trail.size()))
			var point: Vector2 = item["pos"]
			var radius := lerpf(3.0, 10.5, ratio) * cs
			centers.append(point)
			radii.append(radius)
			colors.append(Color(accent.r, accent.g, accent.b, 0.26 * life))
			centers.append(point)
			radii.append(radius * 0.45)
			colors.append(Color(1, 1, 1, 0.16 * life))
	var m := mouse_screen
	var spin := _anim_ms() / 1000.0 * 2.2
	# 圆点/弧/刻度各一次提交（同层同图集），不再逐个 draw_circle/draw_arc。
	centers.append(m)
	radii.append(27.0 * cs)
	colors.append(Color(accent.r, accent.g, accent.b, 0.035))
	centers.append(m)
	radii.append(20.0 * cs)
	colors.append(Color(accent.r, accent.g, accent.b, 0.06))
	centers.append(m)
	radii.append(4.4 * cs)
	colors.append(Color(0, 0, 0, 0.78))
	centers.append(m)
	radii.append(2.5 * cs)
	colors.append(Color(1, 1, 1, 0.98))
	canvas.circles(centers, radii, colors)
	var arc_centers := PackedVector2Array()
	var arc_radii := PackedFloat64Array()
	var arc_starts := PackedFloat64Array()
	var arc_ends := PackedFloat64Array()
	var arc_counts := PackedInt32Array()
	var arc_widths := PackedFloat64Array()
	var arc_colors := PackedColorArray()
	for spec in CURSOR_ARC_SPECS:
		arc_centers.append(m)
		arc_radii.append(float(spec[0]) * cs)
		arc_starts.append(float(spec[2]) + (spin if bool(spec[1]) else 0.0))
		arc_ends.append(float(spec[4]) + (spin if bool(spec[3]) else 0.0))
		arc_counts.append(int(spec[5]))
		arc_widths.append(float(spec[6]) * cs)
		var alpha := float(spec[8])
		match int(spec[7]):
			1:
				arc_colors.append(Color(0, 0, 0, alpha))
			2:
				arc_colors.append(Color(1, 1, 1, alpha))
			_:
				arc_colors.append(Color(accent.r, accent.g, accent.b, alpha))
	canvas.arcs(arc_centers, arc_radii, arc_starts, arc_ends, arc_counts, arc_widths,
		arc_colors, false)
	var tick_points := PackedVector2Array()
	var tick_widths := PackedFloat64Array()
	var tick_colors := PackedColorArray()
	for k in 4:
		var direction := Vector2.from_angle(float(k) * PI * 0.5)
		tick_points.append(m + direction * 15.5 * cs)
		tick_points.append(m + direction * 19.0 * cs)
		tick_widths.append(1.2 * cs)
		tick_colors.append(Color(1, 1, 1, 0.42))
	canvas.lines(tick_points, tick_widths, tick_colors)
	if not cursor_valid and playtest_mode and show_debug:
		canvas.draw_string(UITheme.mono_font(), m + Vector2(18, -16), "环外", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, UITheme.MUTED)


## 装饰动画的时钟：用谱面时间而不是墙钟，否则同一份 replay 两次导出像素不同。
func _anim_ms() -> float:
	var chart := get_chart()
	if chart == null:
		return 0.0
	return _chart_ms_at(chart, get_time_beat())


func request_redraw() -> void:
	_mesh_dirty = true
	if _overlay != null:
		_redraw_all()


## 播放头移动：只重画覆盖层 + 让 3D 出一帧，不强制重建环网格。
## 拖动时同一拍会收到多次事件，强建等于每帧重传 3 个网格。
## 网格本身由 _process 的 mesh_key 决定，真的跨了拍自然会重建。
func request_playhead_redraw() -> void:
	if is_processing():
		_playhead_redraw_pending = true
	elif _overlay != null:
		_redraw_all()
	_force_3d_frame = true


## 功能性锁定环没有判定字，不算命中特效，也不参与判定字错位。
static func is_hit_fx_pulse(pulse: Dictionary) -> bool:
	return String(pulse.get("kind", "tap")) != "lock" \
		and not String(pulse.get("label", "")).is_empty()


func add_hit_pulse(point: Vector2, color: Color, label: String = "HIT", kind: String = "tap",
		detail: String = "", follow: Dictionary = {}, fx_sec: float = FX_BURST_SEC) -> void:
	if not _valid_point(point):
		return
	# 同一位置连续判定时把文字错开，避免完全叠在一起。
	# 被判定字过滤隐藏的旧脉冲不占位，否则可见字会被不可见字推歪。
	var stack := 0
	var judge_filter := String(hud_options.get("judge_filter", "all"))
	if kind != "lock" and not label.is_empty():
		for other in _pulses:
			if not is_hit_fx_pulse(other):
				continue
			if not judge_label_visible(String(other.get("label", "")), judge_filter):
				continue
			if (other["pos"] as Vector2).distance_to(point) < 56.0:
				stack += 1
	_pulses.append({
		"pos": point, "age": 0.0, "color": color, "label": label, "kind": kind,
		"detail": detail,
		"follow": follow,
		"fx_sec": fx_sec,
		"scale": tier_fx_scale(label),
		"label_y": float(stack % 3) * 22.0,
	})
	# 特效预算：密集段最多同时保留 20 个脉冲。锁定环没有判定字，
	# 先丢它，别让 Bell 连打把还没显示完的判定字挤掉。
	while _pulses.size() > 20:
		var evict := -1
		for i in _pulses.size():
			if String((_pulses[i] as Dictionary).get("kind", "")) == "lock":
				evict = i
				break
		if evict < 0:
			evict = 0
		_pulses.remove_at(evict)
	if _overlay != null:
		_redraw_all()


## 命中退场的淡出时长换算成拍：绘制用的是拍时间，手感按秒算。
static func end_fade_beats(bpm: float) -> float:
	return END_FADE_SEC * maxf(1.0, bpm) / 60.0


## Path 退场：尾判后 240ms 整条淡出（osu!lazer DrawableSlider 的 FadeOut(240)）。
static func path_exit_fade_beats(bpm: float) -> float:
	return PATH_EXIT_FADE_SEC * maxf(1.0, bpm) / 60.0


## Path 在尾判后还要留在场上多久（拍）：至少 0.5 拍，快歌按 240ms 换算。
static func path_visible_past_beats(bpm: float) -> float:
	return maxf(0.5, path_exit_fade_beats(bpm))


## 尾判后经过 beats_past 拍的退场 alpha：1 → 0，线性，和 lazer 一致。
static func path_exit_alpha(beats_past: float, bpm: float) -> float:
	return clampf(1.0 - beats_past / maxf(0.001, path_exit_fade_beats(bpm)), 0.0, 1.0)


## 档位越差，爆点越小：BAD 看起来不该和 PERFECT 一样大。
static func tier_fx_scale(label: String) -> float:
	match label:
		"GREAT": return 0.92
		"GOOD": return 0.82
		"BAD": return 0.68
	return 1.0


## 弧带放大中心取环上的弧长中点，不能取所有采样点的均值（那是弦中点，落在环内）。
## 采样数为奇数时 points[size/2] 会偏半格，这里按折线长度插值到真正的中点。
static func band_pop_center(points: PackedVector2Array) -> Vector2:
	var count := points.size()
	if count == 0:
		return Vector2.ZERO
	if count == 1:
		return points[0]
	var total := 0.0
	for i in count - 1:
		var a := points[i]
		var b := points[i + 1]
		if a.is_finite() and b.is_finite():
			total += a.distance_to(b)
	if total <= 0.000001:
		return points[count / 2]
	var half := total * 0.5
	var walked := 0.0
	for i in count - 1:
		var a := points[i]
		var b := points[i + 1]
		if not (a.is_finite() and b.is_finite()):
			continue
		var span := a.distance_to(b)
		if walked + span >= half:
			return a.lerp(b, (half - walked) / maxf(span, 0.000001))
		walked += span
	return points[count - 1]


## 判定字调用方传的是 draw_string 的基线位置，TextLine.draw 收的是行顶。
static func label_origin(pos: Vector2, ascent: float) -> Vector2:
	return pos - Vector2(0.0, ascent)


## 命中后留在原地的音符本体：整体放大并淡出（osu!std 击打光）。
func add_note_pop(kind: String, note: Note, beat: float) -> void:
	var chart := get_chart()
	if chart == null or fx_budget == "off":
		return
	var ns := _note_scale()
	var pop := {"kind": kind, "age": 0.0}
	if kind == "path" or kind == "path_tail":
		# 星头球/尾环也走 Tap 的 0.24s 放大淡出；位置每帧按当前环重新投影。
		var tail := kind == "path_tail"
		var local := note.path_tail_local() if tail else note.path_local_at(0.0)
		var point := _path_local_screen(chart, local, beat)
		if not _valid_point(point):
			return
		pop["point"] = point
		pop["follow"] = {"follow": "path", "local": local}
		pop["sec"] = NOTE_POP_SEC
		if tail:
			pop["color"] = note.resolved_trail_color(chart, Note.DEFAULT_PATH_COLOR)
			pop["scale"] = path_head_scale() * PATH_SIZE_SCALE
		else:
			pop["color"] = note.resolved_color(chart, Note.DEFAULT_PATH_COLOR)
			pop["width"] = path_head_ball_width()
	else:
		# Tap / Hold / Bell / Anchor 共用同一条胶囊放大淡出，中心标识按类型保留。
		var points: PackedVector2Array
		var color: Color
		var marker := 9.0 * ns
		match kind:
			"bell":
				points = PackedVector2Array(bell_live_band(note, beat))
				color = note.resolved_color(chart, UITheme.KEY_YELLOW)
			"anchor":
				points = note_live_band(note, beat)
				color = note.resolved_color(chart, UITheme.VIOLET)
				marker = 9.0 * maxf(1.0, ns)
			"hold":
				points = note_live_band(note, beat)
				color = UITheme.GOLD
			_:
				points = note_live_band(note, beat)
				color = UITheme.PINK
		if points.size() < 2:
			return
		var center := band_pop_center(points)
		var skin := _skin()
		pop["points"] = points
		pop["center"] = center
		pop["color"] = color
		pop["marker"] = marker
		pop["width"] = 18.0 * ns * float(skin["scale"]) * float(skin["band"])
		pop["cap"] = 6.0 * ns * float(skin["scale"])
		pop["sec"] = NOTE_POP_SEC
	_note_pops.append(pop)
	while _note_pops.size() > 24:
		_note_pops.pop_front()
	if _overlay != null:
		_redraw_all()


## 命中环扇形：按拍品等级配色，所有判定档位都出，和 PERFECT 特效分开。
func add_track_hit(angle: float, color: Color, width: float = 0.0, sec: float = TRACK_HIT_SEC) -> void:
	if not track_glow or fx_budget == "off":
		return
	_track_hits.append({"angle": fposmod(angle, 360.0), "color": color, "age": 0.0,
		"width": maxf(0.0, width), "sec": sec})
	while _track_hits.size() > TRACK_HIT_BUDGET:
		_track_hits.pop_front()
	if track_particles:
		for i in TRACK_PARTICLE_BURST:
			_spawn_track_spark(fposmod(angle, 360.0), maxf(8.0, width), color)
	if _overlay != null:
		_redraw_all()


func _draw_track_hits(canvas: Control, beat: float) -> void:
	var full := [
		[0.965, 6.0, 0.70, 0.35],
		[1.0, 14.0, 0.32, 0.15],
		[1.05, 26.0, 0.12, 0.05],
	]
	_draw_glow_bands(canvas, beat, _track_hits, TRACK_HIT_SEC, TRACK_HIT_SPAN,
		full, [[0.985, 8.0, 0.55, 0.25]])


func _draw_glow_bands(target: Control, beat: float, lights: Array, sec: float, span: float,
		bands_full: Array, bands_compact: Array) -> void:
	if lights.is_empty():
		return
	# 光带整批：所有灯 × 所有带按原顺序攒成一份几何，一次提交。
	var canvas := _draw_sink("glow_bands", target)
	var size: float = _note_scale()
	var bands: Array = bands_full if fx_budget == "full" else bands_compact
	var active: Array = []
	for light in lights:
		var age: float = float(light.get("age", 0.0))
		if age / float(light.get("sec", sec)) >= 1.0:
			continue
		active.append(light)
	if active.is_empty():
		return
	# 每帧几百个采样点都要「查边界表 + 相机投影 + 余弦包络」；GDScript 只负责
	# 选灯/选带和最终提交，逐点几何与颜色都在原生层算。
	var chart := get_chart()
	var bases := PackedFloat64Array()
	var light_alpha := PackedFloat64Array()
	var light_colors := PackedColorArray()
	for light in active:
		var age: float = float(light.get("age", 0.0))
		var p: float = clampf(age / float(light.get("sec", sec)), 0.0, 1.0)
		bases.append(float(light["angle"]))
		light_alpha.append(pow(1.0 - p, 1.6))
		light_colors.append(light["color"])
	var scales := PackedFloat64Array()
	var lighten := PackedFloat64Array()
	var band_alpha := PackedFloat64Array()
	for band in bands:
		scales.append(float(band[0]))
		lighten.append(float(band[3]))
		band_alpha.append(float(band[2]))
	if chart != null and _native_camera_ok():
		_fx_ring_table(chart, beat)
		if not _fx_table_points.is_empty():
			var projected := NativeDraw.arc_grid(_fx_table_points, _fx_table_gaps, bases, span, 16,
				scales, _ring_root.transform, _camera.get_camera_transform(),
				_camera.get_camera_projection(), _camera.get_viewport().get_visible_rect().size)
			if projected.size() == active.size() * bands.size() * 17:
				# 逐条 AA 折线进本层批次（几何与 glow_lines_aa 的三带完全相同）。
				var lines := NativeDraw.glow_lines(projected, 16, light_alpha, light_colors, lighten,
					band_alpha)
				if not lines.is_empty():
					for line in lines:
						canvas.draw_polyline_colors(line["points"], line["colors"],
							float(bands[int(line["band"])][1]) * size, true)
					canvas.flush()
					return
	# 回退：逐点查表 + 投影 + 包络（原生后端缺失时）。
	var angles := PackedFloat64Array()
	var fallback_scales := PackedFloat64Array()
	for light in active:
		var base: float = float(light["angle"])
		for band in bands:
			for i in 17:
				var q: float = float(i) / 16.0 * 2.0 - 1.0
				angles.append(base + q * span)
				fallback_scales.append(float(band[0]))
	var projected := PackedVector2Array()
	if chart != null and _camera != null and _camera.is_inside_tree():
		_fx_ring_table(chart, beat)
		projected = NativeDraw.project_ring(_fx_table_points, _fx_table_gaps, angles, fallback_scales,
			_ring_root.transform, _camera.get_camera_transform(), _camera.get_camera_projection(),
			_camera.get_viewport().get_visible_rect().size)
	var batched := projected.size() == angles.size()
	var at := 0
	for light in active:
		var age: float = float(light.get("age", 0.0))
		var p: float = clampf(age / float(light.get("sec", sec)), 0.0, 1.0)
		var alpha: float = pow(1.0 - p, 1.6)
		var color: Color = light["color"]
		for band in bands:
			var line: PackedVector2Array = PackedVector2Array()
			var colors: PackedColorArray = PackedColorArray()
			for i in 17:
				var q: float = float(i) / 16.0 * 2.0 - 1.0
				var point: Vector2
				if batched:
					point = projected[at]
				else:
					point = _fx_arc_point_scaled(float(light["angle"]) + q * span, beat, float(band[0]))
				at += 1
				if not _valid_point(point):
					continue
				var envelope: float = pow(maxf(0.0, cos(q * PI * 0.5)), 1.4)
				line.append(point)
				colors.append(Color(color.lightened(float(band[3])), float(band[2]) * alpha * envelope))
			if line.size() >= 2:
				canvas.draw_polyline_colors(line, colors, float(band[1]) * size, true)
	canvas.flush()

static func note_pop_scale(age: float, sec: float = NOTE_POP_SEC) -> float:
	var t := clampf(age / sec, 0.0, 1.0)
	return 1.0 + (NOTE_POP_SCALE - 1.0) * (1.0 - pow(1.0 - t, 2.0))


## Path 星头整颗放大：同一缓动，但旧版的目标是 2.2×，比 Tap 更明显。
static func path_pop_scale(age: float, sec: float = NOTE_POP_SEC) -> float:
	var t := clampf(age / sec, 0.0, 1.0)
	return 1.0 + (PATH_POP_SCALE - 1.0) * (1.0 - pow(1.0 - t, 2.0))


## Path 头/尾爆点画在 Path 层最前面：整颗星头/尾环放大 2.2×，随后画的本体压在上面。
func _draw_path_head_pops(canvas: DrawSink) -> void:
	if _note_pops.is_empty():
		return
	var beat_now := get_time_beat()
	for pop in _note_pops:
		var kind := String(pop.get("kind", ""))
		if kind != "path" and kind != "path_tail":
			continue
		var sec := float(pop.get("sec", NOTE_POP_SEC))
		var age := float(pop.get("age", 0.0))
		if age > sec:
			continue
		var alpha := 1.0 - age / sec
		if alpha <= 0.01:
			continue
		var point := _follow_point(pop, beat_now)
		if not _valid_point(point):
			continue
		var color: Color = pop["color"]
		if kind == "path":
			var width := float(pop.get("width", 0.0))
			if width > 0.0:
				_draw_path_head_ball(canvas, point, Vector2.ZERO,
					width * path_pop_scale(age, sec), color, alpha)
		else:
			_draw_path_tail(canvas, point, true,
				float(pop.get("scale", 1.0)) * path_pop_scale(age, sec), color, alpha)


## Path 爆点还活着时，path 层也要每帧重画（编辑器暂停时只有 fx 层会动）。
func _path_pops_alive() -> bool:
	for pop in _note_pops:
		var kind := String(pop.get("kind", ""))
		if kind == "path" or kind == "path_tail":
			return true
	return false


func _draw_note_pops(target: Control) -> void:
	if _note_pops.is_empty():
		return
	# 所有爆点攒成一份几何，一次 triangle_array 提交（顺序就是原来的叠放顺序）。
	# 原生路径整层一次 pops_layer；Anchor/Bell 的菱形贴图仍走旧路径（纹理按半径烘）。
	var canvas := _draw_sink("note_pops", target)
	if canvas.atlas.is_empty():
		for pop in _note_pops:
			if String(pop.get("kind", "")) in ["path", "path_tail"]:
				continue
			_draw_pop_old(canvas, pop)
		canvas.flush()
		return
	var flat := PackedVector2Array()
	var offsets := PackedInt32Array([0])
	var centers := PackedVector2Array()
	var ages := PackedFloat64Array()
	var secs := PackedFloat64Array()
	var widths := PackedFloat64Array()
	var caps := PackedFloat64Array()
	var colors := PackedColorArray()
	var native := true
	for pop in _note_pops:
		var kind := String(pop.get("kind", ""))
		if kind in ["path", "path_tail"]:
			continue
		var age := float(pop.get("age", 0.0))
		var sec := float(pop.get("sec", NOTE_POP_SEC))
		var t := clampf(age / sec, 0.0, 1.0)
		var alpha := 1.0 - t
		if alpha <= 0.01:
			continue
		if kind in ["anchor", "bell"]:
			# 菱形用按半径烘的贴图，换纹理会 flush 批次；先提交前面的 Tap 爆点。
			if native and offsets.size() > 1:
				if not canvas.pops_layer(flat, offsets, centers, ages, secs, widths, caps,
						colors, NOTE_POP_SCALE, 0.08):
					native = false
				canvas.flush()
				flat = PackedVector2Array()
				offsets = PackedInt32Array([0])
				centers = PackedVector2Array()
				ages = PackedFloat64Array()
				secs = PackedFloat64Array()
				widths = PackedFloat64Array()
				caps = PackedFloat64Array()
				colors = PackedColorArray()
			if native:
				_draw_pop_old(canvas, pop)
			else:
				_draw_pop_old(canvas, pop)
			continue
		var points: PackedVector2Array = pop.get("points", PackedVector2Array())
		if points.size() < 2:
			continue
		if not native:
			_draw_pop_old(canvas, pop)
			continue
		flat.append_array(points)
		offsets.append(flat.size())
		centers.append(pop.get("center", Vector2.ZERO))
		ages.append(age)
		secs.append(sec)
		widths.append(float(pop.get("width", 1.0)))
		caps.append(float(pop.get("cap", 1.0)))
		colors.append(pop.get("color", Color.WHITE))
	if native and offsets.size() > 1:
		if not canvas.pops_layer(flat, offsets, centers, ages, secs, widths, caps, colors,
				NOTE_POP_SCALE, 0.08):
			native = false
	if not native:
		# 原生批次在途中不可用：退回逐条 DrawSink 直接绘制（顺序不变）。
		for pop in _note_pops:
			if String(pop.get("kind", "")) in ["path", "path_tail"]:
				continue
			_draw_pop_old(canvas, pop)
	canvas.flush()


## 单个爆点的旧路径：Anchor/Bell 的菱形按半径烘贴图，或原生批次不可用时使用。
func _draw_pop_old(canvas: DrawSink, pop: Dictionary) -> void:
	var sec := float(pop.get("sec", NOTE_POP_SEC))
	var age := float(pop.get("age", 0.0))
	var t := clampf(age / sec, 0.0, 1.0)
	var alpha := 1.0 - t
	if alpha <= 0.01:
		return
	var pop_scale := note_pop_scale(age, sec)
	var color: Color = pop["color"]
	var flash := clampf(1.0 - age / 0.08, 0.0, 1.0)
	var points: PackedVector2Array = pop["points"]
	var center: Vector2 = pop["center"]
	var scaled := NativeDraw.scale_points(points, center, pop_scale)
	if scaled.is_empty():
		scaled = PackedVector2Array()
		for p in points:
			scaled.append(center + (p - center) * pop_scale)
	if scaled.size() < 2:
		return
	var width := float(pop["width"]) * pop_scale
	var cap := float(pop["cap"]) * pop_scale
	_aa_stack(canvas, scaled,
		PackedFloat64Array([width + 5.0 * pop_scale, width, maxf(3.0, width * 0.62)]),
		PackedColorArray([Color(0, 0, 0, 0.55 * alpha), Color(1, 1, 1, 0.92 * alpha),
			Color(color.r, color.g, color.b, 0.94 * alpha)]))
	var centers := PackedVector2Array([scaled[0], scaled[0], scaled[0], scaled[-1],
		scaled[-1], scaled[-1]])
	var radii := PackedFloat64Array([cap * 2.0, cap * 1.58, cap, cap * 2.0, cap * 1.58, cap])
	var tints := PackedColorArray([
		Color(0, 0, 0, 0.66 * alpha), Color(1, 1, 1, 0.94 * alpha),
		Color(color.r, color.g, color.b, 0.95 * alpha),
		Color(0, 0, 0, 0.66 * alpha), Color(1, 1, 1, 0.94 * alpha),
		Color(color.r, color.g, color.b, 0.95 * alpha)])
	# 菱形跟着缩放中心走；采样数为奇数时数组中点会偏半格。
	var middle := center
	if String(pop.get("kind", "")) in ["anchor", "bell"]:
		canvas.circles(centers, radii, tints)
		_draw_anchor_diamond(canvas, middle, float(pop["marker"]) * pop_scale, color, alpha)
	else:
		centers.append(middle)
		centers.append(middle)
		centers.append(middle)
		radii.append(cap * 1.33)
		radii.append(cap)
		radii.append(cap * 0.5)
		tints.append(Color(0, 0, 0, 0.55 * alpha))
		tints.append(Color(1, 1, 1, 0.96 * alpha))
		tints.append(Color(color.r, color.g, color.b, alpha))
		canvas.circles(centers, radii, tints)
	if flash > 0.0:
		canvas.draw_polyline(scaled, Color(1, 1, 1, 0.50 * flash), maxf(2.0, width * 0.30), true)


func _pop_circle(canvas: Control, native: bool, centers: PackedVector2Array,
		radii: PackedFloat64Array, colors: PackedColorArray, center: Vector2,
		radius: float, color: Color) -> void:
	if not native:
		canvas.draw_circle(center, radius, color)
		return
	centers.append(center)
	radii.append(radius)
	colors.append(color)


## 一批小圆一次提交。原生层不可用或返回空时逐圆 draw_circle（画面不变）。
static func _flush_circles(canvas: CanvasItem, centers: PackedVector2Array,
		radii: PackedFloat64Array, colors: PackedColorArray) -> void:
	if centers.is_empty():
		return
	var fan := NativeDraw.circles(centers, radii, colors)
	if fan.is_empty():
		for i in centers.size():
			canvas.draw_circle(centers[i], radii[i], colors[i])
		return
	# 带索引直接提交：draw_polygon 会把每个圆的扇形当成一个多边形重新三角化，
	# 多个圆自交时三角化失败、画面会坏。
	RenderingServer.canvas_item_add_triangle_array(canvas.get_canvas_item(), fan["indices"],
		fan["points"], fan["colors"])


## 判定字档位：CRITICAL 最高，PERFECT/FULL 次之；未知标签保持显示。
static func judge_tier_rank(label: String) -> int:
	match label:
		"CRITICAL": return 0
		"PERFECT", "FULL": return 1
		"GREAT": return 2
		"GOOD", "FRAY": return 3
		"BAD": return 4
		"MISS", "LOST": return 5
	return -1


## 命中特效的层数档位：CRITICAL/PERFECT/FULL 同一档；FRAY/LOST 保持旧档。
static func fx_rank(label: String) -> int:
	match label:
		"CRITICAL", "PERFECT", "FULL": return 0
		"GREAT": return 1
		"GOOD", "FRAY": return 2
		"BAD": return 3
		"LOST": return 4
	return 4


static func judge_label_visible(label: String, filter: String) -> bool:
	if label.is_empty():
		return false
	var rank := judge_tier_rank(label)
	if rank < 0:
		return true
	match filter:
		"below_critical": return rank >= 1
		"below_perfect": return rank >= 2
		"below_great": return rank >= 3
		"below_good": return rank >= 4
		"miss_only": return rank >= 5
		_: return true


## 判定字/命中特效跟随当前环倾斜、形变和投影；没有 follow 的旧脉冲仍用命中瞬间的位置。
func _follow_point(entry: Dictionary, beat: float) -> Vector2:
	var follow: Variant = entry.get("follow")
	if follow is Dictionary:
		var data := follow as Dictionary
		var chart := get_chart()
		match String(data.get("follow", "")):
			"path":
				if chart != null:
					return _path_local_screen(chart, data.get("local", Vector2.INF), beat)
			"angle":
				if chart != null:
					return project_u(fposmod(float(data.get("u", 0.0)), 1.0), beat)
			"bell":
				if chart != null:
					var bell_note: Note = chart.notes_by_id().get(int(data.get("id", -1)))
					if bell_note != null:
						var screen := bell_screen(bell_note, beat)
						if not screen.is_empty():
							return screen["center"]
			"note":
				if chart != null:
					var note: Note = chart.notes_by_id().get(int(data.get("id", -1)))
					if note != null:
						return note_head_screen(note, beat)
			"center":
				var center := project_design(Vector2.ZERO)
				if _valid_point(center):
					return center
	if entry.has("pos"):
		return entry["pos"]
	return entry.get("point", Vector2.INF)


func _draw_pulses(canvas: Control) -> void:
	if _pulses.is_empty():
		return
	# 判定字位置（试玩可切）：跟音符 / 环内 / 环外 / 屏幕中心 / 关。
	var judge_mode := "note"
	var judge_filter := "all"
	var center_label_index := -1
	if playtest_mode:
		judge_mode = String(hud_options.get("judge_position", "ring_out"))
		judge_filter = String(hud_options.get("judge_filter", "all"))
		if judge_mode == "center":
			# 居中固定位只画最新一条判定，否则 0.42s 内的脉冲会叠成一团。
			for i in range(_pulses.size() - 1, -1, -1):
				if judge_label_visible(String(_pulses[i].get("label", "")), judge_filter):
					center_label_index = i
					break
	# 脉冲多时只给最新的 6 个画完整特效，其余降级成一个细环。
	# 判定字永远单独绘制，不跟特效预算一起消失。
	var hit_fx_total := 0
	for other in _pulses:
		if String(other.get("kind", "tap")) != "lock" \
				and not String(other.get("label", "")).is_empty():
			hit_fx_total += 1
	var crowded := fx_budget != "full" or hit_fx_total > 6
	var remaining_hit_fx := hit_fx_total
	var beat_now := get_time_beat()
	var height_scale := clampf(canvas.size.y / 900.0, 0.8, 1.8)
	var hud_scale := clampf(float(hud_options.get("scale", 100)) / 100.0, 0.5, 2.0)
	var judge_base := 26.0 * height_scale * hud_scale
	var detail_size := int(round(12.0 * height_scale)) if playtest_mode else 12
	var bold_font := UITheme.bold_font()
	for index in _pulses.size():
		var pulse: Dictionary = _pulses[index]
		var kind := String(pulse.get("kind", "tap"))
		var label := String(pulse.get("label", ""))
		var hit_fx := kind != "lock" and not label.is_empty()
		if hit_fx:
			remaining_hit_fx -= 1
		var age := float(pulse.get("age", 0.0))
		var alpha := clampf(1.0 - age / 0.42, 0.0, 1.0)
		var point := _follow_point(pulse, beat_now)
		if not _valid_point(point):
			continue
		var color: Color = pulse["color"]
		# 星头和锁定环是功能性提示，不受「命中特效」三档影响；Seek 和其它音符一样。
		var own_fx := kind == "path" or kind == "lock"
		# 「PERFECT 特效」关掉时，PERFECT 命中只留判定字。
		var perfect_burst := (label == "CRITICAL" or label == "PERFECT" or label == "FULL") \
			and not show_perfect_fx and not own_fx
		if (fx_budget != "off" or own_fx) and not perfect_burst:
			if not own_fx and crowded and remaining_hit_fx >= 6:
				canvas.draw_arc(point, 16.0 + age * 30.0, 0.0, TAU, 16, Color(color.r, color.g, color.b, 0.5 * alpha), 2.0, false)
			else:
				var fx_scale := float(pulse.get("scale", 1.0))
				if not own_fx and fx_budget == "light":
					fx_scale *= 0.72
				var scaled := absf(fx_scale - 1.0) > 0.001
				if scaled:
					canvas.draw_set_transform(point, 0.0, Vector2(fx_scale, fx_scale))
				var fx_point := Vector2.ZERO if scaled else point
				# MISS 统一走红碎片，即使 Path 头 MISS 也用 Path 字体。
				if label == "MISS":
					_draw_fx_miss(canvas, fx_point, color, age)
				elif kind == "path":
					_draw_fx_path_head(canvas, fx_point, point, fx_scale, color, age)
				elif kind == "lock":
					_draw_fx_lock(canvas, fx_point, point, fx_scale, age, color)
				else:
					_draw_fx_burst(canvas, fx_point, point, fx_scale, color, age, fx_rank(label),
						float(pulse.get("fx_sec", FX_BURST_SEC)))
				if scaled:
					canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		if not judge_label_visible(label, judge_filter):
			continue
		# 试玩 HUD 也直接显示 FAST / LATE：Estella / WACCA 都是即时反馈，不用等暂停页。
		var detail := String(pulse.get("detail", ""))
		var label_y := float(pulse.get("label_y", 0.0))
		var pos := point + Vector2(30, -40 - age * 30 + label_y)
		var label_alpha := alpha
		var detail_alpha := 0.72 * alpha
		var outline_alpha := 0.55 * alpha
		# 街机判定字：26px 基准（900 高），随 HUD 缩放；命中 0.1s 内从 1.25 倍缩回原大。
		var font_size := int(round(judge_base * (1.0 + 0.25 * clampf(1.0 - age / 0.10, 0.0, 1.0))))
		var outline_size := 6
		if kind == "path":
			# Path 保留专用字号；落点规则和 Tap/Hold/Bell/Anchor 完全一致。
			font_size = _path_label_font_size()
			outline_size = maxi(4, int(font_size * 0.24))
		var main_key := "j:%s|%d|%d" % [label, font_size, outline_size]
		var main_width := float(_judge_text_entry(main_key, label, bold_font, font_size)[2])
		var detail_key := ""
		var detail_width := 0.0
		if not detail.is_empty():
			detail_key = "d:%s|%d" % [detail, detail_size]
			detail_width = float(_judge_text_entry(detail_key, detail, UITheme.FONT_REGULAR,
				detail_size)[2])
		if judge_mode == "ring_in" or judge_mode == "ring_out":
			# 所有音符类型统一贴真实判定环：按当前环半径、不按音符落点半径。
			var ring_radius := _ring_radius_toward(point, beat_now)
			pos = _ring_judge_label_point(point, canvas.size, label, detail, font_size, detail_size,
				judge_mode == "ring_out", label_y, ring_radius, main_width, detail_width)
		elif judge_mode == "center":
			if index != center_label_index:
				continue
			# 真正的屏幕中心：固定，不随 age 上飘；detail 也居中。
			pos = center_judge_label_pos(canvas.size, main_width, font_size, detail_size,
				not detail.is_empty())
		elif judge_mode == "off":
			continue
		_draw_cached_line(canvas, main_key, label,
			bold_font, font_size, pos, Color(color.r, color.g, color.b, label_alpha),
			outline_size, Color(0, 0, 0, outline_alpha))
		# FAST / LATE 提示：判定反馈不清时，把偏差方向直接写在判定字下面。
		if not detail.is_empty():
			# 两行共用一条中线；center 模式自然就是屏幕中心。
			var detail_pos := pos + Vector2((main_width - detail_width) * 0.5, detail_size + 2)
			_draw_cached_line(canvas, detail_key, detail,
				UITheme.FONT_REGULAR, detail_size, detail_pos,
				Color(1, 1, 1, detail_alpha))


## 判定字/偏差行的 TextLine 缓存：字号和文字不变时不再每帧重新排版。
var _judge_text: Dictionary = {}


## 缓存项：[TextLine, ascent, width]，width 与 font.get_string_size() 逐位一致。
func _judge_text_entry(key: String, text: String, font: Font, font_size: int) -> Array:
	var entry: Array = _judge_text.get(key, [])
	if entry.is_empty():
		var line := TextLine.new()
		line.add_string(text, font, font_size)
		entry = [line, line.get_line_ascent(),
			font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x]
		_judge_text[key] = entry
	return entry


func _draw_cached_line(canvas: Control, key: String, text: String, font: Font, font_size: int,
		pos: Vector2, color: Color, outline_size: int = 0,
		outline_color: Color = Color.TRANSPARENT) -> void:
	var entry := _judge_text_entry(key, text, font, font_size)
	var line: TextLine = entry[0]
	var origin := label_origin(pos, float(entry[1]))
	if outline_size > 0:
		line.draw_outline(canvas.get_canvas_item(), origin, outline_size, outline_color)
	line.draw(canvas.get_canvas_item(), origin, color)


## 星星判定字字号：约环半径 6.5%，随 HUD 缩放，小预览自动缩、大屏封顶。
func _path_label_font_size() -> int:
	var hud_scale := clampf(float(hud_options.get("scale", 100)) / 100.0, 0.5, 2.0)
	return int(round(clampf(_avg_radius_cache * 0.065, 18.0, 40.0) * hud_scale))


func _path_label_point(point: Vector2, bounds: Vector2, label: String, detail: String, font_size: int, detail_size: int) -> Vector2:
	var width := UITheme.bold_font().get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	if not detail.is_empty():
		width = maxf(width, UITheme.FONT_REGULAR.get_string_size(detail, HORIZONTAL_ALIGNMENT_LEFT, -1, detail_size).x)
	var block := Vector2(width, float(font_size) + float(detail_size) + 6.0)
	var center := project_design(Vector2.ZERO)
	if not _valid_point(center):
		center = bounds * 0.5
	return path_label_pos(point, center, bounds, block, float(font_size) * 0.82)


## 屏幕中心模式的基线位置：主字块整体居中，detail 在下面继续居中。
static func center_judge_label_pos(bounds: Vector2, main_width: float, font_size: int,
		detail_size: int, has_detail: bool) -> Vector2:
	var block_h := float(font_size) + (float(detail_size) + 2.0 if has_detail else 0.0)
	var top := bounds.y * 0.5 - block_h * 0.5
	return Vector2(bounds.x * 0.5 - main_width * 0.5, top + float(font_size))


## 环内/环外判定字：方向取音符落点，半径始终贴当前真实判定环。
## 偏移随字号和环半径缩放；同角度的多条判定沿半径方向错开。
func _ring_judge_label_point(point: Vector2, bounds: Vector2, label: String, detail: String, font_size: int, detail_size: int, outward: bool, stack: float, ring_radius: float = -1.0, main_width: float = -1.0, detail_width: float = -1.0) -> Vector2:
	var center := project_design(Vector2.ZERO)
	if not _valid_point(center):
		center = bounds * 0.5
	var width := main_width
	if width < 0.0:
		width = UITheme.bold_font().get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	if not detail.is_empty():
		var width_detail := detail_width
		if width_detail < 0.0:
			width_detail = UITheme.FONT_REGULAR.get_string_size(detail,
				HORIZONTAL_ALIGNMENT_LEFT, -1, detail_size).x
		width = maxf(width, width_detail)
	var block_h := float(font_size) + (float(detail_size) + 2.0 if not detail.is_empty() else 0.0)
	var dir := (point - center).normalized() if point.distance_to(center) > 4.0 else Vector2.UP
	var offset := ring_label_offset(_avg_radius_cache, font_size, width, block_h, dir)
	var anchor := judge_label_anchor(point, center, _avg_radius_cache, offset, outward, stack, ring_radius)
	# pos 是基线；+0.36×字号把字形视觉中心落在 anchor 上（TextLine 还要再减 ascent）。
	var pos := anchor + Vector2(-width * 0.5, float(font_size) * 0.36)
	var margin := 8.0
	pos.x = clampf(pos.x, margin, maxf(margin, bounds.x - width - margin))
	pos.y = clampf(pos.y, float(font_size) * 0.8 + margin, maxf(float(font_size) * 0.8 + margin, bounds.y - block_h - margin))
	return pos


## 环内/外偏移：按标签在该方向上的半宽/半高再加 padding，保证字形边缘不压到判定环。
static func ring_label_offset(avg_radius: float, font_size: int, width: float, block_h: float,
		dir: Vector2) -> float:
	var pad := clampf(maxf(float(font_size) * 0.5, avg_radius * 0.04), 12.0, 36.0)
	var extent := absf(dir.x) * width * 0.5 + absf(dir.y) * block_h * 0.5
	return clampf(maxf(extent + pad, avg_radius * 0.08), 26.0, 140.0)


## 当前拍、当前方向上判定环的真实屏幕半径；环形变/倾斜时跟着变。
func _ring_radius_toward(point: Vector2, beat: float) -> float:
	var center := project_design(Vector2.ZERO)
	if not _valid_point(center):
		return _avg_radius_cache
	var dir := point - center
	if dir.length() < 4.0:
		return _avg_radius_cache
	# 屏幕方向不能直接当成分段参数 u：倾斜/椭圆/非圆边界下要用环平面反投影。
	var design := _screen_to_ring_plane(point)
	var u := fposmod(atan2(dir.y, dir.x) / TAU, 1.0)
	if design.is_finite() and design.length() > 0.0001:
		u = fposmod(atan2(design.y, design.x) / TAU, 1.0)
	var ring := project_u(u, beat)
	if not _valid_point(ring):
		return _avg_radius_cache
	return maxf(1.0, ring.distance_to(center))


## 判定字锚点：方向取音符落点；传了 ring_radius 就贴真实判定环，
## 没传（测试/旧调用）仍按落点到环心的距离并至少 0.55R。
static func judge_label_anchor(point: Vector2, center: Vector2, fallback_radius: float, offset: float, outward: bool, stack: float = 0.0, ring_radius: float = -1.0) -> Vector2:
	var dir := point - center
	var dist := dir.length()
	if dist < 4.0:
		dir = Vector2.UP
		dist = maxf(1.0, fallback_radius)
	else:
		dir /= dist
	var radius := ring_radius if ring_radius > 0.0 else maxf(dist, maxf(1.0, fallback_radius) * 0.55)
	var signed := (offset + stack) if outward else -(offset + stack)
	return center + dir * (radius + signed)


## 星头爆环半径 116px：优先推到外侧，放不下就换内侧，最后夹进画面避免裁切。
static func path_label_pos(point: Vector2, center: Vector2, bounds: Vector2, block: Vector2, ascent: float, dist: float = 132.0) -> Vector2:
	var dir := point - center
	dir = dir.normalized() if dir.length() > 4.0 else Vector2.UP
	var margin := 10.0
	var outward := point + dir * dist
	if _label_fits(outward, bounds, block, ascent, margin):
		return outward
	var inward := point - dir * dist
	if _label_fits(inward, bounds, block, ascent, margin):
		return inward
	return Vector2(
		clampf(outward.x, margin, maxf(margin, bounds.x - block.x - margin)),
		clampf(outward.y, ascent + margin, maxf(ascent + margin, bounds.y - block.y - margin)))


static func _label_fits(pos: Vector2, bounds: Vector2, block: Vector2, ascent: float, margin: float) -> bool:
	return pos.x >= margin and pos.x + block.x <= bounds.x - margin \
		and pos.y - ascent >= margin and pos.y + block.y <= bounds.y - margin


func _draw_fx_path_head(canvas: Control, point: Vector2, center: Vector2, scale: float,
		color: Color, age: float) -> void:
	# osu!std 式发散：白闪 + 双层扩散圆环 + 12 道放射线，星头命中一眼可见。
	if age >= PATH_HEAD_FX_SEC:
		return
	var t := clampf(age / PATH_HEAD_FX_SEC, 0.0, 1.0)
	var fade := 1.0 - t
	var flash := clampf(1.0 - age / 0.10, 0.0, 1.0)
	if flash > 0.0:
		_queue_fx_dot(canvas, point, 14.0 + 26.0 * flash, center, scale,
			Color(1, 1, 1, 0.55 * flash))
		_queue_fx_dot(canvas, point, 8.0 + 8.0 * flash, center, scale,
			Color(1, 1, 1, 0.95 * flash))
	var main_radius := 12.0 + 104.0 * (1.0 - pow(1.0 - t, 2.4))
	canvas.draw_arc(point, main_radius, 0.0, TAU, 48, Color(1, 1, 1, 0.85 * fade),
		2.0 + 5.0 * fade, false)
	var delayed := clampf((age - 0.05) / PATH_HEAD_FX_SEC, 0.0, 1.0)
	if delayed > 0.0:
		var fade2 := 1.0 - delayed
		var second_radius := 8.0 + 74.0 * (1.0 - pow(1.0 - delayed, 2.0))
		canvas.draw_arc(point, second_radius, 0.0, TAU, 36,
			Color(color.r, color.g, color.b, 0.65 * fade2), 1.6 + 3.0 * fade2, false)
	for k in 12:
		var angle := float(k) * TAU / 12.0 + age * 0.5
		var dir := Vector2(cos(angle), sin(angle))
		var inner := point + dir * (10.0 + 18.0 * t)
		var outer := point + dir * (24.0 + 78.0 * t)
		canvas.draw_line(inner, outer, Color(1, 1, 1, 0.80 * fade), 1.6 + 1.6 * fade, false)
	canvas.draw_circle(point, 14.0 * fade, Color(color.r, color.g, color.b, 0.35 * fade))
	canvas.draw_circle(point, 7.0 * fade, Color(1, 1, 1, 0.95 * fade))


func _draw_fx_lock(canvas: Control, point: Vector2, center: Vector2, scale: float, age: float,
		color: Color = UITheme.KEY_YELLOW) -> void:
	# 在场锁定：一圈快速收束的环，不写判定字；告诉玩家“已经算上了”。
	var t := clampf(age / 0.18, 0.0, 1.0)
	var fade := 1.0 - t
	canvas.draw_arc(point, lerpf(30.0, 12.0, t), 0.0, TAU, 32,
		Color(color.r, color.g, color.b, 0.9 * fade), 2.0 + 2.0 * fade, false)
	_queue_fx_dot(canvas, point, 3.0 * fade, center, scale, Color(1, 1, 1, 0.85 * fade))


## 命中爆点的分层：Tap 不再画最外环；PERFECT/GREAT 都有核心环、星和中心光，GOOD 只留核心环，BAD 只留细环和少量碎光。
static func fx_tier_layers(rank: int) -> int:
	match rank:
		0:
			return FX_FLASH | FX_STAR | FX_DISK | FX_CORE_RING
		1:
			return FX_FLASH | FX_STAR | FX_DISK | FX_CORE_RING
		2:
			return FX_DISK | FX_CORE_RING
		3:
			return FX_CORE_RING | FX_SPARKS
	return FX_FLASH | FX_STAR | FX_DISK | FX_CORE_RING


func _draw_fx_burst(canvas: Control, point: Vector2, center: Vector2, scale: float, color: Color,
		age: float, rank: int = 0, sec: float = FX_BURST_SEC) -> void:
	# 舞萌式：白闪 + 冲击环 + 四角星；所有档位同一节奏，只差层数和大小。
	if age >= sec:
		return
	var layers := fx_tier_layers(rank)
	var t := clampf(age / sec, 0.0, 1.0)
	var fade := 1.0 - t
	var flash := clampf(1.0 - age / FX_FLASH_SEC, 0.0, 1.0)
	if layers & FX_FLASH and flash > 0.0:
		var flash_scale := 1.0 if rank == 0 else 0.78
		_queue_fx_dot(canvas, point, (48.0 * flash + 8.0) * flash_scale, center, scale,
			Color(color.r, color.g, color.b, 0.18 * flash))
		_queue_fx_dot(canvas, point, (26.0 * flash + 5.0) * flash_scale, center, scale,
			Color(1, 1, 1, 0.30 * flash))
		_queue_fx_dot(canvas, point, (13.0 * flash + 3.0) * flash_scale, center, scale,
			Color(1, 1, 1, 0.92 * flash))
	if layers & FX_STAR and flash > 0.0:
		# 舞萌式四角星：命中瞬间在音符上炸开一颗星。
		var spin := -PI * 0.5 + age * 0.9
		var star_scale := 1.0 if rank == 0 else 0.78
		var star_points := NativeDraw.spiky(point, spin, (40.0 * flash + 10.0) * star_scale,
			(13.0 * flash + 5.0) * star_scale, 4)
		if star_points.is_empty():
			star_points = PackedVector2Array()
			for i in 8:
				var angle := spin + TAU * float(i) / 8.0
				var radius := ((40.0 * flash + 10.0) if i % 2 == 0 else (13.0 * flash + 5.0)) * star_scale
				star_points.append(point + Vector2(cos(angle), sin(angle)) * radius)
		canvas.draw_colored_polygon(star_points, Color(1, 1, 1, 0.26 * flash))
		var star_outline := star_points.duplicate()
		star_outline.append(star_points[0])
		canvas.draw_polyline(star_outline, Color(1, 1, 1, 0.78 * flash), 2.0, false)
	if layers & FX_DISK:
		_queue_fx_dot(canvas, point, 30.0 + 42.0 * t, center, scale,
			Color(color.r, color.g, color.b, 0.12 * fade))
	if layers & FX_CORE_RING:
		var core_r := 14.0 + 82.0 * (1.0 - pow(1.0 - t, 3.0))
		if rank >= 3:
			core_r = 10.0 + 34.0 * (1.0 - pow(1.0 - t, 2.0))
		var core_alpha := 0.78 if rank <= 1 else 0.62
		canvas.draw_arc(point, core_r, 0.0, TAU, 20, Color(color.r, color.g, color.b, core_alpha * fade),
			3.0 + 6.0 * fade if rank <= 1 else 1.4 + 2.2 * fade, false)
	if layers & FX_SPARKS:
		for i in 3:
			var angle := -PI * 0.5 + TAU * float(i) / 3.0 + 0.4 + t * 0.35
			var dir := Vector2(cos(angle), sin(angle))
			var r0 := 12.0 + 26.0 * t
			var r1 := r0 + 9.0 * fade
			canvas.draw_line(point + dir * r0, point + dir * r1,
				Color(color.r, color.g, color.b, 0.70 * fade), 2.2 * fade + 0.5, true)
	_queue_fx_dot(canvas, point, (6.0 if rank >= 3 else 8.0) * fade, center, scale,
		Color(color.r, color.g, color.b, fade))


## MISS：不延长音符本体，只在判定点炸出碎片 + 一段断轨光，0.18s 收干净。
func _draw_fx_miss(canvas: Control, point: Vector2, color: Color, age: float) -> void:
	var t := clampf(age / 0.18, 0.0, 1.0)
	if t >= 1.0:
		return
	var fade := 1.0 - t
	# 断轨光：三段弧向外散开，像轨道被切断。
	var ring_r := 10.0 + 34.0 * (1.0 - pow(1.0 - t, 2.0))
	for i in 3:
		var a0 := TAU * float(i) / 3.0 + 0.45 + t * 0.35
		canvas.draw_arc(point, ring_r, a0, a0 + 1.15, 14,
			Color(color.r, color.g, color.b, 0.70 * fade), 2.0 + 2.5 * fade, false)
	# 碎片：六片向外飞、逐渐收窄。
	var shard := Color(color.lightened(0.25).r, color.lightened(0.25).g, color.lightened(0.25).b, 0.85 * fade)
	for i in 6:
		var a := TAU * float(i) / 6.0 + 0.22 + t * 0.55
		var dir := Vector2(cos(a), sin(a))
		var side := Vector2(-dir.y, dir.x)
		var r0 := 6.0 + 24.0 * (1.0 - pow(1.0 - t, 2.0))
		var r1 := r0 + 8.0 * fade + 2.0
		var half := 2.6 * fade + 0.5
		var base := point + dir * r0
		canvas.draw_colored_polygon(PackedVector2Array([
			base + side * half, base - side * half, point + dir * r1]), shard)


## draw_string 每帧都会重新排版（CJK 尤其贵）：缓存 TextLine，只在文字变化时重建。
var _hud_text: Dictionary = {}
## 连击动画：上一次的连击数 + 放大/断连的时间戳。
var _hud_combo_prev: int = 0
var _hud_combo_pop_at: int = -100000
var _hud_combo_break_at: int = -100000
var _hud_combo_broken: int = 0


func _draw_cached_text(canvas: Control, key: String, font: Font, pos: Vector2, text: String, font_size: int, color: Color) -> void:
	var entry: Dictionary = _hud_text.get(key, {})
	if entry.is_empty() or String(entry["text"]) != text or int(entry["size"]) != font_size:
		var line := TextLine.new()
		line.add_string(text, font, font_size)
		entry = {"text": text, "size": font_size, "line": line}
		_hud_text[key] = entry
	(entry["line"] as TextLine).draw(canvas.get_canvas_item(), pos, color)


## 实时 HUD：环进度/判定环动画。编辑器另有整块仪表，一起限到 60Hz。
func _draw_hud_live(canvas: Control, chart: Chart, t: float) -> void:
	if playtest_mode:
		var bounds := size
		if bounds.x < 320.0 or bounds.y < 240.0:
			return
		var op := clampf(float(hud_options.get("opacity", 100)) / 100.0, 0.3, 1.0)
		var hs := clampf(bounds.y / 900.0, 0.8, 1.8)
		var s := hs * clampf(float(hud_options.get("scale", 100)) / 100.0, 0.5, 2.0)
		var progress := clampf(t / maxf(1.0, chart.duration_beats()), 0.0, 1.0)
		_draw_ring_gauge(canvas, progress, hud_accuracy, s, op)
		return
	_draw_editor_hud(canvas, chart, t)


## 静态 HUD：左右信息列，只在数值刷新（20Hz）时重画。
func _draw_hud_static(canvas: Control, chart: Chart, t: float) -> void:
	if playtest_mode:
		_draw_play_hud_columns(canvas, chart, t)
	else:
		_hud_hide_blit()


## 编辑器预览的旧仪表：进度 / 评级 / 准度三段弧 + 误差条。
func _draw_editor_hud(canvas: Control, chart: Chart, t: float) -> void:
	var width := size.x
	var cx := width * 0.5
	var cy := minf(136.0, size.y * 0.20)
	var radius := minf(width * 0.32, 124.0)
	if playtest_mode:
		cy = maxf(170.0, size.y * 0.20)
		radius = minf(width * 0.18, 148.0)
	if radius < 40.0:
		return
	var start := -PI * 0.5 - PI / 6.0
	var end := -PI * 0.5 + PI / 6.0
	var third := (end - start) / 3.0
	if _video_visible():
		canvas.draw_rect(Rect2(cx - radius - 24, cy - radius - 18, radius * 2.0 + 48, radius * 1.25 + 54), Color(0, 0, 0, 0.26))
	canvas.draw_arc(Vector2(cx, cy), radius, start, end, 48, Color(0, 0, 0, 0.55), 30.0, false)
	for i in 3:
		var seg_start := start + third * float(i)
		var seg_end := seg_start + third
		canvas.draw_arc(Vector2(cx, cy), radius, seg_start, seg_end, 24, Color(1, 1, 1, 0.06), 24.0, false)
	var progress := clampf(t / maxf(1.0, chart.duration_beats()), 0.0, 1.0)
	canvas.draw_arc(Vector2(cx, cy), radius, start, start + third * progress, 24, UITheme.INK, 24.0, false)
	if hud_rating != "—" and not hud_rating.is_empty():
		canvas.draw_arc(Vector2(cx, cy), radius, start + third, start + third * 2.0, 24, UITheme.GOLD, 24.0, false)
	var accuracy_ratio := 0.5 if hud_accuracy < 0.0 else clampf(hud_accuracy / 100.0, 0.0, 1.0)
	canvas.draw_arc(Vector2(cx, cy), radius, end - third, end - third + third * accuracy_ratio, 24, UITheme.CYAN, 24.0, false)
	var font := UITheme.bold_font()
	var mono := UITheme.mono_font()
	_draw_cached_text(canvas, "hud_progress", font, Vector2(cx - radius * 0.68, cy - radius * 0.52), "进度", 11, UITheme.INK)
	_draw_cached_text(canvas, "hud_rating", font, Vector2(cx - 18, cy - radius * 0.52), hud_rating, 20, UITheme.INK)
	_draw_cached_text(canvas, "hud_accuracy_label", font, Vector2(cx + radius * 0.48, cy - radius * 0.52), "准度", 11, UITheme.CYAN)
	_draw_cached_text(canvas, "hud_progress_value", mono, Vector2(cx - radius * 0.68, cy - radius * 0.32), "%d%%" % roundi(progress * 100.0), 12, UITheme.INK)
	_draw_cached_text(canvas, "hud_accuracy_value", mono, Vector2(cx + radius * 0.48, cy - radius * 0.32), "—" if hud_accuracy < 0.0 else "%.2f%%" % hud_accuracy, 12, UITheme.INK)
	var baseline_y := cy + radius * 0.44
	var tick_left := cx - radius * 0.80
	var tick_right := cx + radius * 0.80
	canvas.draw_line(Vector2(tick_left, baseline_y), Vector2(tick_right, baseline_y), Color(1, 1, 1, 0.16), 1.0, false)
	for i in 20:
		var x := lerpf(tick_left, tick_right, float(i) / 19.0)
		var error := 0.0
		if i < hud_errors.size():
			error = hud_errors[hud_errors.size() - 1 - i]
		var length := 4.0 + minf(12.0, absf(error) / 32.0 * 12.0) if i < hud_errors.size() else 3.0
		var color := Color(1, 1, 1, 0.14)
		if i < hud_errors.size():
			color = UITheme.CYAN if error < 0.0 else UITheme.CORAL
		canvas.draw_line(Vector2(x, baseline_y - 2.0), Vector2(x, baseline_y - 2.0 - length), color, 2.0, false)
	_draw_cached_text(canvas, "hud_preview", mono, Vector2(cx - 34, baseline_y + 20), "预览 / 非正式", 10, UITheme.MUTED)


## Combo 单独走一层：在音符之前绘制，下落 Tap/Hold/Path 会盖住它。
## 左右两列仍在 HUD 层，不受影响。
func _draw_play_combo_layer(canvas: Control) -> void:
	var bounds := size
	if bounds.x < 320.0 or bounds.y < 240.0:
		return
	var op := clampf(float(hud_options.get("opacity", 100)) / 100.0, 0.3, 1.0)
	var hs := clampf(bounds.y / 900.0, 0.8, 1.8)
	var s := hs * clampf(float(hud_options.get("scale", 100)) / 100.0, 0.5, 2.0)
	var center := project_design(Vector2.ZERO)
	if not _valid_point(center):
		center = bounds * 0.5
	var combo_mode := String(hud_options.get("combo_mode", "center"))
	if combo_mode == "off":
		return
	if combo_mode == "center":
		_draw_combo(canvas, UITheme.bold_font(), center, s, 78.0 * s, 2, op)
		return
	# 右侧：和 _draw_hud_score_column 同一套列起点与纵向排布。
	# 列布局不跟鼠标倾斜走（见 _hud_layout），连击也要用同一份，否则差几像素。
	var metrics := _hud_column_metrics()
	if metrics.is_empty():
		return
	var right_x: float = metrics["right_x"]
	var acc_size := int(round(38.0 * s))
	var label_row := 24.0 * s
	var height := label_row + float(acc_size) + 8.0 * s + 50.0 * s
	var top_y: float = float(metrics["center"].y) - height * 0.5
	var combo_y := top_y + label_row + float(acc_size) + 8.0 * s + 34.0 * s
	_draw_combo(canvas, UITheme.bold_font(), Vector2(right_x, combo_y), s, 34.0 * s, 0, op)


## 试玩 HUD v3：信息贴着环的左右两侧，垂直居中。
## 左：TRACK / 曲名 / 难度 / 可选进度与用时；右：ACCURACY / 大字准度 / 评级章 / 连击。
## 判定字仍在音符处；五档计数只在暂停页和结算页显示。
##
## 两列整块烘进一张贴图：字号不同 = 图集纹理不同，逐行 draw 一行至少一个 draw call
## （实测 13 个），贴图整层只剩 1 个。内容变的那一帧仍直接画文字，下一帧才换贴图，
## 所以永远不会显示上一帧的旧数字。
func _draw_play_hud_columns(canvas: Control, chart: Chart, t: float) -> void:
	var metrics := _hud_column_metrics()
	if metrics.is_empty():
		_hud_hide_blit()
		return
	var rect := _hud_columns_rect(metrics)
	var key := _hud_columns_key(metrics, chart, t, rect)
	# shortcut: 只在画布 1:1 时烘焙。窗口被 canvas_items 拉伸（1920x1080 → 1.2）时
	# 贴图会和直接画的字形相位差半个像素，这种窗口继续逐行画文字。
	if not (_hud_bake_scale_ok() and _hud_bake_ready and _hud_bake_key == key and _hud_bake_rect == rect):
		_hud_hide_blit()
		_draw_hud_columns(canvas, chart, t)
	_draw_hud_corners(canvas, metrics)
	_hud_live_key = key
	_hud_live_rect = rect


## 左右两列（烘焙内容，不含 AUTO/水印）。
func _draw_hud_columns(canvas: Control, chart: Chart, t: float) -> void:
	var bounds := size
	if bounds.x < 320.0 or bounds.y < 240.0:
		return
	var op := clampf(float(hud_options.get("opacity", 100)) / 100.0, 0.3, 1.0)
	var metrics := _hud_column_metrics()
	if metrics.is_empty():
		return
	var s: float = metrics["s"]
	var bold := UITheme.bold_font()
	var mono := UITheme.mono_font()
	var center: Vector2 = metrics["center"]
	var accuracy := hud_accuracy
	var progress := clampf(t / maxf(1.0, chart.duration_beats()), 0.0, 1.0)
	var col_w: float = metrics["col_w"]
	var left_x: float = metrics["left_x"]
	var right_x: float = metrics["right_x"]
	_draw_hud_track_column(canvas, left_x + col_w, col_w, center.y, s, op, progress, bold, mono)
	_draw_hud_score_column(canvas, right_x, col_w, center.y, s, op, accuracy, bold, mono)


## AUTO 与水印不进烘焙：位置离两列很远，包进贴图会把整块撑到全屏，贴回来的填充反而更贵。
func _draw_hud_corners(canvas: Control, metrics: Dictionary) -> void:
	var s: float = metrics["s"]
	var margin: float = metrics["margin"]
	var center: Vector2 = metrics["center"]
	var mono := UITheme.mono_font()
	var op := clampf(float(hud_options.get("opacity", 100)) / 100.0, 0.3, 1.0)
	# AUTO 必须一直看得见：连击位置改成「角落」时，之前完全没有 AUTO 标记，
	# 玩家手动输入被自动演示吞掉还以为试玩坏了。
	if hud_auto:
		_draw_hud_text(canvas, "p_auto", mono, Vector2(center.x, margin + 12.0 * s), "AUTO",
			_hud_small(s), _hud_tint(UITheme.AMBER, op), 2)
	if bool(hud_options.get("show_watermark", false)):
		_draw_hud_text(canvas, "p_watermark", mono, Vector2(margin, size.y - margin), "试玩预览 / 非正式", _hud_small(s), _hud_tint(UITheme.MUTED, op))


## ── HUD 文字烘焙 ─────────────────────────────────────────────────
## 内容不变时整块贴图只有 1 个 draw call；变了当场画文字，下一帧起换贴图。
var _hud_bake_vp: SubViewport
var _hud_bake_canvas: Control
var _hud_blit: TextureRect
var _hud_blit_rect := Rect2()
var _hud_bake_rect := Rect2()
var _hud_live_rect := Rect2()
var _hud_live_key := ""
var _hud_bake_key := ""
var _hud_bake_cfg_key := ""
var _hud_seen_key := ""
var _hud_bake_ready := false


## 两列的包围盒（外扩一圈）：贴图要盖住全部文字，否则会被 SubViewport 裁掉。
func _hud_columns_rect(metrics: Dictionary) -> Rect2:
	var s: float = metrics["s"]
	var col_w: float = metrics["col_w"]
	var left_x: float = metrics["left_x"]
	var right_x: float = metrics["right_x"]
	var center_y: float = (metrics["center"] as Vector2).y
	var pad := 24.0 * s
	var track_h := _hud_track_height(s)
	var top := center_y - track_h * 0.5
	var bottom := center_y + track_h * 0.5
	var mono := UITheme.mono_font()
	var bold := UITheme.bold_font()
	# 右列：标签行 + 大字准度。TextLine 行高比字号大，按 1.45 倍留余量。
	var label_row := 24.0 * s
	var acc_size := int(round(38.0 * s))
	var score_top := center_y - _hud_score_height(s) * 0.5
	var score_bottom := score_top + label_row + float(acc_size) * 1.45
	var acc_text := "—" if hud_accuracy < 0.0 else "%.2f%%" % hud_accuracy
	var acc_w := bold.get_string_size(acc_text, HORIZONTAL_ALIGNMENT_LEFT, -1, acc_size).x
	var label_w := mono.get_string_size("ACCURACY", HORIZONTAL_ALIGNMENT_LEFT, -1, _hud_small(s)).x
	# 评级章右对齐在「ACCURACY + 10s + 章宽」，可能比列宽还长。
	var chip_w := mono.get_string_size(hud_rating, HORIZONTAL_ALIGNMENT_LEFT, -1,
		maxi(11, int(round(13.0 * s)))).x + 14.0 * s
	var right := right_x + maxf(maxf(col_w, acc_w), label_w + 10.0 * s + chip_w)
	var rect := Rect2(left_x - pad, minf(top, score_top) - pad,
		right - left_x + pad * 2.0, maxf(bottom, score_bottom) - minf(top, score_top) + pad * 2.0)
	rect.position = rect.position.floor()
	rect.size = rect.size.ceil()
	return rect


## 只把真正显示出来的字算进签名：进度/用时的选项关着时，它们的变化不该触发重烘。
func _hud_columns_key(metrics: Dictionary, chart: Chart, t: float, rect: Rect2) -> String:
	var parts := PackedStringArray([str(rect), "%.2f" % float(metrics["s"]),
		"%.1f" % float(metrics["col_w"]), hud_title, hud_difficulty, hud_rating,
		"—" if hud_accuracy < 0.0 else "%.2f%%" % hud_accuracy, str(hud_options)])
	if bool(hud_options.get("show_percent", false)):
		parts.append("%d" % roundi(clampf(t / maxf(1.0, chart.duration_beats()), 0.0, 1.0) * 100.0))
	if bool(hud_options.get("show_time", false)):
		parts.append("%s/%s" % [_hud_time(hud_ms), _hud_time(hud_total_ms)])
	return "|".join(parts)


## 每帧一次：内容连续两帧没变才烘（数值每帧都在跳的场合不白烘），烘完的下一帧才贴。
func _update_hud_bake() -> void:
	if _hud_live_key.is_empty() or not _hud_bake_scale_ok():
		return
	if _hud_bake_ready and _hud_bake_key == _hud_live_key:
		return
	var stable := _hud_live_key == _hud_seen_key
	_hud_seen_key = _hud_live_key
	if not stable:
		return
	if _hud_bake_cfg_key != _hud_live_key:
		_bake_hud_columns()
		_hud_bake_cfg_key = _hud_live_key
		return
	if _hud_bake_vp == null:
		return
	_hud_bake_key = _hud_live_key
	_hud_bake_rect = _hud_live_rect
	_hud_blit.texture = _hud_bake_vp.get_texture()
	_hud_blit.position = _hud_blit_rect.position
	_hud_blit.size = _hud_blit_rect.size
	_hud_blit.visible = true
	_hud_bake_ready = true
	_invalidate_layers(["hud_static"])


## 画布单位 / 设备像素。贴图只在这个比值为 1 时和直接画逐像素一致。
func _hud_bake_scale_ok() -> bool:
	var view := get_viewport()
	if view == null:
		return false
	var ov := float(view.size.x) / maxf(1.0, view.get_visible_rect().size.x)
	return absf(ov - 1.0) <= 0.01


## 按画布坐标 1:1 烘。
func _bake_hud_columns() -> void:
	if not _ensure_hud_bake():
		return
	var rect := _hud_live_rect
	var dev := Rect2i(rect.position, rect.size)
	_hud_bake_vp.size = dev.size
	_hud_bake_vp.msaa_2d = get_viewport().msaa_2d
	# 整块平移：文字坐标是画布单位，贴图里正好落在整数像素上，栅格相位和直接画一致。
	_hud_bake_vp.canvas_transform = Transform2D(Vector2(1, 0), Vector2(0, 1),
		-Vector2(dev.position))
	_hud_bake_canvas.queue_redraw()
	_hud_blit_rect = Rect2(Vector2(dev.position), Vector2(dev.size))
	_hud_bake_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_hud_bake_vp.render_target_update_mode = SubViewport.UPDATE_ONCE


## 透明 SubViewport 出来的是预乘 alpha，贴回来必须用预乘混合，否则半透明部分会变暗。
func _ensure_hud_bake() -> bool:
	var host: Control = _layer_nodes.get("hud_static")
	if host == null:
		return false
	if _hud_blit != null and is_instance_valid(_hud_blit) and _hud_blit.get_parent() == host:
		return true
	_hud_bake_vp = SubViewport.new()
	_hud_bake_vp.name = "HudBake"
	_hud_bake_vp.transparent_bg = true
	_hud_bake_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_hud_bake_vp)
	_hud_bake_canvas = Control.new()
	_hud_bake_canvas.set_script(load("res://charter/preview_overlay.gd"))
	_hud_bake_canvas.set("preview", self)
	_hud_bake_canvas.set("layer_name", "hud_bake")
	_hud_bake_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud_bake_vp.add_child(_hud_bake_canvas)
	# 全 rect 锚点会跟着 SubViewport 尺寸走，这里改成固定 rect：Control 的 rect 决定裁剪
	# 判定，太小的话整块画布命令会被当到视口外丢掉。
	_hud_bake_canvas.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_hud_bake_canvas.position = Vector2.ZERO
	_hud_bake_canvas.size = size
	_hud_blit = TextureRect.new()
	_hud_blit.name = "HudBlit"
	_hud_blit.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_hud_blit.stretch_mode = TextureRect.STRETCH_SCALE
	_hud_blit.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_hud_blit.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud_blit.visible = false
	var mat := CanvasItemMaterial.new()
	mat.blend_mode = CanvasItemMaterial.BLEND_MODE_PREMULT_ALPHA
	_hud_blit.material = mat
	host.add_child(_hud_blit)
	_hud_bake_ready = false
	return true


func _hud_hide_blit() -> void:
	if _hud_blit != null and is_instance_valid(_hud_blit):
		_hud_blit.visible = false
	_hud_bake_ready = false
	# 隐藏期间不再烘：否则 _update_hud_bake 会在 HUD 关掉后又把贴图贴回来。
	_hud_live_key = ""
	_hud_seen_key = ""
	_hud_bake_cfg_key = ""


## HUD 两侧列的几何只算一次：绘制和标签预排版共用，避免两套公式漂移。
func _hud_column_metrics() -> Dictionary:
	var bounds := size
	if bounds.x < 320.0 or bounds.y < 240.0:
		return {}
	var hs := clampf(bounds.y / 900.0, 0.8, 1.8)
	var s := hs * clampf(float(hud_options.get("scale", 100)) / 100.0, 0.5, 2.0)
	var margin := 14.0 * s
	var layout := _hud_layout()
	var center: Vector2 = layout["center"]
	# 舞台外圈刻度大约在判定环的 1.19×；HUD 再退到 1.2×，避免压到装饰环。
	var ring_r: float = float(layout["ring"]) * 1.2
	var gap := 20.0 * s
	var side := minf(center.x, bounds.x - center.x) - ring_r - margin - gap
	var col_w := clampf(side, 90.0 * s, 320.0 * s)
	return {
		"s": s, "center": center, "margin": margin, "col_w": col_w,
		"left_x": center.x - ring_r - gap - col_w,
		"right_x": center.x + ring_r + gap,
	}


## 首帧前在 READY 层后面把曲名和难度排版一次；缺字回退和 shaping 很贵。
func warm_hud_labels() -> void:
	var metrics := _hud_column_metrics()
	if metrics.is_empty():
		return
	var s: float = metrics["s"]
	var col_w: float = metrics["col_w"]
	if not hud_title.is_empty():
		_hud_fit_line(hud_title, UITheme.bold_font(), int(round(19.0 * s)), col_w,
			HORIZONTAL_ALIGNMENT_RIGHT)
	if bool(hud_options.get("show_difficulty", true)) and not hud_difficulty.is_empty():
		_hud_fit_line(hud_difficulty, UITheme.mono_font(), maxi(10, int(round(11.0 * s))),
			col_w - 14.0 * s)


## 左列总高：绘制与烘焙包围盒共用一份，免得两套公式漂移。
func _hud_track_height(s: float) -> float:
	var height := 0.0
	if bool(hud_options.get("show_title", true)):
		height += 15.0 * s
		if not hud_title.is_empty():
			height += 25.0 * s
	if bool(hud_options.get("show_difficulty", true)) and not hud_difficulty.is_empty():
		height += 27.0 * s
	if bool(hud_options.get("show_percent", false)):
		height += 15.0 * s
	if bool(hud_options.get("show_time", false)):
		height += 15.0 * s
	return height


## 左列：垂直居中，宽度随窗口收窄；长曲名截断成省略号。
func _draw_hud_track_column(canvas: Control, right_x: float, col_w: float, center_y: float, s: float, op: float, progress: float, bold: Font, mono: Font) -> void:
	var show_title := bool(hud_options.get("show_title", true))
	var show_diff := bool(hud_options.get("show_difficulty", true)) and not hud_difficulty.is_empty()
	var show_pct := bool(hud_options.get("show_percent", false))
	var show_time := bool(hud_options.get("show_time", false))
	var height := _hud_track_height(s)
	var y := center_y - height * 0.5
	if show_title:
		_draw_hud_text(canvas, "p_track", mono, Vector2(right_x, y), "TRACK", _hud_small(s), _hud_tint(UITheme.MUTED, 0.85 * op), 1)
		y += 15.0 * s
		if not hud_title.is_empty():
			var title_size := int(round(19.0 * s))
			var title_line := _hud_fit_line(hud_title, bold, title_size, col_w, HORIZONTAL_ALIGNMENT_RIGHT)
			title_line.draw(canvas.get_canvas_item(), Vector2(right_x - col_w, y), _hud_tint(UITheme.INK, op))
			y += 25.0 * s
	if show_diff:
		_draw_chip(canvas, Vector2(right_x, y), hud_difficulty, s, op, UITheme.CYAN, 1, col_w)
		y += 27.0 * s
	if show_pct:
		_draw_hud_text(canvas, "p_percent", mono, Vector2(right_x, y), "进度 %d%%" % roundi(progress * 100.0), _hud_small(s), _hud_tint(UITheme.MUTED, op), 1)
		y += 15.0 * s
	if show_time:
		_draw_hud_text(canvas, "p_time", mono, Vector2(right_x, y), "%s / %s" % [_hud_time(hud_ms), _hud_time(hud_total_ms)], _hud_small(s), _hud_tint(UITheme.MUTED, op), 1)


## 右列总高：绘制与烘焙包围盒共用一份（连击在角落时给 COMBO 留空）。
func _hud_score_height(s: float) -> float:
	# 标签行要容得下 22px 的评级章，否则章底会压到准度数字顶部。
	var height := 24.0 * s + float(int(round(38.0 * s)))
	if String(hud_options.get("combo_mode", "center")) == "corner":
		height += 8.0 * s + 50.0 * s
	return height


## 右列：准度是主体；评级章与 ACCURACY 同排右对齐，连击在下方。
func _draw_hud_score_column(canvas: Control, x: float, col_w: float, center_y: float, s: float, op: float, accuracy: float, bold: Font, mono: Font) -> void:
	var acc_text := "—" if accuracy < 0.0 else "%.2f%%" % accuracy
	var acc_size := int(round(38.0 * s))
	var label_row := 24.0 * s
	var height := _hud_score_height(s)
	var y := center_y - height * 0.5
	var small := _hud_small(s)
	var label_w := mono.get_string_size("ACCURACY", HORIZONTAL_ALIGNMENT_LEFT, -1, small).x
	var chip_w := mono.get_string_size(hud_rating, HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(11, int(round(13.0 * s)))).x + 14.0 * s
	_draw_hud_text(canvas, "p_acc_label", mono, Vector2(x, y), "ACCURACY", small, _hud_tint(UITheme.MUTED, 0.85 * op))
	# 评级章贴着 ACCURACY 标签，不甩到列的最右边。
	_draw_rank_chip(canvas, x + label_w + 10.0 * s + chip_w, y, hud_rating, s, op)
	y += label_row
	_draw_hud_text(canvas, "p_acc", bold, Vector2(x, y), acc_text, acc_size, _hud_tint(UITheme.INK, op))
	y += acc_size + 8.0 * s
	# Combo 已在音符层下面单独绘制；这里只保留占位高度，避免准度/评级压到连击。


## 环的横向像素半径（取进度带所在的那一圈）；侧栏据此贴住环的切线。
## HUD 左右列要贴着环，但相机带鼠标倾斜/视差，同一帧的投影会有几个 % 的漂移，
## 直接用当帧投影会让「曲名省略成几个字」跟着鼠标来回跳。
## 按「设计半径 + 视口尺寸」缓存一次布局：尺寸不变就不重算。
var _hud_layout_cache: Dictionary = {}


func _hud_layout() -> Dictionary:
	# 先把设计半径算定：否则首帧会先按兜底半径缓存一份，再用真实半径重排一次。
	_ensure_design_radius(get_chart())
	var key := "%d|%dx%d|%s" % [int(_max_design_radius), roundi(size.x), roundi(size.y), _last_view_key]
	if _hud_layout_cache.has(key):
		return _hud_layout_cache[key]
	var center := project_design(Vector2.ZERO)
	if not _valid_point(center):
		center = size * 0.5
	var ring := _hud_ring_radius(0.0)
	if ring <= 1.0:
		ring = minf(size.x, size.y) * 0.44
	var layout := {"center": center, "ring": ring}
	# 只留一份：换谱面 / 改窗口尺寸会生成新 key，旧的直接丢掉。
	_hud_layout_cache = {key: layout}
	return layout


func _hud_ring_radius(t: float) -> float:
	_ensure_design_radius(get_chart())
	if _max_design_radius > 0.0:
		var affine := _screen_affine()
		return _max_design_radius / PLAY_RING_SCALE * (affine[1] as Vector2).length()
	var center := project_design(Vector2.ZERO)
	var radius := 0.0
	for u in [0.0, 0.25, 0.5, 0.75]:
		var edge := project_u(u, t)
		if _valid_point(edge):
			radius = maxf(radius, center.distance_to(edge))
	return radius


## 过长文本统一用 TextLine 省略：全文 shaping 一次，宽度变化不再逐字重排。
var _hud_fit_lines: Dictionary = {}


func _hud_fit_line(text: String, font: Font, font_size: int, max_width: float,
		align: int = HORIZONTAL_ALIGNMENT_LEFT) -> TextLine:
	var key := "%s|%d|%d" % [text, font_size, align]
	var line: TextLine = _hud_fit_lines.get(key)
	if line == null:
		line = TextLine.new()
		line.add_string(text, font, font_size)
		_hud_fit_lines[key] = line
	line.width = maxf(1.0, max_width)
	line.alignment = align
	line.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return line


func _hud_small(s: float) -> int:
	return maxi(9, int(round(10.0 * s)))


## 环量表：底轨 + 8px 进度带 + 亮点；准度 2px 在外侧。
func _draw_ring_gauge(target: Control, progress: float, accuracy: float, s: float, op: float) -> void:
	if _max_design_radius <= 0.0:
		return
	# 进度带 + 准度弧 + 头部圆点：四条 AA 弧和两个圆合成一次提交
	# （每条 AA 折线在引擎里是 3 个 draw，原来这一层光这里就 14 个）。
	var canvas := _draw_sink("ring_gauge", target)
	var affine := _screen_affine()
	var band_r := _max_design_radius / PLAY_RING_SCALE * 1.012
	_hud_arc(canvas, affine, 0.0, 360.0, band_r, _hud_tint(Color(1, 1, 1, 0.10), op), 8.0 * s)
	_hud_arc(canvas, affine, 90.0, 90.0 - 360.0 * progress, band_r, _hud_tint(Color(1, 1, 1, 0.78), op), 8.0 * s)
	var head := 90.0 - 360.0 * progress
	var hp := _affine_point(Vector2(cos(deg_to_rad(head)), sin(deg_to_rad(head))) * band_r, affine)
	canvas.draw_circle(hp, 9.0 * s, _hud_tint(Color(1, 1, 1, 0.16), op))
	canvas.draw_circle(hp, 4.0 * s, _hud_tint(Color(1, 1, 1, 0.95), op))
	var acc_r := _hud_accuracy_radius(affine, band_r, s)
	var cyan := Color(UITheme.CYAN.r, UITheme.CYAN.g, UITheme.CYAN.b)
	# 准度底轨常驻：准度不满 100% 时那一段空缺才不会看着像弧断了一节；
	# 开局还没有任何判定时，这一圈淡青就是占位。
	_hud_arc(canvas, affine, 0.0, 360.0, acc_r, _hud_tint(Color(cyan.r, cyan.g, cyan.b, 0.24), op), 2.0 * s)
	if accuracy >= 0.0:
		var acc_ratio := clampf(accuracy / 100.0, 0.0, 1.0)
		_hud_arc(canvas, affine, 90.0, 90.0 + 360.0 * acc_ratio, acc_r,
			_hud_tint(Color(cyan.r, cyan.g, cyan.b, 0.55), op), 2.0 * s)
	canvas.flush()


## 准度弧半径：保持外圈 1.045R，但压到窗口内；环太大放不下时贴到白带内缘。
func _hud_accuracy_radius(affine: Array, band_r: float, s: float) -> float:
	var want := _max_design_radius / PLAY_RING_SCALE * 1.045
	# 设计空间的圆投影成屏幕椭圆：用包围盒换算「每单位半径占多少像素」。
	var ux := sqrt(affine[1].x * affine[1].x + affine[2].x * affine[2].x)
	var uy := sqrt(affine[1].y * affine[1].y + affine[2].y * affine[2].y)
	if ux <= 0.0001 or uy <= 0.0001:
		return want
	var center: Vector2 = affine[0]
	var margin := 3.0
	var fit := minf(minf((center.x - margin) / ux, (size.x - center.x - margin) / ux),
		minf((center.y - margin) / uy, (size.y - center.y - margin) / uy))
	if fit >= want:
		return want
	var px_per_unit := maxf(0.001, minf(ux, uy))
	var gap := (4.0 * s + 2.0) / px_per_unit
	if fit >= band_r + gap:
		return fit
	# 外圈连白带外沿都放不下：退到白带内缘，至少整圈可见。
	return minf(fit, band_r - gap)


## 难度胶囊：细边框 + 半透明底，比裸文字更像街机标签。
func _draw_chip(canvas: Control, pos: Vector2, text: String, s: float, op: float, color: Color,
		align: int = 0, max_w: float = 0.0) -> void:
	var font := UITheme.mono_font()
	var size := maxi(10, int(round(11.0 * s)))
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x + 14.0 * s
	if max_w > 0.0:
		w = minf(w, max_w)
	var h := 19.0 * s
	var at := pos
	if align == 1:
		at.x -= w
	canvas.draw_rect(Rect2(at.x, at.y, w, h), _hud_tint(color, 0.14 * op))
	canvas.draw_rect(Rect2(at.x, at.y, w, h), _hud_tint(color, 0.55 * op), false, 1.0)
	var text_pos := at + Vector2(7.0 * s, 2.0 * s)
	if max_w > 0.0:
		_hud_fit_line(text, font, size, maxf(1.0, w - 14.0 * s)).draw(
			canvas.get_canvas_item(), text_pos, _hud_tint(UITheme.INK, op))
	else:
		_draw_hud_text(canvas, "p_chip", font, text_pos, text, size, _hud_tint(UITheme.INK, op))


func _draw_rank_chip(canvas: Control, right_x: float, top_y: float, rank: String, s: float, op: float) -> void:
	var color := _rank_color(rank)
	var font := UITheme.mono_font()
	var size := maxi(11, int(round(13.0 * s)))
	var w := font.get_string_size(rank, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x + 14.0 * s
	var h := 22.0 * s
	canvas.draw_rect(Rect2(right_x - w, top_y, w, h), _hud_tint(color, 0.16 * op))
	canvas.draw_rect(Rect2(right_x - w, top_y, w, h), _hud_tint(color, 0.75 * op), false, 1.0)
	_draw_hud_text(canvas, "p_rank", font, Vector2(right_x - w * 0.5, top_y + 4.0 * s), rank, size, _hud_tint(color, op), 2)


## 连击：≥2 才出现；命中轻微放大，断连变红、下沉、淡出。
func _draw_combo(canvas: Control, font: Font, anchor: Vector2, s: float, base_px: float, align: int, op: float) -> void:
	var now := int(_anim_ms())
	if hud_combo > _hud_combo_prev:
		_hud_combo_pop_at = now
	elif hud_combo < _hud_combo_prev and _hud_combo_prev >= 2:
		_hud_combo_break_at = now
		_hud_combo_broken = _hud_combo_prev
	_hud_combo_prev = hud_combo
	var break_age := float(now - _hud_combo_break_at) / 1000.0
	var flashing := break_age < 0.45
	if hud_combo < 2 and not flashing:
		return
	var pop_age := float(now - _hud_combo_pop_at) / 1000.0
	var pop := 1.0 + 0.08 * maxf(0.0, 1.0 - pop_age / 0.12)
	var color := _hud_tint(UITheme.INK, op)
	var sink := 0.0
	if flashing:
		color = Color(UITheme.CORAL.r, UITheme.CORAL.g, UITheme.CORAL.b, (1.0 - break_age / 0.45) * op)
		pop = 1.04
		sink = 8.0 * s * clampf(break_age / 0.45, 0.0, 1.0)
	var shown := _hud_combo_broken if flashing else hud_combo
	var number_size := int(round(base_px * pop))
	var number_top := anchor.y - number_size * 0.52 + sink
	var label_size := maxi(10, int(round(11.0 * s)))
	var key := "p_combo" if align == 2 else "p_combo_corner"
	_draw_hud_text(canvas, key + "_label", font, Vector2(anchor.x, number_top - label_size - 5.0 * s), "COMBO", label_size, _hud_tint(UITheme.MUTED, 0.9 * op), align)
	_draw_hud_text(canvas, key, font, Vector2(anchor.x, number_top), str(shown), number_size, color, align)


func _hud_tint(color: Color, alpha: float) -> Color:
	return Color(color.r, color.g, color.b, color.a * alpha)


func _hud_time(ms: float) -> String:
	var total := int(maxf(0.0, ms) / 1000.0)
	return "%d:%02d" % [total / 60, total % 60]


## HUD 文字：缓存 TextLine（CJK 每帧排版很贵），align 0=左 1=右 2=中。
func _draw_hud_text(canvas: Control, key: String, font: Font, pos: Vector2, text: String, font_size: int, color: Color, align: int = 0) -> void:
	var entry: Dictionary = _hud_text.get(key, {})
	if entry.is_empty() or String(entry["text"]) != text or int(entry["size"]) != font_size:
		var line := TextLine.new()
		line.add_string(text, font, font_size)
		entry = {"text": text, "size": font_size, "line": line, "width": line.get_size().x}
		_hud_text[key] = entry
	var at := pos
	var width := float(entry["width"])
	if align == 1:
		at.x -= width
	elif align == 2:
		at.x -= width * 0.5
	(entry["line"] as TextLine).draw(canvas.get_canvas_item(), at, color)


## 环外仪表弧：按屏幕弧长取点，画满 360° 也不会堆出几千个点。
func _hud_arc(canvas, affine: Array, from_deg: float, to_deg: float, radius: float, color: Color, width: float) -> void:
	var span := deg_to_rad(absf(to_deg - from_deg))
	if span < 0.01:
		return
	var scale := (affine[1] as Vector2).length()
	var steps := clampi(int(span * radius * scale / 8.0), 6, 96)
	# 逐点调用 _affine_point / deg_to_rad 在 GDScript 里比三角本身还贵：
	# 这里把仿射轴预先乘进半径，循环里只做两次乘加。
	var center: Vector2 = affine[0]
	var x_axis: Vector2 = affine[1] * radius
	var y_axis: Vector2 = affine[2] * radius
	var start := deg_to_rad(from_deg)
	var step := (deg_to_rad(to_deg) - start) / float(steps)
	var points := PackedVector2Array()
	points.resize(steps + 1)
	for i in steps + 1:
		var a := start + step * float(i)
		points[i] = center + x_axis * cos(a) + y_axis * sin(a)
	canvas.draw_polyline(points, color, width, true)


func _rank_color(rank: String) -> Color:
	return UITheme.rank_color(rank)


func _tier_color(tier: String) -> Color:
	match tier:
		"CRITICAL":
			return UITheme.ACCENT
		"PERFECT":
			return UITheme.GOLD
		"GREAT":
			return UITheme.CYAN
		"GOOD":
			return UITheme.MINT
		"BAD":
			return UITheme.AMBER
	return UITheme.CORAL


func _draw_debug(canvas: Control, chart: Chart, t: float) -> void:
	var rect := Rect2(10, 10, 238, 98)
	canvas.draw_rect(rect, Color(0, 0, 0, 0.58))
	canvas.draw_rect(rect, Color(UITheme.CYAN.r, UITheme.CYAN.g, UITheme.CYAN.b, 0.35), false, 1.0)
	var mono := UITheme.mono_font()
	canvas.draw_string(mono, Vector2(18, 28), "u %.2f°  |  beat %.2f" % [cursor_u * 360.0, t], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, UITheme.INK)
	canvas.draw_string(mono, Vector2(18, 44), "time %.0f ms  |  %s" % [chart.timing.beat_to_chart_ms(t), "有效" if cursor_valid else "无位置"], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, UITheme.MUTED)
	canvas.draw_string(mono, Vector2(18, 60), "shape %s  |  zoom %.2f" % [chart.default_shape_id, float(current_view().get("zoom", 1.0))], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, UITheme.MUTED)
	canvas.draw_string(mono, Vector2(18, 76), "branch 0  |  fall %.0f ms ×%.2f  |  %d fps" % [_pre_read_ms(chart, t), flow_scale, Engine.get_frames_per_second()], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, UITheme.MUTED)
	var vp := get_viewport()
	var calls := 0
	if vp != null:
		calls = int(vp.get_render_info(Viewport.RENDER_INFO_TYPE_CANVAS, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME))
	canvas.draw_string(mono, Vector2(18, 92), "canvas draw calls %d  |  %s" % [calls,
		RenderingServer.get_video_adapter_name()], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, UITheme.MUTED)
	for i in 12:
		var u := float(i) / 12.0
		var p := project_u(u, t)
		if _valid_point(p):
			canvas.draw_string(mono, p + Vector2(4, -4), "%d°" % (i * 30), HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(1, 1, 1, 0.42))


func _draw_arrowhead(canvas: DrawSink, point: Vector2, direction: Vector2, color: Color) -> void:
	var dir := direction.normalized()
	if dir.length_squared() < 0.1:
		return
	var normal := Vector2(-dir.y, dir.x)
	var points := PackedVector2Array([
		point + dir * 7.0,
		point - dir * 5.0 + normal * 5.0,
		point - dir * 5.0 - normal * 5.0,
	])
	canvas.draw_colored_polygon(points, color)


## 方向箭头按「固定弧长间隔」排布：所有 Path 共用同一个间距；
## 折得很厉害的轨迹（锯齿 / 来回折返）弧长很长但占的面积很小，
## 再按屏幕距离去一次重，避免同一片区域堆一堆箭头。
static func chevron_fractions(points: PackedVector2Array, spacing: float, min_gap: float, offset: float = 0.0, full_total: float = 0.0) -> Array[float]:
	var fractions: Array[float] = []
	for sample in _chevron_samples(points, spacing, min_gap, offset, full_total):
		fractions.append(sample.fraction)
	return fractions


## offset / full_total 是这一段在整条轨迹上的绝对弧长起点和全长：
## 擦除时箭头和履带纹按整条轨迹的固定弧长排布，只随擦除消失，不再按剩余段重新均分。
static func _chevron_samples(points: PackedVector2Array, spacing: float, min_gap: float, offset: float = 0.0, full_total: float = 0.0) -> Array[PathChevron]:
	# 采样点只受 runs/间距影响，缓存未命中时才走到这里；纯几何搬进原生层。
	var native := NativeDraw.chevrons(points, spacing, min_gap, offset, full_total)
	if native.is_empty():
		return _chevron_samples_gdscript(points, spacing, min_gap, offset, full_total)
	var samples: Array[PathChevron] = []
	var native_points: PackedVector2Array = native["points"]
	var directions: PackedVector2Array = native["directions"]
	var fractions: PackedFloat64Array = native["fractions"]
	for i in native_points.size():
		var sample := PathChevron.new()
		sample.point = native_points[i]
		sample.direction = directions[i]
		sample.fraction = fractions[i]
		samples.append(sample)
	return samples


static func _chevron_samples_gdscript(points: PackedVector2Array, spacing: float, min_gap: float, offset: float = 0.0, full_total: float = 0.0) -> Array[PathChevron]:
	var samples: Array[PathChevron] = []
	if points.size() < 2 or spacing <= 0.1:
		return samples
	var lengths := PackedFloat64Array()
	var total := 0.0
	for i in points.size() - 1:
		var span := points[i].distance_to(points[i + 1])
		lengths.append(span)
		total += span
	if total < 0.5:
		return samples
	var full := full_total if full_total > 0.0 else offset + total
	# 性能上限：整条轨迹最多 48 只，超出时统一拉大间距；擦除不会改变这个网格。
	var step := maxf(spacing, full / 48.0)
	var placed := PackedVector2Array()
	var edge: int = 0
	var cursor: float = 0.0
	var k := int(ceil((offset - step * 0.5) / step))
	while true:
		var absolute := (float(k) + 0.5) * step
		var target := absolute - offset
		k += 1
		if target > total:
			break
		if target < 0.0:
			continue
		# Targets advance in arc-length order, so each edge is visited once.
		while edge < lengths.size() - 1 and cursor + lengths[edge] < target:
			cursor += lengths[edge]
			edge += 1
		var q: float = 0.0 if lengths[edge] <= 0.0001 else (target - cursor) / lengths[edge]
		var spot: Vector2 = points[edge].lerp(points[edge + 1], q)
		var crowded := false
		for previous in placed:
			if previous.distance_to(spot) < min_gap:
				crowded = true
				break
		if crowded:
			continue
		placed.append(spot)
		var sample := PathChevron.new()
		sample.fraction = clampf(absolute / full, 0.0, 1.0)
		# Ignore tiny edges when choosing a direction, including duplicate points.
		var tangent_edge: int = edge
		var tangent_start: float = cursor
		while tangent_edge < lengths.size() and lengths[tangent_edge] <= 0.01:
			tangent_start += lengths[tangent_edge]
			tangent_edge += 1
		if tangent_edge < lengths.size():
			var weight: float = (target - tangent_start) / lengths[tangent_edge]
			sample.point = points[tangent_edge].lerp(points[tangent_edge + 1], weight)
			sample.direction = points[tangent_edge + 1] - points[tangent_edge]
		else:
			sample.point = points[-1]
			sample.direction = points[-1] - points[-2]
		samples.append(sample)
	return samples


## 履带纹：沿轨迹按固定弧长盖一串暗色 V 纹，读方向、也把实心带区分成“一节一节”。
func _draw_tread_marks(stroke: PathStroke, run: int, piece: PackedVector2Array, width: float,
		color: Color, offset: float = 0.0, full_total: float = 0.0) -> void:
	if piece.size() < 2 or width < 3.0:
		return
	var spacing := maxf(10.0, width * 0.75)
	var size := width * 0.42
	while stroke.treads.size() <= run:
		stroke.treads.append({})
	var entry: Dictionary = stroke.treads[run]
	var samples: Array[PathChevron]
	if not entry.is_empty() and float(entry["spacing"]) == spacing and float(entry["offset"]) == offset \
			and float(entry["total"]) == full_total and float(entry.get("size", -1.0)) == size:
		samples = entry["samples"]
	else:
		samples = _chevron_samples(piece, spacing, spacing * 0.8, offset, full_total)
		entry = {"spacing": spacing, "offset": offset, "total": full_total, "size": size,
			"samples": samples, "quads": _chevron_quad_points(samples, size)}
		stroke.treads[run] = entry
	var quads: PackedVector2Array = entry.get("quads", PackedVector2Array())
	if quads.is_empty() and not samples.is_empty():
		quads = _chevron_quad_points(samples, size)
		entry["quads"] = quads
	_chevron_points.append_array(quads)
	_chevron_add_span(_chevron_points.size() / 4 - quads.size() / 4, quads.size() / 4, color)


## 箭头/履带纹先收集成旋转好的四边形，最后整批一次三角数组提交。
## 原来每只都要 draw_set_transform + draw_texture_rect，长轨迹能到上百次状态切换。
func _queue_chevron(point: Vector2, direction: Vector2, color: Color, size: float) -> void:
	var dir := direction.normalized()
	if dir.length_squared() < 0.1:
		return
	var half := maxf(1.0, size)
	var along := dir * half
	var across := Vector2(-dir.y, dir.x) * half
	_chevron_points.append(point - along - across)
	_chevron_points.append(point + along - across)
	_chevron_points.append(point + along + across)
	_chevron_points.append(point - along + across)
	_chevron_add_span(_chevron_points.size() / 4 - 1, 1, color)


func _chevron_add_span(start: int, count: int, color: Color) -> void:
	if count <= 0:
		return
	if not _chevron_groups.is_empty():
		var last := _chevron_groups.size() - 1
		var span: Vector2i = _chevron_groups[last]
		if span.y == start and _chevron_tints[last] == color:
			span.y += count
			_chevron_groups[last] = span
			return
	_chevron_groups.append(Vector2i(start, start + count))
	_chevron_tints.append(color)


func _flush_chevrons(canvas: DrawSink) -> void:
	if _chevron_points.is_empty():
		return
	var counts := PackedInt32Array()
	counts.resize(_chevron_groups.size())
	for gi in _chevron_groups.size():
		var span: Vector2i = _chevron_groups[gi]
		counts[gi] = span.y - span.x
	if not canvas.quads_spans(_chevron_points, counts, _chevron_tints, "chevron"):
		var colors := NoteBand.quad_colors(_chevron_groups, _chevron_tints,
			_chevron_points.size() / 4)
		if not canvas.quads(_chevron_points, colors, "chevron"):
			canvas.flush()
			NoteBand.draw_quads_flat_groups(canvas.direct(), _chevron_points, _chevron_groups,
				_chevron_tints, NoteSkin.chevron())
	# 重新分配而不是 clear()：Packed 数组和批次里的那份共享缓冲，clear() 会把
	# 还没提交的几何清空（flush 在 _draw 末尾）。
	_chevron_points = PackedVector2Array()
	_chevron_tints.clear()
	_chevron_groups.clear()


func _draw_star(canvas: Control, point: Vector2, radius: float, color: Color) -> void:
	_blit_texture(canvas, NoteSkin.star_outline(radius), point, color)


func _draw_ring(canvas: Control, point: Vector2, radius: float, color: Color) -> void:
	canvas.draw_arc(point, radius, 0.0, TAU, 28, color, 2.0, false)
	canvas.draw_circle(point, 1.8, color)


func _draw_hexagon(canvas: Control, point: Vector2, radius: float, color: Color) -> void:
	_blit_texture(canvas, NoteSkin.hex_fill(radius), point, color)
	_blit_texture(canvas, NoteSkin.hex_shell(radius, UITheme.BG, Color(1, 1, 1, 0.9)), point, Color.WHITE)


func _arc_points(angle: float, width: float, beat: float, steps: int) -> PackedVector2Array:
	var points := PackedVector2Array()
	var safe_width := clampf(width, 0.1, 360.0)
	var count := maxi(steps, 4)
	for i in count + 1:
		var a := angle - safe_width * 0.5 + safe_width * float(i) / float(count)
		var p := project_u(fposmod(a, 360.0) / 360.0, beat)
		if _valid_point(p):
			points.append(p)
	return points


func _draw_diamond(canvas: DrawSink, point: Vector2, radius: float, color: Color) -> void:
	if not _valid_point(point):
		return
	var points := PackedVector2Array([
		point + Vector2(0, -radius),
		point + Vector2(radius, 0),
		point + Vector2(0, radius),
		point + Vector2(-radius, 0),
	])
	points.append(points[0])
	canvas.draw_polyline(points, Color(0, 0, 0, 0.66), 5.0, false)
	canvas.draw_polyline(points, Color(1, 1, 1, 0.94), 3.0, false)
	canvas.draw_colored_polygon(PackedVector2Array([points[0], points[1], points[2], points[3]]), Color(color, 0.32))
	canvas.draw_polyline(points, color, 1.7, false)
	canvas.draw_circle(point, maxf(2.0, radius * 0.26), Color(0, 0, 0, 0.68))
	canvas.draw_circle(point, maxf(1.2, radius * 0.14), Color(1, 1, 1, 0.92))


## 金键：环上一段白描边金键（圆头 + 金色核心）。所有 Bell 都在判定环上。
## 长度走 Note.bell_width()，和 Tap 到环时的 31° 同级；不再是一条长 45° 的金板。
func _draw_bell(canvas: DrawSink, chart: Chart, note: Note, t: float) -> void:
	# 和 Tap / Anchor 同一条胶囊：白壳 + 彩色核心 + 小圆头，中心换成菱形。
	var q := _note_visual_radius(note, t)
	var alpha := chart.group_alpha(note.group_id) / 255.0
	var tint: Color = note.resolved_color(chart, UITheme.KEY_YELLOW)
	var center := _draw_length_band(canvas, chart, note.angle, note.bell_width(), q, t, tint, alpha)
	if _valid_point(center):
		_draw_anchor_diamond(canvas, center, 9.0 * _note_scale(), tint, alpha)
	# 扫键串的铃判定放宽到 75px，就把这个范围画出来：看到多大 = 能打多大。
	if bool(path_judgement_states.get(note.id, {}).get("sweep_chain", false)):
		var halo := _bell_ring_point(chart, note.angle, t, q)
		if halo.is_finite():
			canvas.draw_arc(halo, BELL_CHAIN_TOLERANCE * _note_scale(), 0.0, TAU, 64,
				Color(tint.r, tint.g, tint.b, 0.2 * alpha), 1.6, true)


func _bell_ring_point(chart: Chart, angle_deg: float, beat: float, scale: float) -> Vector2:
	var data := _boundary_point(chart, fposmod(angle_deg, 360.0) / 360.0, beat)
	if bool(data.get("gap", false)):
		return Vector2(INF, INF)
	return project_design((data.point as Vector2) * clampf(scale, 0.0, 4.0))


func _ring_radius_px(beat: float) -> float:
	var center := project_design(Vector2.ZERO)
	var ring := 0.0
	for u in [0.0, 0.25, 0.5, 0.75]:
		var edge := project_u(u, beat)
		if _valid_point(edge):
			ring = maxf(ring, center.distance_to(edge))
	return ring


## 金色弧带的屏幕折线（radius_scale 用于从圆心长出来的接近动画）。
func bell_band_points(note: Note, beat: float, radius_scale: float = 1.0,
		with_gaps: bool = false) -> Array[Vector2]:
	var chart := get_chart()
	var points: Array[Vector2] = []
	if chart == null:
		return points
	var width := note.bell_width()
	var steps := clampi(int(width / 4.0), 10, 96)
	var radius := clampf(radius_scale, 0.0, 1.0)
	for i in steps + 1:
		var angle := note.angle - width * 0.5 + width * float(i) / float(steps)
		var data := _boundary_point(chart, fposmod(angle, 360.0) / 360.0, beat)
		if bool(data.get("gap", false)):
			if with_gaps and points.size() > 0 and points[-1].is_finite():
				points.append(Vector2.INF)
			continue
		var p := project_design((data.point as Vector2) * radius)
		if _valid_point(p):
			points.append(p)
	return points


## 在场判定：贴住画出来的位置算（Bell 到达前从圆心飞向环）；提前站在判定环上也算。
func bell_contains(note: Note, beat: float, point: Vector2, tolerance := BELL_RADIAL_TOLERANCE) -> bool:
	var live := bell_live_band(note, beat, true)
	if live.size() >= 2 and JudgeMath.trace_distance(point, live) <= tolerance:
		return true
	var ring := bell_band_points(note, beat, 1.0, true)
	return ring.size() >= 2 and JudgeMath.trace_distance(point, ring) <= tolerance


## 扫过判定：这一帧光标走过的线段碰到金键带（或判定环）就算在场。
## 快速扫过时采样点可能整帧跨过金键，只看点会漏判整条路线上的铃。
func bell_swept_contains(note: Note, beat: float, from: Vector2, to: Vector2, tolerance := BELL_RADIAL_TOLERANCE) -> bool:
	if from.distance_to(to) < 0.5:
		return bell_contains(note, beat, to, tolerance)
	if _segment_near_band(bell_live_band(note, beat, true), from, to, tolerance):
		return true
	return _segment_near_band(bell_band_points(note, beat, 1.0, true), from, to, tolerance)


func _segment_near_band(band: Array[Vector2], from: Vector2, to: Vector2, tolerance := BELL_RADIAL_TOLERANCE) -> bool:
	for i in band.size() - 1:
		var a := band[i]
		var b := band[i + 1]
		if not a.is_finite() or not b.is_finite():
			continue
		var pair := Geometry2D.get_closest_points_between_segments(a, b, from, to)
		if pair.size() >= 2 and pair[0].distance_to(pair[1]) <= tolerance:
			return true
	return false


## 金键的屏幕形态：外圈取弧带中点，圆心取圆心金点。
func bell_screen(note: Note, beat: float) -> Dictionary:
	var points := bell_live_band(note, beat)
	if points.size() < 2:
		return {}
	return {"center": points[points.size() / 2], "radius": BELL_BAND_HALF}


## 和 _draw_bell 同一套飞入几何：特效跟着可见位置走（含过线外移）。
func bell_live_band(note: Note, beat: float, with_gaps: bool = false) -> Array[Vector2]:
	var chart := get_chart()
	var empty: Array[Vector2] = []
	if chart == null:
		return empty
	return bell_band_points(note, beat, _note_visual_radius(note, beat), with_gaps)



## 判定用：判定时刻（beat）环上条带的屏幕折线，宽度为角度 width。
func note_band_points(angle_deg: float, width_deg: float, beat: float, scale: float = 1.0,
		with_gaps: bool = false) -> PackedVector2Array:
	var chart := get_chart()
	var points := PackedVector2Array()
	if chart == null:
		return points
	var width := maxf(0.0, width_deg)
	if width <= 0.05:
		var data := _boundary_point(chart, fposmod(angle_deg, 360.0) / 360.0, beat)
		if not bool(data.get("gap", false)):
			var p := project_design((data.point as Vector2) * scale)
			if _valid_point(p):
				points.append(p)
		return points
	var steps := clampi(int(width / 3.0), 6, 48)
	for i in steps + 1:
		var a := angle_deg - width * 0.5 + width * float(i) / float(steps)
		var data := _boundary_point(chart, fposmod(a, 360.0) / 360.0, beat)
		if bool(data.get("gap", false)):
			if with_gaps and points.size() > 0 and points[-1].is_finite():
				points.append(Vector2.INF)
			continue
		var p := project_design((data.point as Vector2) * scale)
		if _valid_point(p):
			points.append(p)
	return points


## 音符此刻画在屏幕上的条带（含飞入和过线半径），和绘制走同一套几何。
func note_live_band(note: Note, beat: float, pad: float = 0.0, with_gaps: bool = false) -> PackedVector2Array:
	var chart := get_chart()
	if chart == null:
		return PackedVector2Array()
	return note_band_points(note.angle, note.arc_width() + pad, beat, _note_visual_radius(note, beat), with_gaps)


## 判定用条带：缺口处插 INF，trace_distance 不会把缺口两边连成一条假弦。
func note_judge_band(note: Note, beat: float, pad: float = 0.0) -> PackedVector2Array:
	return note_live_band(note, beat, pad, true)



## 鼠标在环平面上的角度（度），用于密集流的扇区判定。
func screen_angle_deg(screen: Vector2) -> float:
	var design := _screen_to_ring_plane(screen)
	if not design.is_finite() or design.x > 1.0e9:
		return NAN
	return fposmod(rad_to_deg(atan2(design.y, design.x)), 360.0)


## 音符头部此刻的视觉屏幕位置（和绘制一样从环心飞入，含过线外移）。
func note_head_screen(note: Note, beat: float) -> Vector2:
	var chart := get_chart()
	if chart == null:
		return Vector2(INF, INF)
	if note.type == "path":
		# 手绘/导入的轨迹头未必在判定环上，判定点跟画面上的星头走。
		return _path_screen_point(chart, note, 0.0, beat, false)
	var data := _boundary_point(chart, fposmod(note.angle, 360.0) / 360.0, beat)
	if bool(data.get("gap", false)):
		return Vector2(INF, INF)
	return project_design((data.point as Vector2) * _note_visual_radius(note, beat))


## Path 头在环上的落点弧（宽度 = note.width 度）。
## 判定按整段弧给点，不能只认弧中点：红弧两端到中点的距离远超容差，
## 玩家点在“看起来就是目标”的弧上却吃 MISS。
func path_head_arc(note: Note, beat: float, pad: float = 0.0) -> PackedVector2Array:
	return note_band_points(note.path_head_angle(), note.width + pad, beat, 1.0)


## 音符图形自身的屏幕半径（位置判定容差用）。
func note_graphic_radius(kind: String) -> float:
	var ns := _note_scale() * float(_skin()["scale"])
	if kind == "anchor":
		return 16.0 * ns
	return 9.0 * ns


## 以“毫秒预读”为准的取音符窗口（拍号，返回 Vector2(from, to)）。
## 变 BPM 时同一个预读在拍号上会变宽/变窄，按拍号取窗口会让音符提前进/提前出；
## 这里先把 t±pre_ms 换成拍号，窗口在时间上永远是同一个长度。
func _beat_window(chart: Chart, t: float, back: float, ahead: float) -> Vector2:
	var pre_ms := _pre_read_ms(chart, t) * _max_group_speed_ratio(chart)
	var t_ms := chart.timing.beat_to_chart_ms(t)
	return Vector2(
		chart.timing.chart_ms_to_beat(t_ms - pre_ms) - back,
		chart.timing.chart_ms_to_beat(t_ms + pre_ms) + ahead)


func _notes_around(chart: Chart, t: float, back: float, ahead: float, out: Array[Note]) -> void:
	var window := _beat_window(chart, t, back, ahead)
	_notes_in_range(chart, window.x, window.y, out)


## 把 [from_beat, to_beat] 里的音符按拍升序填进 out（调用方复用同一个数组）。
## out 只保证到下一次取窗口为止，别跨帧留着。
func _notes_in_range(chart: Chart, from_beat: float, to_beat: float, out: Array[Note]) -> void:
	var slice := _notes_slice(chart, from_beat, to_beat)
	out.clear()
	for i in range(slice.x, slice.y):
		out.append(_sorted_notes_cache[i])


## [from_beat, to_beat] 在 _sorted_notes_cache 里的下标区间 [lo, hi)。
## 反向遍历这个区间就是旧的「按拍降序」，_draw_notes/_draw_holds 不再每帧 sort_custom。
func _notes_slice(chart: Chart, from_beat: float, to_beat: float) -> Vector2i:
	_ensure_sorted_notes(chart)
	var cache := _sorted_notes_cache
	return Vector2i(_beat_index(cache, from_beat, false), _beat_index(cache, to_beat, true))


## 排序缓存里第一颗边界下标：after=false 取 beat >= value，after=true 取 beat > value。
func _beat_index(cache: Array[Note], value: float, after: bool) -> int:
	var low := 0
	var high := cache.size()
	while low < high:
		var mid := (low + high) / 2
		if cache[mid].beat < value or (after and cache[mid].beat == value):
			low = mid + 1
		else:
			high = mid
	return low


## live 拖动：只把 changed 里的几颗从旧位置摘下，按新拍插回去（O(k·N) 的数组搬移，
## 但 k 是手指数）。返回 false 表示缓存还不存在，交给 _ensure_sorted_notes 全量建。
func _apply_live_moved_notes(moved: Array) -> bool:
	var chart := get_chart()
	if chart == null or _sorted_notes_chart != chart \
			or _sorted_notes_cache.size() != chart.notes.size():
		return false
	var cache := _sorted_notes_cache
	var changed: Array[Note] = []
	for note in moved:
		if not note is Note:
			continue
		if cache.find(note) < 0:
			return false
		changed.append(note)
	for note in changed:
		var at := cache.find(note)
		cache.remove_at(at)
		_sorted_notes_beats.remove_at(at)
	for note in changed:
		var at := _beat_index(cache, note.beat, true)
		cache.insert(at, note)
		_sorted_notes_beats.insert(at, note.beat)
	return true


## 保证 _sorted_notes_cache 与谱面一致。
## 全表重排在 1 万音符上要 20ms+；拖动只改几颗音符的拍号，所以拖动期间只修补这几颗
## （画布拖动在 _on_chart_live_changed 里按 moved 列表修补，未报告改动音符的 live
## 变更在这里线性扫一遍），松手提交后再一次性重建。
func _ensure_sorted_notes(chart: Chart) -> void:
	var stamp := chart._note_stamp()
	if _sorted_notes_chart == chart and _sorted_notes_stamp == stamp:
		return
	if _sorted_notes_chart == chart and _app != null and _app.note_drag_active \
			and _sorted_notes_cache.size() == chart.notes.size() and _repair_sorted_notes():
		_sorted_notes_stamp = stamp
		return
	_sorted_notes_chart = chart
	_sorted_notes_stamp = stamp
	_sorted_notes_cache = chart.sorted_notes().duplicate()
	_sorted_notes_beats.resize(_sorted_notes_cache.size())
	for i in _sorted_notes_cache.size():
		_sorted_notes_beats[i] = _sorted_notes_cache[i].beat


## 位移模式下的缓存修补：缓存里没有挪过位置的音符顺序仍然有效，只把拍号变了的
## 那几颗摘出来按新拍号插回去。返回 false 表示缓存已不可信，调用方全量重建。
func _repair_sorted_notes() -> bool:
	var cache := _sorted_notes_cache
	var moved: Array[Note] = []
	for i in cache.size():
		if cache[i].beat != _sorted_notes_beats[i]:
			moved.append(cache[i])
	if moved.is_empty():
		return true
	for note in moved:
		var at := cache.find(note)
		if at < 0:
			return false
		cache.remove_at(at)
		_sorted_notes_beats.remove_at(at)
	for note in moved:
		var at := _beat_index(cache, note.beat, true)
		cache.insert(at, note)
		_sorted_notes_beats.insert(at, note.beat)
	return true


func _note_scale() -> float:
	# 以 330px 设计半径为 1.0；编辑器小预览和试玩大环保持相同相对大小。
	var base := _avg_radius_cache
	if base < 40.0:
		base = 300.0
	return clampf(base / 330.0, 0.55, 1.7)


func _valid_point(point: Vector2) -> bool:
	return is_finite(point.x) and is_finite(point.y) and point.x < 1.0e9 and point.y < 1.0e9


## 演出指令叠加层：判定线 / 文本 / 滤镜。
## 滤镜不做真正的 shader 后处理，只叠加可读的画面提示 + 右上角活动清单，让作者看见"此刻生效了什么"。
func _draw_alpha_commands(canvas: Control, chart: Chart, t: float) -> void:
	if chart == null or chart.commands.is_empty():
		return
	var area := canvas.get_rect()
	var chips: Array[String] = []
	for command in chart.commands_in(AlphaCommand.CATEGORY_FILTER):
		if not command.enabled:
			continue
		if t < command.beat - 0.0001 or t > command.end_beat() + 0.0001:
			continue
		# 滤镜在起手段包络为 0 也要显示，否则刚好停在起始拍会以为没生效。
		chips.append("%s %.0f%%" % [command.label(), command.envelope_at(t) * 100.0])
	for command in chart.commands_in(AlphaCommand.CATEGORY_TEXT):
		if not command.enabled:
			continue
		if t < command.beat - 0.0001 or t > command.end_beat() + 0.0001:
			continue
		var env := command.envelope_at(t)
		if env <= 0.01:
			continue
		_draw_text_command(canvas, area, command, env)
	if chips.is_empty():
		return
	var font := UITheme.bold_font()
	var y := area.position.y + 20.0
	for i in mini(chips.size(), 6):
		canvas.draw_string(font, Vector2(area.end.x - 8.0, y), chips[i], HORIZONTAL_ALIGNMENT_RIGHT, 220.0, 11,
			Color(1, 1, 1, 0.55))
		y += 14.0


func _draw_text_command(canvas: Control, area: Rect2, command: AlphaCommand, env: float) -> void:
	# JUDGETEXT 没有 content：它的 alpha 只该作用在判定文字上，预览层不画。
	var content := command.text_value("content", "")
	if content.is_empty():
		return
	var alpha := clampf(command.number("alpha", 1.0), 0.0, 1.0) * env
	if alpha <= 0.01:
		return
	var font_size := int(clampf(command.number("size", 48.0), 10.0, 200.0))
	var center := _text_center(command)
	var color := command.color_value("color", Color.WHITE)
	canvas.draw_string(UITheme.bold_font(), Vector2(center.x - area.size.x * 0.5, center.y), content,
		HORIZONTAL_ALIGNMENT_CENTER, area.size.x, font_size, Color(color.r, color.g, color.b, alpha))


## 选中滤镜时在预览里画出环平面扇区，改参数能立刻看到边界。
func _draw_selected_command_guides(canvas: Control, chart: Chart, t: float) -> void:
	var command := selected_command
	if command == null or chart == null or not chart.commands.has(command):
		return
	if command.category() != AlphaCommand.CATEGORY_FILTER or not command.flag("region_on", false):
		return
	var radius := _ring_radius_at(chart, t)
	var inner := clampf(command.number("region_inner", 0.0), 0.0, 2.0) * radius
	var outer := clampf(command.number("region_outer", 1.0), 0.0, 2.0) * radius
	if outer <= 0.5:
		return
	var start := deg_to_rad(command.number("region_angle", 0.0))
	var span := deg_to_rad(clampf(command.number("region_span", 360.0), 0.0, 360.0))
	var affine := _screen_affine()
	var center: Vector2 = affine[0]
	if not _valid_point(center):
		return
	var color := Color(UITheme.VIOLET.r, UITheme.VIOLET.g, UITheme.VIOLET.b, 0.95 if command.enabled else 0.4)
	var steps := maxi(8, int(72.0 * maxf(0.04, span / TAU)))
	var outer_points := _region_arc(affine, outer, start, span, steps)
	var inner_points := _region_arc(affine, inner, start, span, steps) if inner > 0.5 else PackedVector2Array()
	if span > TAU - 0.01:
		canvas.draw_polyline(outer_points, color, 2.0, true)
		if inner_points.size() > 1:
			canvas.draw_polyline(inner_points, color, 1.8, true)
		return
	var fill := PackedVector2Array()
	for point in outer_points:
		fill.append(point)
	if inner_points.size() > 1:
		for i in range(inner_points.size() - 1, -1, -1):
			fill.append(inner_points[i])
	else:
		fill.append(center)
	if fill.size() > 2:
		canvas.draw_colored_polygon(fill, Color(color.r, color.g, color.b, 0.09))
	canvas.draw_polyline(outer_points, color, 2.0, true)
	if inner_points.size() > 1:
		canvas.draw_polyline(inner_points, color, 1.8, true)
	var a0 := start
	var a1 := start + span
	var p0_inner := _affine_point(Vector2(cos(a0), sin(a0)) * inner, affine)
	var p0_outer := _affine_point(Vector2(cos(a0), sin(a0)) * outer, affine)
	var p1_inner := _affine_point(Vector2(cos(a1), sin(a1)) * inner, affine)
	var p1_outer := _affine_point(Vector2(cos(a1), sin(a1)) * outer, affine)
	canvas.draw_line(p0_inner, p0_outer, color, 1.8, true)
	canvas.draw_line(p1_inner, p1_outer, color, 1.8, true)


func _region_arc(affine: Array, radius: float, start: float, span: float, steps: int) -> PackedVector2Array:
	var points := PackedVector2Array()
	for i in steps + 1:
		var angle := start + span * float(i) / float(steps)
		points.append(_affine_point(Vector2(cos(angle), sin(angle)) * radius, affine))
	return points


func _text_center(command: AlphaCommand) -> Vector2:
	var area := get_rect()
	var offset := Vector2(clampf(command.number("x", 0.0), -1.0, 1.0),
		clampf(command.number("y", 0.0), -1.0, 1.0))
	return area.get_center() + Vector2(offset.x * area.size.x * 0.5, offset.y * area.size.y * 0.5)


func _text_rect(command: AlphaCommand) -> Rect2:
	var content := command.text_value("content", "")
	if content.is_empty():
		return Rect2()
	var center := _text_center(command)
	var font_size := int(clampf(command.number("size", 48.0), 10.0, 200.0))
	var font := UITheme.bold_font()
	var text_size := font.get_string_size(content, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var height := font.get_height(font_size)
	return Rect2(center.x - text_size.x * 0.5, center.y - height * 0.5,
		text_size.x, height).grow(8.0)


func _text_command_at(pos: Vector2) -> AlphaCommand:
	var chart := get_chart()
	if chart == null:
		return null
	var t := get_time_beat()
	var found: AlphaCommand = null
	for command in chart.commands_in(AlphaCommand.CATEGORY_TEXT):
		if not command.enabled:
			continue
		if command.text_value("content", "").is_empty():
			continue
		if t < command.beat - 0.0001 or t > command.end_beat() + 0.0001:
			continue
		if command.envelope_at(t) <= 0.01:
			continue
		if _text_rect(command).has_point(pos):
			found = command
	return found


func _drag_text(pos: Vector2) -> void:
	var area := get_rect()
	var center := pos - _text_drag_offset
	var nx := clampf((center.x - area.get_center().x) / maxf(1.0, area.size.x * 0.5), -1.0, 1.0)
	var ny := clampf((center.y - area.get_center().y) / maxf(1.0, area.size.y * 0.5), -1.0, 1.0)
	_text_drag.params["x"] = nx
	_text_drag.params["y"] = ny
	if _app != null:
		_app.touch_chart()
	_redraw_all()


func _invalidate_note_static() -> void:
	_note_static_cache.clear()
	_note_static_chart = null
	_note_static_version = -1


## 同一帧里所有音符共享 t 的毫秒换算；timing/version 变了就重算。
func _chart_ms_at(chart: Chart, beat: float) -> float:
	if _chart_ms_chart == chart and _chart_ms_version == chart.version \
			and _chart_ms_beat == beat:
		return _chart_ms_value
	var ms: float = chart.timing.beat_to_chart_ms(beat)
	_chart_ms_chart = chart
	_chart_ms_version = chart.version
	_chart_ms_beat = beat
	_chart_ms_value = ms
	return ms


func _note_static(chart: Chart, note: Note) -> NoteStaticState:
	var fall_ms := chart.note_fall_ms()
	if _note_static_chart != chart or _note_static_version != chart.version \
			or _note_static_flow != flow_scale or _note_static_fall != fall_ms \
			or _note_static_fine != note_detail_fine:
		_note_static_cache.clear()
		_note_static_chart = chart
		_note_static_version = chart.version
		_note_static_flow = flow_scale
		_note_static_fall = fall_ms
		_note_static_fine = note_detail_fine
	var state: NoteStaticState = _note_static_cache.get(note)
	if state != null:
		return state
	state = NoteStaticState.new()
	state.snap_beat = note.beat
	state.snap_end_beat = note.end_beat
	state.snap_group = note.group_id
	state.snap_type = note.type
	state.snap_hs = note.hs
	state.snap_width = note.width
	state.snap_size_ratio = note.size_ratio
	state.snap_sized = note.sized
	state.snap_angle = note.angle
	state.snap_color = note.color
	state.snap_custom = note.has_custom_color
	state.snap_custom_color = note.custom_color
	var pre_ms := _pre_read_ms(chart, note.beat)
	var travel_ms := _group_travel_ms(chart, note.beat, note.group_id, pre_ms)
	var target_ms: float = chart.timing.beat_to_chart_ms(note.beat)
	state.target_ms = target_ms
	state.span_ms = maxf(0.001, maxf(0.0, travel_ms))
	state.start_ms = target_ms - state.span_ms
	state.speed = note.speed_scale()
	state.spawn_beat = chart.timing.chart_ms_to_beat(target_ms - maxf(0.0, travel_ms))
	var fall_travel := _group_travel_ms(chart, note.beat, note.group_id, minf(pre_ms, 500.0))
	state.fall_beat = chart.timing.chart_ms_to_beat(target_ms - maxf(0.0, fall_travel))
	state.bpm = chart.timing.bpm_at(note.beat)
	state.end_bpm = chart.timing.bpm_at(note.end_beat)
	match note.type:
		"tap":
			state.kind = 0
			state.width = note.arc_width()
			state.angle = note.angle
			state.tint = UITheme.PINK
		"anchor":
			state.kind = 1
			state.width = note.anchor_width()
			state.angle = note.angle
			state.tint = note.resolved_color(chart, UITheme.VIOLET)
		"bell":
			state.kind = 2
			state.angle = note.angle
			state.width = note.bell_width()
			state.tint = note.resolved_color(chart, UITheme.KEY_YELLOW)
		"hold":
			state.kind = -1
			state.tint = note.resolved_color(chart, UITheme.HOLD)
		_:
			state.kind = -1
	if state.kind >= 0:
		state.steps = clampi(int(state.width / (4.0 if note_detail_fine else 6.0)), 16, 96)
	_note_static_cache[note] = state
	return state


func _hold_static(chart: Chart, note: Note) -> NoteStaticState:
	var state := _note_static(chart, note)
	if not state.hold_ready:
		state.hold_ready = true
		state.hold_width = maxf(4.0, note.arc_width())
		state.hold_half = state.hold_width * 0.5
		state.hold_steps = clampi(int(state.hold_width / 3.0), 8, 48)
		state.hold_duration = maxf(0.001, note.duration())
		state.hold_read = maxf(0.001, note.beat - state.spawn_beat)
		state.end_fade = end_fade_beats(state.bpm)
	return state


## 音符下落进度：HS 越大越早冲到判定环，只影响该音符自身。
func _note_progress_state(note: Note, state: NoteStaticState, current_ms: float) -> float:
	var progress := clampf((current_ms - state.start_ms) / state.span_ms, 0.0, 1.0)
	if absf(state.speed - 1.0) > 0.001:
		progress = clampf(progress * state.speed, 0.0, 1.0)
	return progress


func _note_progress(chart: Chart, note: Note, t: float) -> float:
	var state := _note_static(chart, note)
	# 直接改 Note（测试/脚本）不走 version：这里核对字段快照，命中不了就重建。
	if state.snap_beat != note.beat or state.snap_end_beat != note.end_beat \
			or state.snap_group != note.group_id or state.snap_type != note.type \
			or state.snap_hs != note.hs or state.snap_width != note.width \
			or state.snap_size_ratio != note.size_ratio or state.snap_sized != note.sized \
			or state.snap_angle != note.angle \
			or state.snap_color != note.color or state.snap_custom != note.has_custom_color \
			or state.snap_custom_color != note.custom_color:
		_note_static_cache.erase(note)
		state = _note_static(chart, note)
	return _note_progress_state(note, state, _chart_ms_at(chart, t))


## 音符视觉半径倍率：出生半径（spawn）+ 落点弹跳（bounce）。返回可 > 1，表示越过判定环外侧。
func _note_radius_scale(note: Note, progress: float) -> float:
	var q := lerpf(Note.SPAWN_LENGTH_RATIO, 1.0, progress)
	if note.spawn > 0.001:
		q = maxf(q, lerpf(note.spawn, 1.0, progress))
	if note.bounce > 0.001:
		q = maxf(0.0, q * note.bounce_radius(progress))
	return q


## 音符当前半径：出生 1/6 → 判定拍 1（含 spawn / bounce）。
func _note_visual_radius_state(note: Note, state: NoteStaticState, current_ms: float) -> float:
	return maxf(0.0, _note_radius_scale(note, _note_progress_state(note, state, current_ms)))


func _note_visual_radius(note: Note, beat: float) -> float:
	var chart := get_chart()
	if chart == null:
		return 0.0
	return maxf(0.0, _note_radius_scale(note, _note_progress(chart, note, beat)))


## 滤镜后处理：整块预览画面走一次屏幕采样 shader。
## 指令名与默认值照搬 MajdataPlay 的滤镜目录，效果是同一语义的近似实现（不是移植它的 shader）。
const FILTER_SHADER := """shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float brightness = 0.0;
uniform float contrast = 1.0;
uniform float saturation = 1.0;
uniform float hue_shift = 0.0;
uniform float vignette = 0.0;
uniform float zoom = 1.0;
uniform float pixelate = 0.0;
uniform float glitch = 0.0;
uniform float invert = 0.0;
uniform float posterize = 0.0;
uniform float split = 0.0;
uniform float ripple = 0.0;
uniform float radial = 0.0;
uniform float gaussian = 0.0;
uniform float shatter = 0.0;
uniform float tvnoise = 0.0;
uniform float strips = 0.0;
uniform float strip_bands = 8.0;
uniform float trail = 0.0;
uniform float trail_reset = 1.0;
uniform sampler2D trail_tex : filter_linear;
uniform float kaleido = 0.0;
uniform float kaleido_segments = 6.0;
uniform float rotate = 0.0;
uniform float bloom = 0.0;
uniform vec2 move = vec2(0.0);
uniform float shake = 0.0;
uniform float shake_freq = 12.0;
uniform vec4 tint = vec4(1.0);
uniform float tint_amount = 0.0;
uniform vec4 flash = vec4(1.0, 1.0, 1.0, 0.0);
uniform vec4 fade = vec4(0.0, 0.0, 0.0, 0.0);
uniform float mask_on = 0.0;
uniform vec2 mask_center = vec2(0.5);
uniform vec2 mask_axis_x = vec2(1.0, 0.0);
uniform vec2 mask_axis_y = vec2(0.0, 1.0);
uniform float mask_angle_start = 0.0;
uniform float mask_angle_span = 6.2831853;
uniform float mask_inner = 0.0;
uniform float mask_outer = 1.0;
uniform float mask_feather = 0.1;
uniform float mask_ring_radius = 1.0;

vec3 rgb2hsv(vec3 c) {
	vec4 k = vec4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
	vec4 p = mix(vec4(c.bg, k.wz), vec4(c.gb, k.xy), step(c.b, c.g));
	vec4 q = mix(vec4(p.xyw, c.r), vec4(c.r, p.yzx), step(p.x, c.r));
	float d = q.x - min(q.w, q.y);
	float e = 1.0e-10;
	return vec3(abs(q.z + (q.w - q.y) / (6.0 * d + e)), d / (q.x + e), q.x);
}

vec3 hsv2rgb(vec3 c) {
	vec4 k = vec4(1.0, 2.0 / 3.0, 1.0 / 3.0, 3.0);
	vec3 p = abs(fract(c.xxx + k.xyz) * 6.0 - k.www);
	return c.z * mix(k.xxx, clamp(p - k.xxx, 0.0, 1.0), c.y);
}

void fragment() {
	vec2 uv = SCREEN_UV - move;
	vec2 center = vec2(0.5);
	vec2 offset = uv - center;
	float tremor = sin(TIME * shake_freq) * 0.006 * shake;
	uv += vec2(tremor, cos(TIME * shake_freq * 1.7) * 0.006 * shake);

	vec2 warped = center + (uv - center) / max(zoom, 0.05);
	float cs = cos(rotate);
	float sn = sin(rotate);
	warped = center + mat2(vec2(cs, -sn), vec2(sn, cs)) * (warped - center);

	if (kaleido > 0.001) {
		vec2 d = warped - center;
		float radius = length(d);
		float angle = atan(d.y, d.x);
		float segment = 6.2831853 / max(kaleido_segments, 2.0);
		angle = abs(mod(angle, segment) - segment * 0.5);
		warped = center + vec2(cos(angle), sin(angle)) * radius;
	}

	float wave = sin(length(warped - center) * 46.0 - TIME * 7.0) * 0.012 * ripple;
	warped += normalize(warped - center + vec2(0.0001)) * wave;

	if (glitch > 0.001) {
		float band = floor(warped.y * 42.0);
		float noise = fract(sin(band * 12.9898 + floor(TIME * 14.0) * 7.233) * 43758.5453);
		warped.x += (noise - 0.5) * 0.12 * glitch * step(0.55, noise);
	}

	if (strips > 0.001) {
		float band = floor(warped.y * max(strip_bands, 2.0));
		warped.x += (mod(band, 2.0) * 2.0 - 1.0) * 0.05 * strips;
	}

	if (shatter > 0.001) {
		vec2 d = warped - center;
		float a = atan(d.y, d.x);
		float cracks = pow(abs(sin(a * 7.0 + sin(a * 19.0) * 1.3)), 8.0);
		warped += normalize(d + vec2(0.00001)) * cracks * 0.028 * shatter;
		warped += d * 0.005 * shatter;
	}

	if (pixelate > 0.001) {
		float cells = mix(640.0, 36.0, clamp(pixelate, 0.0, 1.0));
		warped = floor(warped * cells) / cells;
	}

	vec3 col = texture(screen_tex, warped).rgb;
	if (split > 0.001) {
		float shift = 0.004 * clamp(split, 0.0, 1.0);
		col.r = texture(screen_tex, warped + vec2(shift, 0.0)).r;
		col.g = texture(screen_tex, warped).g;
		col.b = texture(screen_tex, warped - vec2(shift, 0.0)).b;
	}
	if (radial > 0.001) {
		vec3 acc = vec3(0.0);
		for (int i = 0; i < 6; i++) {
			float scale = 1.0 - float(i) * 0.032 * clamp(radial, 0.0, 1.0);
			acc += texture(screen_tex, center + (warped - center) * scale).rgb;
		}
		col = mix(col, acc / 6.0, clamp(radial, 0.0, 1.0));
	}
	if (gaussian > 0.001) {
		float r = 0.005 * clamp(gaussian, 0.0, 1.0);
		vec3 acc = col * 4.0;
		acc += texture(screen_tex, warped + vec2(r, 0.0)).rgb;
		acc += texture(screen_tex, warped - vec2(r, 0.0)).rgb;
		acc += texture(screen_tex, warped + vec2(0.0, r)).rgb;
		acc += texture(screen_tex, warped - vec2(0.0, r)).rgb;
		acc += texture(screen_tex, warped + vec2(r, r) * 0.7).rgb;
		acc += texture(screen_tex, warped - vec2(r, r) * 0.7).rgb;
		acc += texture(screen_tex, warped + vec2(r, -r) * 0.7).rgb;
		acc += texture(screen_tex, warped - vec2(r, -r) * 0.7).rgb;
		col = mix(col, acc / 12.0, clamp(gaussian, 0.0, 1.0));
	}
	if (bloom > 0.001) {
		float amount = clamp(bloom, 0.0, 4.0);
		vec3 glow = col;
		for (int i = 1; i <= 3; i++) {
			float spread = 0.0035 * float(i) * amount;
			float weight = 0.4 / float(i);
			glow += texture(screen_tex, warped + vec2(spread, 0.0)).rgb * weight;
			glow += texture(screen_tex, warped - vec2(spread, 0.0)).rgb * weight;
			glow += texture(screen_tex, warped + vec2(0.0, spread)).rgb * weight;
			glow += texture(screen_tex, warped - vec2(0.0, spread)).rgb * weight;
		}
		col = mix(col, glow / (1.0 + 1.6 * amount), clamp(amount, 0.0, 1.0));
	}

	col = (col - 0.5) * contrast + 0.5;
	col += brightness;

	vec3 hsv = rgb2hsv(clamp(col, 0.0, 1.0));
	hsv.x = fract(hsv.x + hue_shift / 6.2831853);
	hsv.y = clamp(hsv.y * saturation, 0.0, 1.0);
	col = hsv2rgb(hsv);

	if (posterize > 0.5) {
		float steps = max(posterize, 2.0);
		col = floor(col * steps) / steps;
	}

	col = mix(col, vec3(1.0) - col, clamp(invert, 0.0, 1.0));
	col = mix(col, tint.rgb, clamp(tint_amount * tint.a, 0.0, 1.0));

	float curve = smoothstep(0.95, 0.26, length(offset) * 1.45);
	col *= mix(1.0, curve, clamp(vignette, 0.0, 1.0));

	col = mix(col, flash.rgb, clamp(flash.a, 0.0, 1.0));
	col = mix(col, fade.rgb, clamp(fade.a, 0.0, 1.0));

	if (tvnoise > 0.001) {
		float n = fract(sin(dot(SCREEN_UV * vec2(1920.0, 1080.0) + TIME * 60.0, vec2(12.9898, 78.233))) * 43758.5453);
		float scan = 0.5 + 0.5 * sin(SCREEN_UV.y * 900.0);
		col += (n - 0.5) * 0.35 * tvnoise + (scan - 0.5) * 0.06 * tvnoise;
	}

	if (trail > 0.001) {
		float decay = mix(0.82, 0.96, clamp(trail, 0.0, 1.0));
		vec3 hist = trail_reset > 0.5 ? col : texture(trail_tex, SCREEN_UV).rgb;
		col = max(col, hist * decay);
	}

	float mask = 1.0;
	if (mask_on > 0.5) {
		vec2 local = inverse(mat2(mask_axis_x, mask_axis_y)) * (UV - mask_center);
		float radius = length(local) / max(mask_ring_radius, 0.0001);
		float feather = max(mask_feather, 0.0001);
		float inner = mask_inner <= 0.0001 ? 1.0
			: smoothstep(mask_inner - feather, mask_inner + feather, radius);
		float outer = 1.0 - smoothstep(mask_outer - feather, mask_outer + feather, radius);
		float angle = atan(local.y, local.x);
		float span = clamp(mask_angle_span, 0.0, 6.2831853);
		float delta = mod(angle - mask_angle_start + 12.5663706, 6.2831853);
		float angle_feather = max(mask_feather * 1.5, 0.002);
		float sector = span >= 6.2831852 ? 1.0
			: 1.0 - smoothstep(span - angle_feather, span + angle_feather, delta);
		mask = inner * outer * sector;
	}
	vec3 original = texture(screen_tex, SCREEN_UV).rgb;
	col = mix(original, col, mask);

	COLOR = vec4(clamp(col, 0.0, 1.0), 1.0);
}
"""


func _build_filter_layer() -> void:
	if _filter_layer != null:
		return
	var shader := Shader.new()
	shader.code = FILTER_SHADER
	var material := ShaderMaterial.new()
	material.shader = shader
	_filter_layer = ColorRect.new()
	_filter_layer.name = "FilterLayer"
	_filter_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_filter_layer.color = Color.WHITE
	_filter_layer.material = material
	# 先可见几帧做预热（编译 shader、建好管线），之后由 _update_filter_visibility()
	# 按当前拍点有没有滤镜来决定显隐；没有滤镜时这层整层隐藏。
	_filter_layer.visible = true
	add_child(_filter_layer)
	_filter_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_trail_viewport = SubViewport.new()
	_trail_viewport.name = "TrailHistory"
	_trail_viewport.transparent_bg = false
	_trail_viewport.disable_3d = true
	_trail_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_trail_viewport.size = Vector2i(maxi(1, int(size.x)), maxi(1, int(size.y)))
	add_child(_trail_viewport)
	_trail_rect = TextureRect.new()
	_trail_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_trail_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_trail_rect.texture = get_viewport().get_texture() if is_inside_tree() else null
	_trail_rect.size = Vector2(_trail_viewport.size)
	_trail_viewport.add_child(_trail_rect)
	material.set_shader_parameter("trail_tex", _trail_viewport.get_texture())


## 把预览区域映射到根视口的纹理坐标；窗口缩放或面板移动后重新同步。
func _sync_trail_viewport() -> void:
	if _trail_viewport == null:
		return
	var viewport := get_viewport()
	if viewport == null:
		return
	var visible := viewport.get_visible_rect().size
	if visible.x < 1.0 or visible.y < 1.0:
		return
	if _trail_rect != null and _trail_rect.texture == null:
		_trail_rect.texture = viewport.get_texture()
	var target := Vector2i(maxi(1, int(visible.x)), maxi(1, int(visible.y)))
	if _trail_viewport.size != target:
		_trail_viewport.size = target
	if _trail_rect != null:
		_trail_rect.size = Vector2(target)


## 只为带滤镜的试玩在准备层底下再预热几帧，把 shader 首次编译的卡顿吃掉。
func warm_up_filters() -> void:
	if _filter_layer == null or not _filter_layer.is_inside_tree():
		return
	if DisplayServer.get_name() == "headless" or not RenderingServer.render_loop_enabled:
		return
	_filter_warmup_left = maxi(_filter_warmup_left, FILTER_WARMUP_FRAMES)
	_set_filter_visible(true)


## 把当前拍点上所有启用中的滤镜指令合成为一组 shader 参数。
func _filter_state(chart: Chart, t: float) -> Dictionary:
	if chart != null and chart == _filter_cache_chart and is_equal_approx(t, _filter_cache_t) \
			and chart.version == _filter_cache_version and not _filter_cache_state.is_empty():
		return _filter_cache_state
	var state := _build_filter_state(chart, t)
	_filter_cache_chart = chart
	_filter_cache_t = t
	_filter_cache_version = chart.version if chart != null else -1
	_filter_cache_state = state
	return state


func _filter_commands(chart: Chart) -> Array[AlphaCommand]:
	if chart != _filter_commands_chart or chart.version != _filter_commands_version:
		_filter_commands_chart = chart
		_filter_commands_version = chart.version
		_filter_commands_cache = chart.commands_in(AlphaCommand.CATEGORY_FILTER)
		var max_extent := 0.0
		for command in _filter_commands_cache:
			var extent := 0.5 if command.duration <= 0.0001 else maxf(0.0, command.duration)
			if extent > max_extent:
				max_extent = extent
		_filter_commands_max_extent = max_extent
	return _filter_commands_cache


func _build_filter_state(chart: Chart, t: float) -> Dictionary:
	var state := {
		"brightness": 0.0, "contrast": 1.0, "saturation": 1.0, "hue_shift": 0.0,
		"vignette": 0.0, "zoom": 1.0, "pixelate": 0.0, "glitch": 0.0, "invert": 0.0,
		"posterize": 0.0, "split": 0.0, "ripple": 0.0, "radial": 0.0, "kaleido": 0.0,
		"kaleido_segments": 6.0, "gaussian": 0.0, "shatter": 0.0, "tvnoise": 0.0,
		"strips": 0.0, "strip_bands": 8.0, "trail": 0.0,
		"rotate": 0.0, "bloom": 0.0, "move": Vector2.ZERO, "shake": 0.0, "shake_freq": 12.0,
		"tint": Color(1, 1, 1, 1), "tint_amount": 0.0,
		"flash": Color(1, 1, 1, 0), "fade": Color(0, 0, 0, 0),
	}
	if chart == null:
		return {"uniforms": state, "active": false, "region": {}}
	var commands := _filter_commands(chart)
	var lo := 0
	var hi := commands.size()
	var lower := t - _filter_commands_max_extent - 0.0001
	while lo < hi:
		var mid := (lo + hi) >> 1
		if commands[mid].beat < lower:
			lo = mid + 1
		else:
			hi = mid
	var active := false
	var last_filter: AlphaCommand = null
	var index := lo
	var count := commands.size()
	while index < count:
		var command := commands[index]
		if command.beat > t + 0.0001:
			break
		index += 1
		if not command.enabled:
			continue
		if command.duration <= 0.0001:
			if t > command.beat + 0.5001:
				continue
		elif t > command.end_beat() + 0.0001:
			continue
		var env := command.envelope_at(t)
		var in_window := t >= command.beat - 0.0001 and t <= command.end_beat() + 0.0001
		if env <= 0.001:
			if not in_window:
				continue
			# 停在指令起始拍时包络正好是 0，给一个可见的预览底噪，免得以为指令没生效。
			env = 0.35
		active = true
		if last_filter == null or command.beat > last_filter.beat \
				or (is_equal_approx(command.beat, last_filter.beat) and command.id > last_filter.id):
			last_filter = command
		var strength := clampf(command.number("strength", 0.8), 0.0, 4.0) * env
		match command.name:
			"FLASH":
				state["flash"] = _stronger_color(state["flash"], Color(1, 1, 1, clampf(strength, 0.0, 1.0)))
			"FADE":
				state["fade"] = _stronger_color(state["fade"], Color(0, 0, 0, clampf(strength, 0.0, 1.0)))
			"BRIGHTNESS":
				state["brightness"] = float(state["brightness"]) + command.number("value", 0.5) * env * 0.6
			"SATURATION":
				state["saturation"] = maxf(float(state["saturation"]) * maxf(1.0 + command.number("value", 0.5) * env, 0.0), 0.0)
			"CONTRAST":
				state["contrast"] = maxf(float(state["contrast"]) * maxf(1.0 + (command.number("value", 1.2) - 1.0) * env, 0.1), 0.1)
			"HUE":
				state["hue_shift"] = float(state["hue_shift"]) + deg_to_rad(command.number("value", 45.0)) * env
			"ZOOM":
				state["zoom"] = maxf(float(state["zoom"]) * maxf(lerpf(1.0, command.number("value", 1.5), env), 0.05), 0.05)
			"VIGNETTE":
				state["vignette"] = maxf(float(state["vignette"]), clampf(strength, 0.0, 1.0))
			"ROTATE":
				state["rotate"] = float(state["rotate"]) + deg_to_rad(command.number("value", 10.0)) * env
			"KALEIDOSCOPE":
				# on=false 表示在这段时长里从满强度过渡回关闭，而不是永久保持。
				var fade_out := 1.0 - command.progress_at(t) if not command.flag("on", true) else 1.0
				state["kaleido"] = maxf(float(state["kaleido"]), env * fade_out)
				state["kaleido_segments"] = clampf(command.number("segments", 6.0), 2.0, 16.0)
			"BLOOM":
				state["bloom"] = maxf(float(state["bloom"]), clampf(strength, 0.0, 4.0))
			"INVERT":
				state["invert"] = maxf(float(state["invert"]), clampf(strength, 0.0, 1.0))
			"POSTERIZE":
				state["posterize"] = maxf(float(state["posterize"]), maxf(command.number("levels", 6.0) * env, 2.0))
			"PIXELATE":
				state["pixelate"] = maxf(float(state["pixelate"]), clampf(command.number("size", 8.0) / 32.0, 0.05, 1.0) * env)
			"GLITCH":
				state["glitch"] = maxf(float(state["glitch"]), clampf(strength, 0.0, 1.0))
			"SPLIT":
				state["split"] = maxf(float(state["split"]), clampf(command.number("offset", 0.1) / 0.1, 0.0, 1.0) * env)
			"RIPPLE":
				state["ripple"] = maxf(float(state["ripple"]), clampf(strength, 0.0, 1.0))
			"RADIALBLUR", "LENSDISTORT":
				state["radial"] = maxf(float(state["radial"]), clampf(strength, 0.0, 1.0))
			"GAUSSIAN":
				state["gaussian"] = maxf(float(state["gaussian"]), clampf(strength, 0.0, 1.0))
			"SHATTER":
				state["shatter"] = maxf(float(state["shatter"]), clampf(strength, 0.0, 1.0))
			"TVNOISE":
				state["tvnoise"] = maxf(float(state["tvnoise"]), clampf(strength, 0.0, 1.0))
			"STRIPS":
				state["strips"] = maxf(float(state["strips"]), clampf(strength, 0.0, 1.0))
				state["strip_bands"] = clampf(command.number("bands", 8.0), 2.0, 24.0)
			"TRAIL":
				state["trail"] = maxf(float(state["trail"]), clampf(strength, 0.0, 1.0))
			"TINT":
				state["tint"] = command.color_value("color", Color(1, 0.4, 0.8))
				state["tint_amount"] = maxf(float(state["tint_amount"]), clampf(strength, 0.0, 1.0))
			"NEON":
				state["tint"] = command.color_value("color", Color(0.25, 0.9, 1.0))
				state["tint_amount"] = maxf(float(state["tint_amount"]), 0.55 * env)
				state["bloom"] = maxf(float(state["bloom"]), env)
				state["saturation"] = maxf(float(state["saturation"]), 1.25)
			"RAINBOW":
				var spin := fmod(Time.get_ticks_msec() / 1000.0 * 2.0, TAU)
				state["hue_shift"] = float(state["hue_shift"]) + spin * clampf(strength, 0.0, 1.0)
			"SHAKE":
				state["shake"] = maxf(float(state["shake"]), clampf(command.number("strength", 0.5), 0.0, 1.0))
				state["shake_freq"] = command.number("frequency", 12.0)
			"MOVE":
				state["move"] = Vector2(command.number("x", 0.0), command.number("y", 0.0)) * env * 0.25
			_:
				pass
	var region := {}
	if last_filter != null:
		region = {
			"on": last_filter.flag("region_on", false),
			"angle": last_filter.number("region_angle", 0.0),
			"span": last_filter.number("region_span", 360.0),
			"inner": last_filter.number("region_inner", 0.0),
			"outer": last_filter.number("region_outer", 1.0),
			"feather": last_filter.number("region_feather", 0.1),
		}
	return {"uniforms": state, "active": active, "region": region}


func _stronger_color(current: Variant, candidate: Color) -> Color:
	var existing: Color = current
	return candidate if candidate.a > existing.a else existing


## 滤镜层按需显隐：当前拍点没有任何滤镜生效时整层隐藏，省掉每帧一次整屏拷贝、
## 屏幕纹理 mip 链和一次全屏 pass。恒等 pass 只是透传（额外做了 clamp 与一次
## HSV 往返，误差 ≤1/255），隐藏前后肉眼无差别。
func _update_filter_visibility(chart: Chart, t: float) -> void:
	if _filter_warmup_left > 0:
		_set_filter_visible(true)
		return
	if chart == null or _filter_commands(chart).is_empty():
		_set_filter_visible(false)
		return
	_set_filter_visible(bool(_filter_state(chart, t).get("active", false)))


func _set_filter_visible(active: bool) -> void:
	if _filter_layer == null:
		return
	var wanted := FILTER_ALWAYS_ON or active
	if _filter_layer.visible != wanted:
		_filter_layer.visible = wanted


func _apply_filters(chart: Chart, t: float) -> void:
	if _filter_layer == null:
		return
	if chart == null or _filter_commands(chart).is_empty():
		return
	var state: Dictionary = _filter_state(chart, t)
	# 没有滤镜生效时层本身由 _update_filter_visibility() 隐藏，这里不再写恒等 uniform。
	if not bool(state["active"]):
		return
	var material := _filter_layer.material as ShaderMaterial
	if material == null:
		return
	var uniforms: Dictionary = state["uniforms"]
	for key in uniforms:
		material.set_shader_parameter(String(key), uniforms[key])
	# 残影：只在 TRAIL 生效时每帧更新历史帧，其余时间停掉整个 SubViewport。
	var trail_strength := float(uniforms.get("trail", 0.0))
	if trail_strength > 0.001:
		material.set_shader_parameter("trail_reset", 0.0 if _trail_active else 1.0)
		_trail_active = true
	else:
		material.set_shader_parameter("trail_reset", 1.0)
		_trail_active = false
	var region: Dictionary = state.get("region", {})
	var mask_on := bool(region.get("on", false))
	material.set_shader_parameter("mask_on", 1.0 if mask_on else 0.0)
	if not mask_on or chart == null:
		return
	var layer_size := _filter_layer.size
	if layer_size.x < 1.0 or layer_size.y < 1.0:
		layer_size = size
	if layer_size.x < 1.0 or layer_size.y < 1.0:
		return
	var affine := _screen_affine()
	var center: Vector2 = affine[0]
	var x_axis: Vector2 = affine[1]
	var y_axis: Vector2 = affine[2]
	material.set_shader_parameter("mask_center", Vector2(center.x / layer_size.x, center.y / layer_size.y))
	material.set_shader_parameter("mask_axis_x", Vector2(x_axis.x / layer_size.x, x_axis.y / layer_size.y))
	material.set_shader_parameter("mask_axis_y", Vector2(y_axis.x / layer_size.x, y_axis.y / layer_size.y))
	material.set_shader_parameter("mask_angle_start", deg_to_rad(float(region.get("angle", 0.0))))
	material.set_shader_parameter("mask_angle_span", deg_to_rad(clampf(float(region.get("span", 360.0)), 0.0, 360.0)))
	material.set_shader_parameter("mask_inner", clampf(float(region.get("inner", 0.0)), 0.0, 2.0))
	material.set_shader_parameter("mask_outer", clampf(float(region.get("outer", 1.0)), 0.0, 2.0))
	material.set_shader_parameter("mask_feather", clampf(float(region.get("feather", 0.1)), 0.0, 0.5))
	material.set_shader_parameter("mask_ring_radius", _ring_radius_at(chart, t))


## 环平面遮罩的半径基准：用边界采样点的平均半径，非圆形边界也不会除以 0。
func _ring_radius_at(chart: Chart, beat: float) -> float:
	var ring := _frame_for(chart, beat).sample_ring(64)
	var points: PackedVector2Array = ring[0]
	var gaps: PackedByteArray = ring[1]
	var total := 0.0
	var count := 0
	for i in points.size():
		if gaps[i] != 0:
			continue
		var point: Vector2 = points[i]
		if not point.is_finite():
			continue
		total += point.length()
		count += 1
	return maxf(total / maxf(1.0, float(count)), 1.0)

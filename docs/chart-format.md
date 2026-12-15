# 谱面格式

## 工程文件夹

保存只有一个出口：**工程文件夹**。

- `set.json`：这首歌的所有难度，每个难度各自带 BPM 列表、形状、故事板、配色和音符。
- `audio/`：每个难度用到的音频副本（不同难度可以用不同音频，例如原曲和 Nightcore 版）。
- `cover/`：曲绘。
- `video/`：视频（可选）。
- `storyboard/`：故事板目录（`storyboard.osb` 和贴图，可选）；`metadata.storyboard` 在工程里保存为相对路径。

整个文件夹拷走就能用，`set.json` 里的素材路径都是相对的。

保存/另存为只写这套工程文件夹。`.json`、`.set.json`、`.lbp` 只作导入来源，不再作为保存目标。

打开时兼容：

- 工程文件夹（`set.json`）
- 旧版单 `.json` 谱面
- 旧版三文件谱面文件夹（`chart.json` + 音频 + 曲绘）
- 旧 `.tmc` / `main.json` 工程：打开时自动转成 `set.json`，重新读回校验通过后删掉旧 `.tmc` 文件
- `.tmc` / `.lbp` 谱面包（单个 zip）

## 谱面 JSON

谱面 JSON 的顶层字段：

```text
format, version, general, metadata, default_shape, shapes, events,
boundary_keys, view_states, regions, timing, notes, groups,
group_bpm_points, current_group, editor, note_extras
```

其他会出现的字段：

- `commands`：演出指令，见 [环编辑器](ring-editor.md#演出指令)。
- `editor`：保存编辑器状态，例如小节线细分、轨道吸附和 `editor.flow_down`（写谱方向）。
- `note_extras`：音符修饰（`hs`、`sv`、`spawn` 等），旁挂保存，不改变紧凑代码。Path 的 `show_trail`、`trail_rgb`、`custom_shape` 也在这里。
- `metadata.storyboard`：故事板素材路径。

JSON 往返（保存 → 加载 → 保存）是字节稳定的。

### 拍号 `timing.signatures`

拍号关键帧是可选的：

```json
"timing": {
  "offset_ms": 0.0,
  "points": [{"beat": 0.0, "bpm": 120.0, "beats_per_bar": 4}],
  "signatures": [
    {"beat": 0.0, "numerator": 4, "denominator": 4},
    {"beat": 8.0, "numerator": 3, "denominator": 4},
    {"beat": 16.0, "numerator": 6, "denominator": 8}
  ]
}
```

- `beat` 是新拍号的第一个拍，同时是新的小节线。拍号变化处小节编号继续累加，不从 1 重来。
- 一小节 = `numerator × 4 / denominator` 个四分音符：6/8 = 6 × 1/2 = 3 拍。拍线按 `denominator` 细分（6/8 每个八分一条）。
- 分母只接受 1/2/4/8/16/32/64。
- 没有 `signatures` 键的旧谱按每个 BPM 点的 `beats_per_bar` 当作 x/4 读入，行为与旧版本一致；保存时也不会凭空写出这个键。显式编辑拍号后才开始写 `signatures`。

## 紧凑代码

notes 和 shapes 使用紧凑代码。`timing` 位于 `notes` 之前。

```text
[id]tap(beat,angle[,width[,1,size]])
[id]hold(beat,end,angle[,width])
[id]path{(part0,beat,angle,end,end_angle,centrifuge,axis[,wait,id]);...}
[id]seek(beat,orien)
[id]anchor(beat,angle,pair_id[,pair[,width]])
[id]bell(beat,angle[,width[,radius]])
[id]red(beat,end_beat,width[,angle][,shape=S][,polarity=N])
shape{[id,closed,segments{...}];...}
```

- `shape` 写成单块、无缩进。
- 宽度和大小 Tap 的字段只在非默认值时追加：
  - 普通 Tap 不写宽度（60°，0.5 l）
  - 普通 Hold 不写宽度（60°）
  - 普通 Bell 不写宽度和半径（30°，26px）
  - Anchor 不写宽度（30°）；写了就是胶囊的实际弧宽，读数会夹在 8–120°
- 旧版程序读到这些追加的尾部字段时会忽略，旧谱面照常载入。
- Path 的 `wait` 字段可选，没有这个字段的旧谱面同样兼容。

音符 ID 的编号规则见 [编辑器](editor.md#剪贴镜像与-id)。

## 工程文件 `set.json`

`set.json` 和数据里导出的 `.set.json` 用同一个格式：

```json
{"format": "tamaki3-set", "version": 2, "index": 0, "difficulties": [{"name": "...", "chart": {}}]}
```

- 工程文件夹里的 `set.json` 是主文件，Ctrl+S 写回这里。
- 单独打开一个 `.set.json` 仍能读，但它是只读来源；保存要「另存为」工程文件夹。
- 「文件 → 新增难度」复制当前难度；「新建空白难度」只保留曲目信息、音频和边界。
- 新增难度和新建谱面都用同一个名字选择器：可直接手输，也可以从 `SAFE / CRITICAL / ILLICIT / RESONANT` 四个预设里选。

## 存档与自动保存

- 工程主文件 `set.json` 采用原子写入，保留 `.bak.1` 到 `.bak.5` 五份备份。
- 每 60 秒或每 20 条命令自动保存一次，写到 `user://autosave.json`，需要时手动恢复。
- 转谱子窗口的自动保存写到 `user://autosave_import.json`，在对应窗口用「恢复自动保存」读回，见 [导入与导出](import-export.md#转谱流程)。

## 用户数据目录

编辑器在 Godot 的 `user://` 目录下保存这些文件：

| 路径 | 内容 |
|---|---|
| `settings.json` | 画质、HUD、判定偏移、试玩设置等 |
| `editor.cfg` | 手动指定的 ffmpeg 路径等 |
| `autosave.json` / `autosave_import.json` | 自动保存 |
| `sets/` | 导入后生成的难度套组 |
| `imports/` | 从 `.osz` 等解包的素材 |
| `media/` | 转码和变速缓存 |
| `analysis/` | BPM 检测用的 PCM 缓存 |
| `tools/` | 解压后的内置 ffmpeg |
| `chart_cache/` / `chart_favorites.json` | 舞萌在线谱面的缓存和收藏 |
| `osu_covers/` | osu! 封面缓存 |
| `storyboards/` | 故事板编辑器的工作目录 |
| `logs/` | Path 输入诊断日志 |

# Tamaki Draw（原生几何）

Godot 4.7 GDExtension：把编辑器/试玩每帧重建的绘制几何从 GDScript 搬到原生层。
只算顶点，不碰材质、颜色、透明度、绘制顺序；GDScript 仍负责 `ArrayMesh` / canvas 提交。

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

输出与 GDScript 版**逐元素完全相等**（float32 运算顺序一致，double 中间量也照搬），
`tests/test_runner.gd` 的 `test_native_ribbon_diff` / `test_native_path_geometry_diff` 守着这条约束。

## 回退

GDScript 侧统一走 `core/native_draw.gd`（`NativeDraw`）：

```gdscript
if NativeDraw.available():
    var native := NativeDraw.ribbon(ring, normals, gaps, width)   # 空数组 = 不可用
```

`available()` 用 `Engine.has_singleton("TamakiDraw")` + `has_method` 探测。库没加载、
符号缺失、或平台没有预编译库时返回 false，调用点回退到原来的 GDScript 实现，游戏不崩。
不要直接写 `TamakiDraw.xxx`：扩展缺失时那是脚本解析错误，轮不到回退。

## 文件

- `src/tamaki_draw.h/.cpp`：单例与三个几何函数。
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

- 只搬纯几何。环上采样、Path 的屏幕点投影（`BoundaryFrame` / 相机）仍留在 `core/` 和
  `charter/`，不在 C++ 里复刻，避免两套边界数学漂移。
- `strip` / `chevrons` 只在 Path 重新投影（环变形、镜头旋转/缩放）时被调用；静止时沿用
  `PathStroke` 的缓存，原生层不参与。
- 这些函数按主线程设计，没有锁，也不要从工作线程调用。
- 每次 Godot 升级 minor 版本都要重新编译扩展；Linux 二进制要求 glibc ≥ 2.34。

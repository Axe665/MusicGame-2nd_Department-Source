EIRTeam.FFmpeg（BGA 直接解码）
================================

来源：https://github.com/EIRTeam/EIRTeam.FFmpeg
许可：MIT（扩展本身）
二进制版本：master c13d11db（2026-11-20，含 1ae9054 GPU 转换器渲染线程安全修复）
构建方式：从源码构建。上游最新预编译 Release 仍是 autobuild-2026-10-07（84ea333），
          不含该修复。Linux 用宿主 g++ 11.4 + scons；Windows 在
          node:22-bookworm-slim 容器内用 MinGW-w64 GCC 12-posix 交叉编译
          （use_mingw=yes，静态链接 C/C++ 运行时）。FFmpeg 运行时库来自
          EIRTeam/FFmpeg-Builds latest（2023-07-24），与旧目录逐字节一致。
          为编译上游 c13d11db 的 GDExtension，本地仅做了两处构建修补：
          command_queue_mt.h 的 core_bind 命名空间改为 CoreBind；
          register_types.cpp 增加 libavcodec/avformat 头文件引用。

目录内容
--------
- win64/  Windows x86_64 的 libgdffmpeg 与 FFmpeg 运行时（avcodec/avformat/avutil/
          avfilter/swresample/swscale DLL）
- linux64/ Linux x86_64 的 libgdffmpeg 与同一套 FFmpeg .so（RUNPATH=$ORIGIN）
- ffmpeg.gdextension  只声明 Windows / Linux x86_64；其他平台（macOS / Android /
                      arm64）运行时会退回 ffmpeg 后台转码

FFmpeg 部分为 LGPL 构建（EIRTeam/FFmpeg-Builds，ffmpeg-master-latest-*-lgpl-godot），
随程序动态链接，未做静态链接。分发本项目时需要：
1. 保留本说明和 FFmpeg 的 LGPL 许可文本；
2. 保持 av* 库为可替换的动态库（不要合并进主程序）；
3. 提供 FFmpeg 源码获取方式（https://ffmpeg.org/download.html）。

h264 解码涉及专利；是否可分发请按你所在地区的法律自行判断。

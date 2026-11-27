# KiloWallpaper — macOS 原生实现

Objective-C 手写，使用 AppKit + AVFoundation + ImageIO，零第三方依赖。
与 Windows 版共享同一套最小约定：`wallpaper.txt` 第一行配置素材、命令行优先、
3 秒热重载、`wallpaper.quit` 优雅关闭。

## 功能

- 窗口位于**系统壁纸之上、Finder 桌面图标之下**，不抢鼠标、不抢焦点。
- 加入所有 Space，屏幕参数变化时自动重新适配主显示器。
- AVFoundation 播放系统支持的视频，静音、铺满裁切（cover）、无缝循环。
- ImageIO 支持静态图和 GIF 动画，按 GIF 帧延时播放。
- 修改 `wallpaper.txt` 第一行后最多 3 秒切换；新媒体未加载成功时保留旧画面。
- 单实例文件锁（`wallpaper.lock`，与仅用于展示的 `wallpaper.main.pid` 分离），重复启动不会叠出多个壁纸窗口。
- 无守护、无网络、无遥测、不修改系统壁纸设置。

## 文件

| 文件 | 职责 |
| --- | --- |
| `Sources/main.m` | 应用入口、严格 UTF-8 配置解析、热重载、单实例、信号与退出握手 |
| `Sources/KWWallpaperWindow.m` | 桌面层级、全 Space、主屏适配、媒体图层挂载 |
| `Sources/KWMediaController.m` | 视频循环、静态图/GIF、加载失败回退与资源释放 |
| `build.sh` | 使用系统 clang 编译，默认目标 macOS 12+ |
| `开启壁纸.command` | 后台启动并追加写入 `debug.log` |
| `关闭壁纸.command` | 写退出标记并等待，不强杀 |
| `wallpaper.txt.example` | 配置模板 |

发布包 `KiloWallpaper-macos.tar.gz` 同时包含二进制、`build.sh`、`Sources/`、配置模板、说明与启停脚本；
若 macOS Gatekeeper 拦截未签名二进制，可解压后在目录内运行 `./build.sh` 自行编译。

## 编译与运行

要求 macOS 12+，以及正常安装的 Xcode Command Line Tools。无需安装包管理器或第三方库。
默认编译当前架构；CI 发布包包含 Apple Silicon + Intel 通用二进制。也可显式指定：

```sh
ARCHS=universal2 ./build.sh   # 通用二进制
ARCHS=arm64 ./build.sh        # 仅 Apple Silicon
ARCHS=x86_64 ./build.sh       # 仅 Intel
```

```sh
cd macos
./build.sh
cp wallpaper.txt.example wallpaper.txt
# 把 wallpaper.txt 第一行改成实际素材路径
./DynamicWallpaper
```

也可以双击 `开启壁纸.command` 后台运行，双击 `关闭壁纸.command` 优雅退出。
素材路径相对于可执行文件所在目录，例如：

```text
../assets/my_loop.mp4
```

命令行直接指定素材：

```sh
./DynamicWallpaper /absolute/path/to/video.mp4
```

此模式以命令行为准，不响应 `wallpaper.txt` 热重载。

## 自测

```sh
./DynamicWallpaper --self-test /absolute/path/to/video.mp4
```

自测会实际创建桌面窗口并播放 5 秒，媒体成功显示后自动退出并返回 0。
退出码约定（`--self-test` 与正常启动共用）：

| 退出码 | 含义 |
| --- | --- |
| 0 | 正常：媒体已显示 / 自测通过 |
| 1 | 素材无法解码或播放 |
| 2 | 已有实例持有 `wallpaper.lock` |
| 3 | 锁文件不可创建或加锁失败（目录权限问题） |

自测不会修改系统壁纸。

## 单实例与状态文件

| 文件 | 作用 |
| --- | --- |
| `wallpaper.lock` | 单实例判据：进程持有 `flock`，不删除、不覆盖内容 |
| `wallpaper.main.pid` | 仅展示当前 PID；可能陈旧，判断存活一律看锁持有者 |
| `wallpaper.quit` | 关闭请求，由运行中的实例消费 |

关闭脚本用 `lsof -t wallpaper.lock` 找真正持有锁的进程，因此旧 PID 被其他程序复用、
或 PID 文件被外部改写，都不会让它误伤无关进程。

## 说明与限制

- 视频编码与容器能否播放由 macOS 自带 AVFoundation 决定；不捆绑 FFmpeg 等解码器。
- 只铺主显示器；没有菜单栏界面、播放列表、音频和开机自启安装器。
- 图片/GIF 解码与视频加载完成前不会拆掉旧媒体，避免热重载黑屏。
- GIF 逐帧读取来自 ImageIO：整帧型 GIF 已实测；只含差分帧的 GIF 依赖系统合成，未逐一验证。
- 运行日志只追加关键事件，视频循环日志限频为首轮和每 500 轮。
- 本项目提供的是原生参考实现，发布包是否签名/公证取决于发布流程。

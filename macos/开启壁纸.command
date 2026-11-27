#!/bin/zsh
set -eu

ROOT=${0:A:h}
cd "$ROOT"

if [[ ! -x "$ROOT/DynamicWallpaper" ]]; then
    print "尚未编译：请先在 macos 目录运行 ./build.sh"
    exit 1
fi
if [[ ! -f "$ROOT/wallpaper.txt" ]]; then
    cp "$ROOT/wallpaper.txt.example" "$ROOT/wallpaper.txt"
    print "已创建 wallpaper.txt，请把第一行改成你的素材路径。"
fi

# 单实例以程序内 flock 为准；PID 文件仅用于关闭脚本与状态展示。
nohup "$ROOT/DynamicWallpaper" >>"$ROOT/debug.log" 2>&1 </dev/null &
PID=$!
sleep 0.5
if kill -0 "$PID" 2>/dev/null; then
    disown
    print "动态壁纸已启动（PID $PID），日志：$ROOT/debug.log"
    exit 0
fi

CODE=0
wait "$PID" 2>/dev/null || CODE=$?
if [[ "$CODE" -eq 2 ]]; then
    print "动态壁纸已经在运行。"
    exit 0
fi
print "动态壁纸启动失败（退出码 $CODE），请查看 $ROOT/debug.log"
exit "${CODE:-1}"

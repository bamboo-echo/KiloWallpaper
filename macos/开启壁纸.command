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

# 单实例以程序内 flock 为准；PID 文件仅供展示，可能陈旧或被外部覆盖。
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
case "$CODE" in
    2)
        HOLDER=$(lsof -t "$ROOT/wallpaper.lock" 2>/dev/null | /usr/bin/head -n 1)
        print "动态壁纸已经在运行${HOLDER:+（PID $HOLDER）}。"
        exit 0
        ;;
    3)
        print "无法取得单实例锁（目录不可写或锁文件异常），请查看 $ROOT/debug.log"
        ;;
    *)
        print "动态壁纸启动失败（退出码 $CODE），请查看 $ROOT/debug.log"
        ;;
esac
exit "${CODE:-1}"

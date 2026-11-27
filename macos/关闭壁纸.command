#!/bin/zsh
set -u

ROOT=${0:A:h}
cd "$ROOT"
LOCK="$ROOT/wallpaper.lock"

lock_holder() {
    [[ -f "$LOCK" ]] || return 1
    lsof -t "$LOCK" 2>/dev/null | /usr/bin/head -n 1
}

if [[ -z "$(lock_holder)" ]]; then
    rm -f "$ROOT/wallpaper.quit"
    print "动态壁纸当前没有运行。"
    exit 0
fi

: > "$ROOT/wallpaper.quit"
for ((i = 0; i < 50; i++)); do
    if [[ -z "$(lock_holder)" ]]; then
        print "动态壁纸已关闭。"
        exit 0
    fi
    sleep 0.1
done
print "已发送关闭请求，进程仍在退出中；不会强杀。"

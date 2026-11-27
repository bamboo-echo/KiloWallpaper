#!/bin/zsh
set -u

ROOT=${0:A:h}
cd "$ROOT"
LOCK="$ROOT/wallpaper.lock"

# lsof 偶发返回空（瞬时资源压力），重试 3 次避免把“正在运行”误判成“没运行”。
lock_holder() {
    local attempt pid
    [[ -f "$LOCK" ]] || return 1
    for attempt in 1 2 3; do
        pid=$(lsof -t "$LOCK" 2>/dev/null | /usr/bin/head -n 1)
        if [[ -n "$pid" ]]; then
            print -r -- "$pid"
            return 0
        fi
        sleep 0.3
    done
    # 回退：用 PID 文件里的进程反查它是否真的持有锁（不靠字符串匹配进程名）。
    if [[ -f "$ROOT/wallpaper.main.pid" ]]; then
        pid=$(cat "$ROOT/wallpaper.main.pid" 2>/dev/null)
        [[ "$pid" == <-> ]] || return 1
        if lsof -a -p "$pid" "$LOCK" >/dev/null 2>&1; then
            print -r -- "$pid"
            return 0
        fi
    fi
    return 1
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

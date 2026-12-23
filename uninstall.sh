#!/system/bin/sh
# 卸载清理：杀守护与子进程（卸载后建议重启一次确保 Magisk 回收全部子进程）
MODDIR="${0%/*}"
[ "$MODDIR" = "$0" ] && MODDIR="."
MODDIR="$(cd "$MODDIR" 2>/dev/null && pwd)"
[ -f "$MODDIR/config.env" ] && . "$MODDIR/config.env"
BASE="${COCO_LOG_BASE:-/data/media/0/CoCo_LOG}"
PID_DIR="$BASE/state/pids"
if [ -d "$PID_DIR" ]; then
  for f in "$PID_DIR"/*.pid; do
    [ -f "$f" ] || continue
    _p="$(cat "$f" 2>/dev/null)"
    [ -n "$_p" ] && kill -9 "$_p" 2>/dev/null
  done
fi
[ -f "$BASE/state/daemon.pid" ] && kill -9 "$(cat "$BASE/state/daemon.pid" 2>/dev/null)" 2>/dev/null
pkill -9 -f "$MODDIR/CoCo_LOGd.sh" 2>/dev/null
pkill -9 -f "/data/adb/modules/coco_log/CoCo_LOGd.sh" 2>/dev/null
exit 0
#!/system/bin/sh
# CoCo_LOG v2.2.1 开机启动入口（Magisk/KSU 通用模块）
# 注意：Magisk 会回收 service.sh 退出后的子进程，这里必须 exec 让守护常驻前台。
MODDIR="${0%/*}"
[ "$MODDIR" = "$0" ] && MODDIR="."
MODDIR="$(cd "$MODDIR" 2>/dev/null && pwd)"
[ -f "$MODDIR/config.env" ] && . "$MODDIR/config.env"
BASE="${COCO_LOG_BASE:-/data/media/0/CoCo_LOG}"
export PATH=/system/bin:/system/xbin:/data/adb/magisk:/debug_ramdisk:$PATH
umask 000

BOOTLOG=/data/local/tmp/CoCo_LOG_boot.log
printf '===== CoCo_LOG service boot %s MODDIR=%s BASE=%s =====\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$MODDIR" "$BASE" >> "$BOOTLOG" 2>/dev/null

# FBE 解锁前 /data/media/0 不可写：等待用户 0 共享存储就绪；无忙等，不放弃
i=0
while [ ! -d /data/media/0/Android ]; do
  sleep 2
  i=$((i + 1))
  if [ "$i" -eq 30 ]; then
    printf '%s still waiting for /data/media/0/Android (user may be locked)\n' "$(date '+%Y-%m-%d %H:%M:%S')" >> "$BOOTLOG" 2>/dev/null
    i=0
  fi
done

# 旧版目录 coco_log 迁移到 CoCo_LOG：旧文件整体移入 legacy_v1，不删除旧证据
OLD=/data/media/0/coco_log
if [ -d "$OLD" ]; then
  if [ ! -d "$BASE" ]; then
    mv "$OLD" "$BASE" 2>/dev/null
    mkdir -p "$BASE/legacy_v1" 2>/dev/null
    for x in daily super daemon.out; do
      [ -e "$BASE/$x" ] && mv "$BASE/$x" "$BASE/legacy_v1/$x" 2>/dev/null
    done
    [ -e "$BASE/state" ] && mv "$BASE/state" "$BASE/legacy_v1/old_state_v1" 2>/dev/null
  else
    mkdir -p "$BASE/legacy_v1" 2>/dev/null
    mv "$OLD" "$BASE/legacy_v1/coco_log_$(date '+%Y%m%d_%H%M%S')" 2>/dev/null
  fi
  chmod 0777 "$BASE/legacy_v1" 2>/dev/null
fi

mkdir -p "$BASE/timeline" "$BASE/errors" "$BASE/critical" "$BASE/crash" "$BASE/kernel" \
         "$BASE/anr" "$BASE/freeze" "$BASE/boot" "$BASE/daemon" "$BASE/state/pids" 2>/dev/null
if [ ! -d "$BASE/timeline" ]; then
  printf '%s mkdir failed: %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$BASE" >> "$BOOTLOG" 2>/dev/null
  sleep 5
  exec sh "$MODDIR/service.sh"
fi
chmod 0777 "$BASE" "$BASE/timeline" "$BASE/errors" "$BASE/critical" "$BASE/crash" "$BASE/kernel" \
           "$BASE/anr" "$BASE/freeze" "$BASE/boot" "$BASE/daemon" "$BASE/state" "$BASE/state/pids" 2>/dev/null
[ -f "$MODDIR/README.txt" ] && cp -f "$MODDIR/README.txt" "$BASE/README.txt" 2>/dev/null
chmod 0666 "$BASE/README.txt" 2>/dev/null
printf '===== CoCo_LOG service exec daemon %s =====\n' "$(date '+%Y-%m-%d %H:%M:%S')" >> "$BOOTLOG" 2>/dev/null
exec sh "$MODDIR/CoCo_LOGd.sh" >> "$BASE/daemon/service.out" 2>&1
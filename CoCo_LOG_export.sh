#!/system/bin/sh
# CoCo_LOG v2.2.1 一键整合压缩当前日志
# 输出：/sdcard/YYYYMMDD_HHMMSS_诊断日志.tar.gz
# 采用 tar + gzip -1（最快档），先快照到临时目录，避免读到一半被守护进程改写；仅保留当前一份临时副本。
MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR="."
MODDIR="$(cd "$MODDIR" 2>/dev/null && pwd)"
[ -f "$MODDIR/config.env" ] && . "$MODDIR/config.env"
BASE="${COCO_LOG_BASE:-/data/media/0/CoCo_LOG}"
OUTDIR="${COCO_LOG_EXPORT_DIR:-/data/media/0}"
export PATH=/data/adb/ksu/bin:/data/adb/ap/bin:/data/adb/magisk:/system/bin:/system/xbin:/debug_ramdisk:$PATH
umask 000
# 各 root 管理器 busybox 差异：有 timeout 就加超时，没有就直跑，避免假死无人收尾
if command -v timeout >/dev/null 2>&1; then RUN_TO="timeout 120"; else RUN_TO=""; fi

STATE="$BASE/state"
RUNMARK="$STATE/export.running"
RESULT="$STATE/last_export.txt"
LOCK="/data/local/tmp/CoCo_LOG_export.lock"
STAGE="/data/local/tmp/CoCo_LOG_export.$$"
TMP_TAR="/data/local/tmp/CoCo_LOG_export.$$.tar"
OUT=""

finish_fail() {
  # $1=message
  mkdir -p "$STATE" 2>/dev/null
  printf 'ok=0\ntime=%s\nmessage=%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" > "$RESULT" 2>/dev/null
  chmod 0666 "$RESULT" 2>/dev/null
  echo "[失败] $1"
  exit 1
}

# 单实例锁：避免连点 / WebUI 与 Action 同时打包
if ! mkdir "$LOCK" 2>/dev/null; then
  OLD=$(cat "$LOCK/pid" 2>/dev/null | tr -dc '0-9')
  if [ -n "$OLD" ] && kill -0 "$OLD" 2>/dev/null; then
    echo "[跳过] 已有导出任务正在运行 (pid $OLD)"
    exit 0
  fi
  rm -rf "$LOCK" 2>/dev/null
  mkdir "$LOCK" 2>/dev/null || { finish_fail "无法创建导出锁"; }
fi
echo $$ > "$LOCK/pid" 2>/dev/null
trap 'rm -rf "$LOCK" "$STAGE" "$TMP_TAR"; rm -f "$RUNMARK"' EXIT INT TERM

mkdir -p "$STATE" "$OUTDIR" 2>/dev/null
if [ ! -d "$BASE" ]; then finish_fail "日志目录不存在: $BASE"; fi
printf '%s\n' "$$" > "$RUNMARK" 2>/dev/null
chmod 0666 "$RUNMARK" 2>/dev/null

printf '%s\n' "CoCo_LOG 诊断日志导出 @ $(date '+%Y-%m-%d %H:%M:%S')"
printf '日志目录: %s\n' "$BASE"
printf '正在整理快照...\n'
mkdir -p "$STAGE" 2>/dev/null || finish_fail "无法创建临时目录"
$RUN_TO cp -r "$BASE" "$STAGE/CoCo_LOG" 2>/dev/null
if [ ! -d "$STAGE/CoCo_LOG" ]; then finish_fail "复制日志失败或超时（日志目录是否过大/被占用）"; fi

# 在快照里补充统计摘要与导出信息（不改变活日志目录）
if [ -f "$MODDIR/CoCo_LOG_stats.sh" ]; then
  sh "$MODDIR/CoCo_LOG_stats.sh" > "$STAGE/CoCo_LOG/state/统计摘要_导出时.txt" 2>/dev/null
fi
{
  echo "CoCo_LOG 诊断日志导出于 $(date '+%Y-%m-%d %H:%M:%S')"
  echo "来源: /sdcard/CoCo_LOG"
  echo "说明: 本压缩包包含导出时 /sdcard/CoCo_LOG 的全部文件（含 README.txt、status.txt、各日志目录与状态文件）。"
  echo "本地日志不做账号/路径/包名脱敏，对外分享前请自行按需删减。"
  echo "压缩格式: tar + gzip -1（最快档）"
  echo
  echo "===== 统计摘要 ====="
  if [ -f "$STAGE/CoCo_LOG/state/统计摘要_导出时.txt" ]; then
    cat "$STAGE/CoCo_LOG/state/统计摘要_导出时.txt"
  else
    cat "$BASE/status.txt" 2>/dev/null
  fi
} > "$STAGE/export_info.txt" 2>/dev/null

TS=$(date '+%Y%m%d_%H%M%S')
OUT="$OUTDIR/${TS}_诊断日志.tar.gz"
i=2
while [ -e "$OUT" ]; do OUT="$OUTDIR/${TS}_诊断日志_${i}.tar.gz"; i=$((i + 1)); done

printf '正在打包压缩（仅存储流 + gzip 最快档）...\n'
$RUN_TO tar -cf "$TMP_TAR" -C "$STAGE" CoCo_LOG export_info.txt 2>/dev/null
if [ $? -ne 0 ] || [ ! -s "$TMP_TAR" ]; then finish_fail "tar 打包失败或超时"; fi
$RUN_TO gzip -1 -c "$TMP_TAR" > "$OUT" 2>/dev/null
if [ $? -ne 0 ] || [ ! -s "$OUT" ]; then rm -f "$OUT"; finish_fail "gzip 压缩失败或超时"; fi
gzip -t "$OUT" 2>/dev/null || { rm -f "$OUT"; finish_fail "压缩包校验失败"; }

SIZE=$(wc -c < "$OUT" | tr -d ' ')
SIZE_KB=$(( (SIZE + 1023) / 1024 ))
# 不再整包 tar -tzf 二次解压，直接统计快照文件数，减少等待
FILES=$(find "$STAGE" -type f 2>/dev/null | wc -l | tr -d ' ')
chmod 0666 "$OUT" 2>/dev/null
chown 0:1023 "$OUT" 2>/dev/null
chmod 0666 "$RESULT" 2>/dev/null

# 写导出记录（不进本次压缩包，供 WebUI/下次导出查看）
printf 'ok=1\ntime=%s\npath=/sdcard/%s\nsize_bytes=%s\nsize_kb=%s\nfiles=%s\nformat=tar.gz(gzip-1)\nmessage=%s\n' \
  "$(date '+%Y-%m-%d %H:%M:%S')" "${OUT##*/}" "$SIZE" "$SIZE_KB" "$FILES" "导出完成" > "$RESULT"
chmod 0666 "$RESULT" 2>/dev/null
rm -rf "$STAGE" "$TMP_TAR" 2>/dev/null

printf '[OK] 已生成: %s\n' "$OUT"
printf '大小: %s KB | 压缩包条目: %s\n' "$SIZE_KB" "$FILES"
echo "---- 当前统计摘要 ----"
sh "$MODDIR/CoCo_LOG_stats.sh" 2>/dev/null | grep -E '^(timeline_lines|errors_lines|critical_lines|crash_lines|kernel_lines|anr_files|freeze_files|proc_start|activity_launch|screen_events|adb_commands|avc_denied|crash_events|streams_alive)=' | sed 's/^/  /'
exit 0
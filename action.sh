#!/system/bin/sh
# CoCo_LOG v2.2.1 Magisk / KernelSU / APatch Action 入口
# 关键：不读取 stdin、不留下继承 stdout 的后台子进程；结束后明确打印完成位置，并尽量发系统通知。
MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR="."
MODDIR="$(cd "$MODDIR" 2>/dev/null && pwd)"
export PATH=/data/adb/ksu/bin:/data/adb/ap/bin:/data/adb/magisk:/system/bin:/system/xbin:/debug_ramdisk:$PATH

if [ ! -f "$MODDIR/CoCo_LOG_export.sh" ]; then
  echo "[失败] 找不到 $MODDIR/CoCo_LOG_export.sh"
  exit 1
fi

echo "CoCo_LOG 诊断日志一键导出"
echo "开始时间: $(date '+%Y-%m-%d %H:%M:%S')"
echo "请稍候，正在整理快照并压缩..."

sh "$MODDIR/CoCo_LOG_export.sh" </dev/null 2>&1
RC=$?

[ -f "$MODDIR/config.env" ] && . "$MODDIR/config.env"
BASE="${COCO_LOG_BASE:-/data/media/0/CoCo_LOG}"
RESULT="$BASE/state/last_export.txt"
if [ -f "$RESULT" ]; then
  while IFS='=' read -r k v; do
    case "$k" in
      path) EXPORT_PATH="$v" ;;
      size_kb) EXPORT_KB="$v" ;;
      export_files) EXPORT_COUNT="$v" ;;
      files) EXPORT_COUNT="$v" ;;
      time) EXPORT_TIME="$v" ;;
      ok) EXPORT_OK="$v" ;;
      message) EXPORT_MSG="$v" ;;
    esac
  done < "$RESULT"
fi

echo "结束时间: $(date '+%Y-%m-%d %H:%M:%S')"
if [ "$RC" -eq 0 ] && [ "${EXPORT_OK:-0}" = "1" ]; then
  echo "[完成] 诊断日志已压缩完成"
  echo "文件位置: /sdcard/${EXPORT_PATH##*/}"
  [ -n "${EXPORT_KB:-}" ] && echo "压缩包大小: ${EXPORT_KB} KB | 条目: ${EXPORT_COUNT:-未知}"
  [ -n "${EXPORT_TIME:-}" ] && echo "完成记录时间: ${EXPORT_TIME}"
  # 尽量发一条系统通知，方便在 Magisk 输出窗口之外也能看到完成位置
  if command -v cmd >/dev/null 2>&1; then
    cmd notification post -S bigtext -t "CoCo_LOG 诊断日志已完成" "coco_log_export" \
      "已生成：/sdcard/${EXPORT_PATH##*/}（${EXPORT_KB:-?} KB）" >/dev/null 2>&1 || true
  fi
  echo "本次操作已结束，可直接返回或关闭输出窗口。"
  exit 0
else
  echo "[未完成] 导出脚本返回码=$RC，消息=${EXPORT_MSG:-未知}"
  echo "请检查 /sdcard/CoCo_LOG 是否存在及可用空间；日志目录：$BASE"
  exit 1
fi
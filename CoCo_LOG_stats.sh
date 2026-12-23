#!/system/bin/sh
# CoCo_LOG v2.2.1 日志统计输出（key=value 单行格式，供 KSU WebUI 与导出摘要使用）
MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR="."
MODDIR="$(cd "$MODDIR" 2>/dev/null && pwd)"
[ -f "$MODDIR/config.env" ] && . "$MODDIR/config.env"
BASE="${COCO_LOG_BASE:-/data/media/0/CoCo_LOG}"
export PATH=/system/bin:/system/xbin:/data/adb/magisk:/debug_ramdisk:$PATH

kv() { # file key
  [ -f "$1" ] || return 0
  grep -m1 "^$2=" "$1" 2>/dev/null | cut -d= -f2- | tr -d '\r'
}
lines() { # dir
  cat "$1"/*.log 2>/dev/null | wc -l | tr -d ' '
}
cnt() { # dir pattern
  cat "$1"/*.log 2>/dev/null | grep -cE "$2" 2>/dev/null | tr -d ' '
}
files_in() { # dir
  find "$1" -type f 2>/dev/null | wc -l | tr -d ' '
}

TL=$(lines "$BASE/timeline")
ER=$(lines "$BASE/errors")
CRIT=$(lines "$BASE/critical")
CRASH=$(lines "$BASE/crash")
KERNEL=$(lines "$BASE/kernel")
ANR_FILES=$(files_in "$BASE/anr")
FREEZE_FILES=$(files_in "$BASE/freeze")
BOOT_FILES=$(files_in "$BASE/boot")
PROC_START=$(cnt "$BASE/timeline" 'am_proc_start')
PROC_KILL=$(cnt "$BASE/timeline" 'am_proc_died|am_kill|am_low_memory')
ACT_LAUNCH=$(cnt "$BASE/timeline" 'am_activity_launch_time|am_activity_fully_drawn|wm_on_resume_called')
SCREEN_EVENTS=$(cnt "$BASE/timeline" 'screen_toggled|power_screen_state|keyguard_')
ADB_COMMANDS=$(cnt "$BASE/timeline" 'adbd.*in ShellService:|adbd service requested')
ANR_EVENTS=$(cnt "$BASE/critical" 'am_anr|ANR in')
AVC_DENIED=$(cnt "$BASE/critical" 'avc: *denied')
CRASH_EVENTS=$(cat "$BASE/critical"/*.log "$BASE/crash"/*.log 2>/dev/null | grep -E 'FATAL EXCEPTION|Fatal signal|am_crash|tombstone' | sort -u | wc -l | tr -d ' ')
[ -z "$CRASH_EVENTS" ] && CRASH_EVENTS=0
TOTAL_KB=$(du -sk "$BASE" 2>/dev/null | awk '{print $1}')
[ -z "$TOTAL_KB" ] && TOTAL_KB=0
FILES=$(find "$BASE" -type f 2>/dev/null | wc -l | tr -d ' ')
STREAMS_ALIVE=$(grep -c '(alive)' "$BASE/status.txt" 2>/dev/null | tr -d ' ')
[ -z "$STREAMS_ALIVE" ] && STREAMS_ALIVE=0
DAEMON_PID=$(kv "$BASE/status.txt" daemon_pid)
BOOT_ID=$(kv "$BASE/status.txt" boot_id)
UPTIME=$(kv "$BASE/status.txt" uptime)
LAST_ISSUE=$(kv "$BASE/status.txt" last_issue | cut -c1-220)
VERSION=$(kv "$MODDIR/module.prop" version)

RUNNING=0
if [ -f "$BASE/state/export.running" ]; then
  EP=$(cat "$BASE/state/export.running" 2>/dev/null | tr -dc '0-9')
  if [ -n "$EP" ] && kill -0 "$EP" 2>/dev/null; then RUNNING=1; fi
fi
EXPORT_FILE="$BASE/state/last_export.txt"
EXP_PATH=$(kv "$EXPORT_FILE" path)
EXP_TIME=$(kv "$EXPORT_FILE" time)
EXP_SIZE_KB=$(kv "$EXPORT_FILE" size_kb)
EXP_FILES=$(kv "$EXPORT_FILE" files)
EXP_OK=$(kv "$EXPORT_FILE" ok)
EXP_MSG=$(kv "$EXPORT_FILE" message | cut -c1-220)

cat <<EOF
updated=$(date '+%Y-%m-%d %H:%M:%S')
version=$VERSION
base_public=/sdcard/CoCo_LOG
total_kb=$TOTAL_KB
files=$FILES
timeline_lines=$TL
errors_lines=$ER
critical_lines=$CRIT
crash_lines=$CRASH
kernel_lines=$KERNEL
anr_files=$ANR_FILES
freeze_files=$FREEZE_FILES
boot_files=$BOOT_FILES
proc_start=$PROC_START
proc_kill=$PROC_KILL
activity_launch=$ACT_LAUNCH
screen_events=$SCREEN_EVENTS
adb_commands=$ADB_COMMANDS
anr_events=$ANR_EVENTS
avc_denied=$AVC_DENIED
crash_events=$CRASH_EVENTS
streams_alive=$STREAMS_ALIVE
streams_total=9
daemon_pid=$DAEMON_PID
boot_id=$BOOT_ID
uptime=$UPTIME
last_issue=$LAST_ISSUE
export_running=$RUNNING
export_path=$EXP_PATH
export_time=$EXP_TIME
export_size_kb=$EXP_SIZE_KB
export_files=$EXP_FILES
export_ok=$EXP_OK
export_msg=$EXP_MSG
EOF
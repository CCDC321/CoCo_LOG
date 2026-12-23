#!/system/bin/sh
# CoCo_LOG v2.2.1 全场景诊断日志守护（Magisk / KernelSU 模块，id=coco_log）
# 日志目录：/sdcard/CoCo_LOG（实际 /data/media/0/CoCo_LOG）
# 设计：单实例、事件驱动常驻管道、按小时轮转、硬容量上限、断流指数退避、PSI 轻量轮询
export PATH=/system/bin:/system/xbin:/data/adb/magisk:/debug_ramdisk:$PATH
umask 000

MODDIR="${0%/*}"
[ "$MODDIR" = "$0" ] && MODDIR="."
MODDIR="$(cd "$MODDIR" 2>/dev/null && pwd)"
[ -f "$MODDIR/config.env" ] && . "$MODDIR/config.env"

BASE="${COCO_LOG_BASE:-/data/media/0/CoCo_LOG}"
TIMELINE_DIR="$BASE/timeline"
ERRORS_DIR="$BASE/errors"
CRITICAL_DIR="$BASE/critical"
CRASH_DIR="$BASE/crash"
KERNEL_DIR="$BASE/kernel"
ANR_DIR="$BASE/anr"
FREEZE_DIR="$BASE/freeze"
BOOT_DIR="$BASE/boot"
DAEMON_DIR="$BASE/daemon"
STATE_DIR="$BASE/state"
PID_DIR="$STATE_DIR/pids"

TIMELINE_KB="${COCO_LOG_TIMELINE_KB:-12288}"
ERRORS_KB="${COCO_LOG_ERRORS_KB:-24576}"
CRITICAL_KB="${COCO_LOG_CRITICAL_KB:-16384}"
CRASH_KB="${COCO_LOG_CRASH_KB:-12288}"
KERNEL_KB="${COCO_LOG_KERNEL_KB:-16384}"
ANR_KB="${COCO_LOG_ANR_KB:-16384}"
FREEZE_KB="${COCO_LOG_FREEZE_KB:-24576}"
BOOT_KB="${COCO_LOG_BOOT_KB:-4096}"
DAEMON_KB="${COCO_LOG_DAEMON_KB:-2048}"

HOUR_TL_B="${COCO_LOG_HOUR_TIMELINE_B:-2097152}"
HOUR_ERR_B="${COCO_LOG_HOUR_ERRORS_B:-4194304}"
HOUR_CRIT_B="${COCO_LOG_HOUR_CRITICAL_B:-4194304}"
HOUR_CRASH_B="${COCO_LOG_HOUR_CRASH_B:-4194304}"
HOUR_KERNEL_B="${COCO_LOG_HOUR_KERNEL_B:-4194304}"
RATE_TOTAL="${COCO_LOG_RATE_TOTAL:-400}"

PSI_SEC="${COCO_LOG_PSI_SEC:-15}"
PSI_AVG10="${COCO_LOG_PSI_AVG10:-40}"
PSI_URGENT="${COCO_LOG_PSI_URGENT:-70}"
PSI_COOLDOWN="${COCO_LOG_PSI_COOLDOWN:-300}"

HEARTBEAT_SEC="${COCO_LOG_HEARTBEAT_SEC:-60}"
CLEANUP_SEC="${COCO_LOG_CLEANUP_SEC:-300}"
KEEP_DAYS="${COCO_LOG_KEEP_DAYS:-14}"

mkdir -p "$TIMELINE_DIR" "$ERRORS_DIR" "$CRITICAL_DIR" "$CRASH_DIR" "$KERNEL_DIR" \
         "$ANR_DIR" "$FREEZE_DIR" "$BOOT_DIR" "$DAEMON_DIR" "$STATE_DIR" "$PID_DIR"
chmod 0777 "$BASE" "$TIMELINE_DIR" "$ERRORS_DIR" "$CRITICAL_DIR" "$CRASH_DIR" "$KERNEL_DIR" \
           "$ANR_DIR" "$FREEZE_DIR" "$BOOT_DIR" "$DAEMON_DIR" "$STATE_DIR" "$PID_DIR" 2>/dev/null
[ -f "$MODDIR/README.txt" ] && cp -f "$MODDIR/README.txt" "$BASE/README.txt" 2>/dev/null

now() { date '+%Y-%m-%d %H:%M:%S'; }
COCO_VER="2.2.1"
[ -f "$MODDIR/module.prop" ] && COCO_VER="$(grep -m1 '^version=' "$MODDIR/module.prop" 2>/dev/null | cut -d= -f2- | tr -d '\r')"

log_action() {
  _tag="$1"; shift
  _msg="$*"
  _line="$(now) [$_tag] $_msg"
  _tf="$TIMELINE_DIR/$(date '+%Y-%m-%d_%H').log"
  printf '%s\n' "$_line" >> "$_tf" 2>/dev/null
  chmod 0666 "$_tf" 2>/dev/null
  printf '%s\n' "$_line" >> "$DAEMON_DIR/daemon.log" 2>/dev/null
  chmod 0666 "$DAEMON_DIR/daemon.log" 2>/dev/null
}

# 单实例检查：同一守护只跑一份
if [ -f "$STATE_DIR/daemon.pid" ]; then
  _old="$(cat "$STATE_DIR/daemon.pid" 2>/dev/null)"
  if [ -n "$_old" ] && [ "$_old" != "$$" ] && kill -0 "$_old" 2>/dev/null; then
    _cmd="$(tr '\0' ' ' < "/proc/$_old/cmdline" 2>/dev/null)"
    case "$_cmd" in
      *CoCo_LOGd.sh*) exit 0 ;;
    esac
  fi
fi
printf '%s\n' "$$" > "$STATE_DIR/daemon.pid"
chmod 0666 "$STATE_DIR/daemon.pid" 2>/dev/null

_sup_pids=""
cleanup_exit() {
  trap - TERM INT HUP
  for _p in $_sup_pids; do kill "$_p" 2>/dev/null; done
  for _f in "$PID_DIR"/*.pid "$PID_DIR"/*.sup.pid; do
    [ -f "$_f" ] || continue
    _p="$(cat "$_f" 2>/dev/null)"
    [ -n "$_p" ] && kill "$_p" 2>/dev/null
  done
  log_action DAEMON "stopped by signal"
  rm -f "$PID_DIR"/*.pid "$PID_DIR"/*.sup.pid "$STATE_DIR/daemon.pid" 2>/dev/null
  exit 0
}
trap cleanup_exit TERM INT HUP

# ---------------- 开机现场 ----------------
write_boot_snapshot() {
  _bf="$BOOT_DIR/boot_$(date '+%Y%m%d_%H%M%S').txt"
  {
    echo "===== CoCo_LOG boot snapshot $(now) ====="
    echo "--- identity"
    echo "boot_id=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)"
    echo "uptime=$(cat /proc/uptime 2>/dev/null)"
    echo "boot_reason=$(getprop sys.boot.reason 2>/dev/null)"
    echo "model=$(getprop ro.product.model 2>/dev/null) marketname=$(getprop ro.product.marketname 2>/dev/null)"
    echo "fingerprint=$(getprop ro.build.fingerprint 2>/dev/null)"
    echo "incremental=$(getprop ro.build.version.incremental 2>/dev/null)"
    echo "cust_incremental=$(getprop ro.miui.cust_incremental 2>/dev/null)"
    echo "slot=$(getprop ro.boot.slot_suffix 2>/dev/null)"
    echo "uname=$(uname -a 2>/dev/null)"
    echo "selinux=$(getenforce 2>/dev/null) ro.debuggable=$(getprop ro.debuggable 2>/dev/null) ro.adb.secure=$(getprop ro.adb.secure 2>/dev/null)"
    echo "--- services"
    for _p in init.svc.yizhi_foldd init.svc.yizhi_bkk init.svc.yizhi_bkk_guard init.svc.coco_tune; do
      echo "$_p=$(getprop $_p 2>/dev/null)"
    done
    echo "--- root/modules"
    if [ -x /debug_ramdisk/magisk ]; then
      echo "magisk=$(/debug_ramdisk/magisk -V 2>&1 | head -n 1)"
    elif command -v magisk >/dev/null 2>&1; then
      echo "magisk=$(magisk -V 2>&1 | head -n 1)"
    else
      echo "magisk=not_found"
    fi
    ls -la /data/adb/modules 2>&1 | head -n 80
    for _d in /data/adb/modules/*; do
      [ -f "$_d/module.prop" ] || continue
      echo "## $_d"
      grep -E '^(id|name|version|disabled)=' "$_d/module.prop" 2>/dev/null
    done
    echo "--- settings"
    echo "notification_animation_style=$(settings get secure notification_animation_style 2>/dev/null)"
    echo "notification_light_pulse=$(settings get secure notification_light_pulse 2>/dev/null)"
    echo "ambient_enabled=$(settings get global ambient_enabled 2>/dev/null)"
    echo "lock_screen_show_notifications=$(settings get secure lock_screen_show_notifications 2>/dev/null)"
    echo "--- storage/memory"
    df -h /data /sdcard 2>/dev/null
    head -n 8 /proc/meminfo 2>/dev/null
    echo "loadavg=$(cat /proc/loadavg 2>/dev/null)"
    echo "--- psi"
    for _f in memory io cpu; do
      echo "## /proc/pressure/$_f"
      cat "/proc/pressure/$_f" 2>&1 | head -n 4
    done
    echo "--- battery/thermal"
    echo "battery_temp=$(cat /sys/class/power_supply/battery/temp 2>/dev/null)"
    for _z in /sys/class/thermal/thermal_zone*; do
      [ -d "$_z" ] || continue
      _t="$(cat "$_z/type" 2>/dev/null)"
      case "$_t" in
        battery|gpuss-0|cpuss-0|ddr|quiet_therm|socd|pm8550b_lite_tz)
          echo "thermal/$_t=$(cat "$_z/temp" 2>/dev/null)" ;;
      esac
    done
    echo "--- pstore/dropbox/anr"
    ls -la /sys/fs/pstore /data/system/dropbox /data/anr 2>&1 | head -n 80
    echo "--- crash buffer tail"
    logcat -b crash -d -v threadtime -t 120 2>&1
    echo "--- boot/error events tail"
    logcat -b events -d -v threadtime -t 500 2>&1 | grep -E 'am_anr|am_crash|am_watchdog|boot_progress|am_proc_died|am_kill' | tail -n 80
    echo "===== end boot snapshot ====="
  } > "$_bf" 2>&1
  chmod 0666 "$_bf" 2>/dev/null
}

# ---------------- 日志流 ----------------
run_events_stream() {
  _ts="$(date '+%Y-%m-%d_%H')"
  _tf="$TIMELINE_DIR/${_ts}.log"
  _cf="$CRITICAL_DIR/${_ts}.log"
  _last="$STATE_DIR/last_issue_events.txt"
  _trig="$STATE_DIR/anr_trigger"
  : >> "$_tf"; : >> "$_cf"; : >> "$_last"; : >> "$_trig"
  chmod 0666 "$_tf" "$_cf" "$_last" "$_trig" 2>/dev/null
  _tb0="$(wc -c < "$_tf" 2>/dev/null | tr -dc '0-9')"; [ -n "$_tb0" ] || _tb0=0
  _cb0="$(wc -c < "$_cf" 2>/dev/null | tr -dc '0-9')"; [ -n "$_cb0" ] || _cb0=0
  _since="$(date '+%m-%d %H:%M:%S.000')"
  timeout 3600 logcat -b events -T "$_since" -v threadtime 2>/dev/null | awk \
    -v tf="$_tf" -v cf="$_cf" -v last="$_last" -v trig="$_trig" \
    -v maxb="$HOUR_TL_B" -v maxc="$HOUR_CRIT_B" -v tb0="$_tb0" -v cb0="$_cb0" '
    BEGIN { tb=tb0+0; cb=cb0+0; drop=0; cdrop=0; }
    function mark(line) { print line > last; fflush(last); close(last); }
    function ondrop() { if (drop == 1) { print "# dropped_lines_start=1 (hour_cap, further drops suppressed)" >> tf; fflush(tf); } }
    function oncdrop() { if (cdrop == 1) { print "# dropped_lines_start=1 (hour_cap, further drops suppressed)" >> cf; fflush(cf); } }
    {
      tag=$6; sub(/:$/, "", tag);
      if (tag ~ /^(am_proc_start|am_proc_died|am_kill|am_anr|am_crash|am_watchdog|am_low_memory|am_activity_launch_time|am_activity_fully_drawn|am_focused_activity|am_on_resume_called|wm_on_resume_called|screen_toggled|power_screen_state|keyguard_|boot_progress)/) {
        if (tb + length($0) + 1 <= maxb) { print $0 >> tf; tb += length($0)+1; fflush(tf); } else { drop++; ondrop(); }
      }
      if (tag == "am_anr" || tag == "am_crash" || tag == "am_watchdog") {
        if (cb + length($0) + 1 <= maxc) { print $0 >> cf; cb += length($0)+1; fflush(cf); } else { cdrop++; oncdrop(); }
        mark($0);
        if (tag == "am_anr") { print $0 >> trig; fflush(trig); }
      }
    }
    END {
      if (drop > 0) { print "# dropped_lines=" drop " (hour_cap)" >> tf; fflush(tf); }
      if (cdrop > 0) { print "# dropped_lines=" cdrop " (hour_cap)" >> cf; fflush(cf); }
    }'
}

run_errors_stream() {
  _ts="$(date '+%Y-%m-%d_%H')"
  _ef="$ERRORS_DIR/${_ts}.log"
  _cf="$CRITICAL_DIR/${_ts}.log"
  _last="$STATE_DIR/last_issue_errors.txt"
  : >> "$_ef"; : >> "$_cf"; : >> "$_last"
  chmod 0666 "$_ef" "$_cf" "$_last" 2>/dev/null
  _eb0="$(wc -c < "$_ef" 2>/dev/null | tr -dc '0-9')"; [ -n "$_eb0" ] || _eb0=0
  _cb0="$(wc -c < "$_cf" 2>/dev/null | tr -dc '0-9')"; [ -n "$_cb0" ] || _cb0=0
  _since="$(date '+%m-%d %H:%M:%S.000')"
  timeout 3600 logcat -b main,system -T "$_since" -v threadtime '*:W' 2>/dev/null | awk \
    -v ef="$_ef" -v cf="$_cf" -v last="$_last" \
    -v maxb="$HOUR_ERR_B" -v maxc="$HOUR_CRIT_B" -v rt="$RATE_TOTAL" -v eb0="$_eb0" -v cb0="$_cb0" '
    BEGIN { eb=eb0+0; cb=cb0+0; drop=0; cdrop=0; rdrop=0; sec_track=""; sec_total=0; cursec=""; }
    function ondrop() { if (drop == 1) { print "# dropped_lines_start=1 (hour_cap_or_rate, further drops suppressed)" >> ef; fflush(ef); } }
    function oncdrop() { if (cdrop == 1) { print "# dropped_lines_start=1 (hour_cap, further drops suppressed)" >> cf; fflush(cf); } }
    {
      sec = substr($2,1,8);
      if (sec == "") sec = cursec;
      cursec = sec;
      if (sec != sec_track) { sec_track=sec; sec_total=0; }
      sec_total++;
      if (sec_total > rt) { rdrop++; drop++; ondrop(); next; }
      if (eb + length($0) + 1 <= maxb) { print $0 >> ef; eb += length($0)+1; fflush(ef); } else { drop++; ondrop(); }
      if ($0 ~ /FATAL EXCEPTION|Fatal signal|AndroidRuntime|Caused by:|ANR in |Watchdog|WATCHDOG|Out of memory|lowmemorykiller|lmkd.*(kill|Kill)|avc: *denied|Permission denied|Transaction failed|binder.*(failed|error)|SIGSEGV|SIGABRT|SIGKILL|tombstone|crash_dump|Soter|soter|FingerPrint|Fingerprint|fingerprint|Biometric|biometric|MIUIAod|MiuiAod|notification_animation|foldd|yizhi_fold|overheat|thermal.*(throttle|error|fail|trip)|Magisk|magisk|Zygisk|zygisk|I\/O error|f2fs.*[Ee]rror|SurfaceFlinger.*(error|failed)|BufferQueue.*(error|failed)|Wifi.*(fail|error|timeout)|WLAN.*(fail|error|timeout)|Bluetooth.*(fail|error|timeout)|Failed to start service|DeadSystemException|SystemServer.*(crash|error|fail)/) {
        if (cb + length($0) + 1 <= maxc) { print $0 >> cf; cb += length($0)+1; fflush(cf); } else { cdrop++; oncdrop(); }
        print $0 > last; fflush(last); close(last);
      }
    }
    END {
      if (drop > 0 || rdrop > 0) { print "# dropped_lines=" drop " rate_dropped=" rdrop " (hour_cap_or_rate)" >> ef; fflush(ef); }
      if (cdrop > 0) { print "# dropped_lines=" cdrop " (hour_cap)" >> cf; fflush(cf); }
    }'
}

run_crash_stream() {
  _ts="$(date '+%Y-%m-%d_%H')"
  _cf="$CRASH_DIR/${_ts}.log"
  _last="$STATE_DIR/last_issue_crash.txt"
  : >> "$_cf"; : >> "$_last"
  chmod 0666 "$_cf" "$_last" 2>/dev/null
  _cb0="$(wc -c < "$_cf" 2>/dev/null | tr -dc '0-9')"; [ -n "$_cb0" ] || _cb0=0
  _since="$(date '+%m-%d %H:%M:%S.000')"
  timeout 3600 logcat -b crash -T "$_since" -v threadtime 2>/dev/null | awk \
    -v cf="$_cf" -v last="$_last" -v maxb="$HOUR_CRASH_B" -v cb0="$_cb0" '
    BEGIN { cb=cb0+0; drop=0; }
    function ondrop() { if (drop == 1) { print "# dropped_lines_start=1 (hour_cap, further drops suppressed)" >> cf; fflush(cf); } }
    {
      if (cb + length($0) + 1 <= maxb) { print $0 >> cf; cb += length($0)+1; fflush(cf); } else { drop++; ondrop(); }
      if ($0 ~ /FATAL EXCEPTION|Fatal signal|Caused by:|backtrace:|signal [0-9]+|SIGSEGV|SIGABRT|SIGKILL/) {
        print $0 > last; fflush(last); close(last);
      }
    }
    END { if (drop > 0) { print "# dropped_lines=" drop " (hour_cap)" >> cf; fflush(cf); } }'
}

run_kernel_stream() {
  _ts="$(date '+%Y-%m-%d_%H')"
  _kf="$KERNEL_DIR/${_ts}.log"
  _last="$STATE_DIR/last_issue_kernel.txt"
  : >> "$_kf"; : >> "$_last"
  chmod 0666 "$_kf" "$_last" 2>/dev/null
  _kb0="$(wc -c < "$_kf" 2>/dev/null | tr -dc '0-9')"; [ -n "$_kb0" ] || _kb0=0
  _since="$(date '+%m-%d %H:%M:%S.000')"
  timeout 3600 logcat -b kernel -T "$_since" -v threadtime 2>/dev/null | awk \
    -v kf="$_kf" -v last="$_last" -v maxb="$HOUR_KERNEL_B" -v kb0="$_kb0" '
    BEGIN { kb=kb0+0; drop=0; }
    function ondrop() { if (drop == 1) { print "# dropped_lines_start=1 (hour_cap, further drops suppressed)" >> kf; fflush(kf); } }
    /Oops|BUG:|WARNING:|watchdog|Watchdog|hung_task|blocked for more|Kernel panic|Unable to handle|Hardware name|Call trace|I\/O error|f2fs.*[Ee]rror|oom-kill|Killed process|Out of memory|soft lockup|overheat|thermal.*(trip|throttle)|SError|AER:/ {
      if (kb + length($0) + 1 <= maxb) { print $0 >> kf; kb += length($0)+1; fflush(kf); } else { drop++; ondrop(); }
      if ($0 ~ /Oops|BUG:|panic|watchdog|Watchdog|hung_task|blocked for more|soft lockup|SError|AER:/) {
        print $0 > last; fflush(last); close(last);
      }
    }
    END { if (drop > 0) { print "# dropped_lines=" drop " (hour_cap)" >> kf; fflush(kf); } }'
}

run_adbd_stream() {
  _ts="$(date '+%Y-%m-%d_%H')"
  _tf="$TIMELINE_DIR/${_ts}.log"
  : >> "$_tf"; chmod 0666 "$_tf" 2>/dev/null
  _tb0="$(wc -c < "$_tf" 2>/dev/null | tr -dc '0-9')"; [ -n "$_tb0" ] || _tb0=0
  _since="$(date '+%m-%d %H:%M:%S.000')"
  timeout 3600 logcat -b main -T "$_since" -v threadtime -s adbd:I 2>/dev/null | awk \
    -v tf="$_tf" -v maxb="$HOUR_TL_B" -v tb0="$_tb0" '
    BEGIN { tb=tb0+0; drop=0; }
    function ondrop() { if (drop == 1) { print "# adbd_dropped_lines_start=1 (hour_cap, further drops suppressed)" >> tf; fflush(tf); } }
    /adbd/ && /:/ {
      if (tb + length($0) + 1 <= maxb) { print $0 >> tf; tb += length($0)+1; fflush(tf); } else { drop++; ondrop(); }
    }
    END { if (drop > 0) { print "# adbd_dropped_lines=" drop " (hour_cap)" >> tf; fflush(tf); } }'
}

# ---------------- PSI 冻结哨兵 ----------------
capture_freeze() {
  _m="$1"; _i="$2"
  _sf="$FREEZE_DIR/freeze_$(date '+%Y%m%d_%H%M%S').log"
  {
    echo "===== CoCo_LOG FREEZE SNAPSHOT $(now) mem_avg10=${_m:-NA} io_avg10=${_i:-NA} ====="
    echo "--- /proc/pressure ---"
    for _f in memory io cpu; do echo "## $_f"; cat "/proc/pressure/$_f" 2>&1 | head -n 4; done
    echo "--- /proc/loadavg ---"
    cat /proc/loadavg 2>/dev/null
    echo "--- /proc/meminfo ---"
    cat /proc/meminfo 2>/dev/null | head -n 40
    echo "--- /proc/vmstat key ---"
    grep -E '^(pgscan|pgsteal|workingset|refault|allocstall|pgmajfault|nr_free_pages|nr_file_pages|nr_inactive_file|nr_active_file|nr_anon|oom_kill|compact_)' /proc/vmstat 2>/dev/null | head -n 80
    echo "--- lru_gen ---"
    for _f in /sys/kernel/mm/lru_gen/*; do [ -f "$_f" ] && echo "$_f=$(cat "$_f" 2>/dev/null)"; done
    echo "--- zram ---"
    echo "mem_used=$(cat /sys/block/zram0/mem_used 2>/dev/null) compr=$(cat /sys/block/zram0/compr_data_size 2>/dev/null) algorithm=$(cat /sys/block/zram0/comp_algorithm 2>/dev/null)"
    echo "--- top snapshot ---"
    timeout 5 top -b -n 1 2>/dev/null | head -n 40
    echo "--- loop devices ---"
    losetup -a 2>/dev/null | head -n 80
    echo "--- top blocked kworkers stack ---"
    for _p in $(ps -A -o PID,STAT,NAME 2>/dev/null | awk '$2 ~ /^[DR]/ && $3 ~ /^kworker/ {print $1}' | head -n 4); do
      echo "## pid=$_p"; tr '\0' ' ' < "/proc/$_p/comm" 2>/dev/null; echo
      cat "/proc/$_p/stack" 2>&1 | head -n 20
    done
    echo "--- D-state processes ---"
    ps -A -o PID,PPID,STAT,NAME 2>/dev/null | grep -E ' D| PID' | head -n 80
    echo "--- pstore/dropbox/anr ---"
    ls -la /sys/fs/pstore /data/system/dropbox /data/anr 2>&1 | head -n 60
    echo "--- crash buffer tail ---"
    logcat -b crash -d -v threadtime -t 80 2>/dev/null
    echo "--- recent critical events ---"
    logcat -b events -d -v threadtime -t 200 2>/dev/null | grep -E 'am_anr|am_crash|am_watchdog|am_kill|am_proc_died' | tail -n 60
    echo "===== end freeze snapshot ====="
  } > "$_sf" 2>&1
  chmod 0666 "$_sf" 2>/dev/null
  printf '%s snapshot=%s mem_avg10=%s io_avg10=%s\n' "$(now)" "$_sf" "${_m:-NA}" "${_i:-NA}" > "$STATE_DIR/last_issue_freeze.txt"
  chmod 0666 "$STATE_DIR/last_issue_freeze.txt" 2>/dev/null
  echo "$_sf"
}

run_psi_loop() {
  _hits=0
  _last=0
  while true; do
    sleep "$PSI_SEC"
    _mem="$(awk '/^some/{sub(/.*avg10=/,""); sub(/ .*/,""); print; exit}' /proc/pressure/memory 2>/dev/null)"
    _io="$(awk '/^some/{sub(/.*avg10=/,""); sub(/ .*/,""); print; exit}' /proc/pressure/io 2>/dev/null)"
    if [ -z "$_mem" ] && [ -z "$_io" ]; then
      sleep 60
      continue
    fi
    _trig="$(awk -v m="${_mem:-0}" -v i="${_io:-0}" -v t="$PSI_AVG10" -v u="$PSI_URGENT" 'BEGIN{m+=0;i+=0;if(m>=u||i>=u)print "urgent";else if(m>=t||i>=t)print "soft";else print "0"}')"
    if [ "$_trig" = "urgent" ] || { [ "$_trig" = "soft" ] && [ "$_hits" -ge 1 ]; }; then
      _nowsec="$(date +%s)"
      if [ $((_nowsec - _last)) -ge "$PSI_COOLDOWN" ]; then
        _sf="$(capture_freeze "$_mem" "$_io")"
        _last="$_nowsec"
        _hits=0
        log_action FREEZE "PSI_HIGH mem_avg10=${_mem:-NA} io_avg10=${_io:-NA} snapshot=$_sf"
      fi
    elif [ "$_trig" = "soft" ]; then
      _hits=$((_hits + 1))
    else
      _hits=0
    fi
  done
}

# ---------------- ANR trace 复制守护 ----------------
run_anr_watch() {
  while true; do
    sleep 3
    [ -s "$STATE_DIR/anr_trigger" ] || continue
    _line="$(tail -n 1 "$STATE_DIR/anr_trigger" 2>/dev/null)"
    : > "$STATE_DIR/anr_trigger" 2>/dev/null
    _tr="$(ls -t /data/anr/anr_* 2>/dev/null | head -n 1)"
    if [ -n "$_tr" ] && [ -f "$_tr" ]; then
      _dst="$ANR_DIR/anr_$(date '+%Y%m%d_%H%M%S')_$$.txt"
      _sz="$(wc -c < "$_tr" 2>/dev/null)"
      case "$_sz" in ''|*[!0-9]*) _sz=0 ;; esac
      if [ "$_sz" -gt 8388608 ]; then
        tail -c 8388608 "$_tr" > "$_dst" 2>/dev/null
      else
        cp "$_tr" "$_dst" 2>/dev/null
      fi
      chmod 0666 "$_dst" 2>/dev/null
      printf '%s copied=%s src=%s size=%s trigger=%s\n' "$(now)" "$_dst" "$_tr" "$_sz" "$_line" > "$STATE_DIR/last_issue_anr.txt"
      chmod 0666 "$STATE_DIR/last_issue_anr.txt" 2>/dev/null
      log_action ANR_TRACE "copied $_tr -> $_dst"
    else
      printf '%s no_anr_trace trigger=%s\n' "$(now)" "$_line" > "$STATE_DIR/last_issue_anr.txt"
      chmod 0666 "$STATE_DIR/last_issue_anr.txt" 2>/dev/null
      log_action ANR_TRACE "triggered but no /data/anr/anr_* readable: $_line"
    fi
  done
}

# ---------------- 状态 / 大小 / 清理 ----------------
dir_kb() {
  du -sk "$1" 2>/dev/null | awk '{print $1}'
}

write_size_file() {
  _tot="$(dir_kb "$BASE")"
  _tmp="$STATE_DIR/size.tmp.$$"
  {
    echo "size_kb_total=${_tot:-NA}"
    echo "size_kb_timeline=$(dir_kb "$TIMELINE_DIR")"
    echo "size_kb_errors=$(dir_kb "$ERRORS_DIR")"
    echo "size_kb_critical=$(dir_kb "$CRITICAL_DIR")"
    echo "size_kb_crash=$(dir_kb "$CRASH_DIR")"
    echo "size_kb_kernel=$(dir_kb "$KERNEL_DIR")"
    echo "size_kb_anr=$(dir_kb "$ANR_DIR")"
    echo "size_kb_freeze=$(dir_kb "$FREEZE_DIR")"
    echo "size_kb_boot=$(dir_kb "$BOOT_DIR")"
    echo "size_kb_daemon=$(dir_kb "$DAEMON_DIR")"
    echo "size_updated=$(now)"
  } > "$_tmp" 2>/dev/null
  chmod 0666 "$_tmp" 2>/dev/null
  mv -f "$_tmp" "$STATE_DIR/size.txt" 2>/dev/null
}

write_status() {
  _tmp="$STATE_DIR/status.tmp.$$"
  _li_file=""
  _li=""
  for _f in $(ls -1t "$STATE_DIR"/last_issue_*.txt 2>/dev/null); do
    [ -s "$_f" ] || continue
    _li_file="$_f"
    _li="$(tail -n 1 "$_f" 2>/dev/null)"
    break
  done
  _mem="$(awk '/^some/{sub(/.*avg10=/,""); sub(/ .*/,""); print; exit}' /proc/pressure/memory 2>/dev/null)"
  _io="$(awk '/^some/{sub(/.*avg10=/,""); sub(/ .*/,""); print; exit}' /proc/pressure/io 2>/dev/null)"
  _avail="$(awk '/^MemAvailable:/{print $2}' /proc/meminfo 2>/dev/null)"
  _bat="$(cat /sys/class/power_supply/battery/temp 2>/dev/null)"
  _boot="$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)"
  _up="$(cut -d' ' -f1 /proc/uptime 2>/dev/null)"
  {
    echo "CoCo_LOG $COCO_VER status @ $(now)"
    echo "base=$BASE"
    echo "daemon_pid=$$"
    echo "boot_id=$_boot"
    echo "uptime=${_up:-NA}s"
    echo "loadavg=$(cat /proc/loadavg 2>/dev/null)"
    echo "mem_available_kb=${_avail:-NA}"
    echo "psi_memory_avg10=${_mem:-NA} psi_io_avg10=${_io:-NA}"
    echo "battery_temp=${_bat:-NA}"
    echo "last_issue_file=${_li_file:-none}"
    echo "last_issue=${_li:-none}"
    echo "--- streams"
    for _f in "$PID_DIR"/*.sup.pid; do
      [ -f "$_f" ] || continue
      _n="$(basename "$_f" .sup.pid)"
      _p="$(cat "$_f" 2>/dev/null)"
      if [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null; then
        echo "  $_n=${_p}(alive)"
      else
        echo "  $_n=${_p:-NA}(dead)"
      fi
    done
    echo "--- caps_kb"
    echo "  timeline=$TIMELINE_KB errors=$ERRORS_KB critical=$CRITICAL_KB crash=$CRASH_KB kernel=$KERNEL_KB anr=$ANR_KB freeze=$FREEZE_KB boot=$BOOT_KB daemon=$DAEMON_KB"
    echo "--- usage"
    [ -f "$STATE_DIR/size.txt" ] && cat "$STATE_DIR/size.txt"
  } > "$_tmp" 2>/dev/null
  chmod 0666 "$_tmp" 2>/dev/null
  mv -f "$_tmp" "$BASE/status.txt" 2>/dev/null
  chmod 0666 "$BASE/status.txt" 2>/dev/null
}

run_heartbeat_loop() {
  write_status
  while true; do
    sleep "$HEARTBEAT_SEC"
    write_size_file
    write_status
  done
}

prune_dir() {
  _d="$1"; _max="$2"; _loops=0
  [ -d "$_d" ] || return 0
  find "$_d" -type f -mtime +"$KEEP_DAYS" -delete 2>/dev/null
  while [ "$_loops" -lt 200 ]; do
    _cur="$(du -sk "$_d" 2>/dev/null | awk '{print $1}')"
    case "$_cur" in ''|*[!0-9]*) _cur=0 ;; esac
    [ "$_cur" -le "$_max" ] && return 0
    _newest="$(ls -1t "$_d" 2>/dev/null | head -n 1)"
    _oldest="$(ls -1t "$_d" 2>/dev/null | tail -n 1)"
    [ -z "$_oldest" ] && return 0
    [ "$_oldest" = "$_newest" ] && return 0
    rm -f "$_d/$_oldest" 2>/dev/null
    _loops=$((_loops + 1))
  done
}

run_cleanup_loop() {
  while true; do
    prune_dir "$TIMELINE_DIR" "$TIMELINE_KB"
    prune_dir "$ERRORS_DIR" "$ERRORS_KB"
    prune_dir "$CRITICAL_DIR" "$CRITICAL_KB"
    prune_dir "$CRASH_DIR" "$CRASH_KB"
    prune_dir "$KERNEL_DIR" "$KERNEL_KB"
    prune_dir "$ANR_DIR" "$ANR_KB"
    prune_dir "$FREEZE_DIR" "$FREEZE_KB"
    prune_dir "$BOOT_DIR" "$BOOT_KB"
    prune_dir "$DAEMON_DIR" "$DAEMON_KB"
    if [ -f "$STATE_DIR/anr_trigger" ]; then
      _tsz="$(wc -c < "$STATE_DIR/anr_trigger" 2>/dev/null)"
      case "$_tsz" in ''|*[!0-9]*) _tsz=0 ;; esac
      if [ "$_tsz" -gt 1048576 ]; then
        tail -n 100 "$STATE_DIR/anr_trigger" > "$STATE_DIR/anr_trigger.tmp" 2>/dev/null && mv -f "$STATE_DIR/anr_trigger.tmp" "$STATE_DIR/anr_trigger" 2>/dev/null
      fi
    fi
    find "$STATE_DIR" -maxdepth 1 -type f -name '*.tmp.*' -mtime +0 -delete 2>/dev/null
    write_size_file
    sleep "$CLEANUP_SEC"
  done
}

# ---------------- 监督器：断流指数退避，防死循环 ----------------
supervise_stream() {
  _n="$1"; shift
  _backoff=5
  while true; do
    _t0="$(date +%s)"
    "$@" &
    _child=$!
    printf '%s\n' "$_child" > "$PID_DIR/$_n.pid"
    wait "$_child"
    _rc=$?
    rm -f "$PID_DIR/$_n.pid"
    _t1="$(date +%s)"
    _dur=$((_t1 - _t0))
    if [ "$_dur" -ge 3500 ]; then
      _backoff=5
      sleep 1
      continue
    fi
    [ "$_dur" -ge 60 ] && _backoff=5
    printf '%s [SUPERVISOR] stream=%s exited rc=%s ran=%ss backoff=%ss\n' "$(now)" "$_n" "$_rc" "$_dur" "$_backoff" >> "$DAEMON_DIR/daemon.log"
    log_action STREAM "$_n exited rc=$_rc ran=${_dur}s backoff=${_backoff}s"
    sleep "$_backoff"
    _backoff=$((_backoff * 2))
    [ "$_backoff" -gt 60 ] && _backoff=60
  done
}

start_supervisor() {
  _n="$1"; shift
  supervise_stream "$_n" "$@" &
  _p=$!
  printf '%s\n' "$_p" > "$PID_DIR/$_n.sup.pid"
  _sup_pids="$_sup_pids $_p"
}

# ---------------- 启动 ----------------
write_boot_snapshot
log_action BOOT "CoCo_LOG $COCO_VER started pid=$$ kernel=$(uname -r 2>/dev/null) boot_id=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)"

start_supervisor cleanup run_cleanup_loop
start_supervisor heartbeat run_heartbeat_loop
start_supervisor psi run_psi_loop
start_supervisor anrwatch run_anr_watch
start_supervisor events run_events_stream
start_supervisor errors run_errors_stream
start_supervisor crash run_crash_stream
start_supervisor kernel run_kernel_stream
start_supervisor adbd run_adbd_stream

wait
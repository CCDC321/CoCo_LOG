CoCo_LOG v2.2.2 —— 全场景诊断日志模块（Magisk / KernelSU 通用）

一、日志根目录
  /sdcard/CoCo_LOG                  （内部存储根目录，文件管理器直接可见；adb pull /sdcard/CoCo_LOG）
  ├─ README.txt                     本说明
  ├─ status.txt                     守护心跳、各流存活、PSI/内存/温度、最近异常、总占用
  ├─ timeline/YYYY-MM-DD_HH.log     操作时间线：开机、亮灭屏、锁屏、应用启动/前台切换/进程起停、
  │                                 进程查杀、ANR/崩溃/Watchdog、ADB shell 命令等
  ├─ errors/YYYY-MM-DD_HH.log       main/system 缓冲的全部 W/E/F 原始行（保留完整包名/路径，便于复现）
  ├─ critical/YYYY-MM-DD_HH.log     命中的高价值异常原始行（Soter/指纹/折叠/AOD/权限/崩溃/ANR/网络等）
  ├─ crash/YYYY-MM-DD_HH.log        crash 缓冲原始全文（Java 崩溃、native tombstone 栈）
  ├─ kernel/YYYY-MM-DD_HH.log       内核异常（logcat kernel 缓冲有输出时：Oops/BUG/watchdog/hung 等）
  ├─ anr/anr_*.txt                  ANR 触发时自动复制的最新 /data/anr trace（单份上限 8MB）
  ├─ freeze/freeze_*.log            PSI 连续偏高或陡高时抓取的卡顿/冻结现场
  ├─ boot/boot_*.txt                每次开机现场（版本/内核/Root/模块/关键设置/存储/内存/温度/crash 尾）
  ├─ daemon/daemon.log             守护自身事件与子流异常退避记录；service.out 为启动标准输出
  ├─ state/                         运行状态（pid、last_issue_*.txt、size.txt 等，极小）
  └─ legacy_v1/                     从旧版 /sdcard/coco_log 自动迁移过来的旧日志（不自动删除）

二、抓取与去隐私口径
  - 本地日志不做账号、路径、包名脱敏，保留原始细节用于复现问题；对外分享前请自行按需删减。
  - 崩溃/ANR/内核异常不再按签名压缩堆栈，原始行全部按小时落盘；同一问题反复触发会连续记录。
  - 操作时间线从 events 缓冲提取：am_proc_start/am_proc_died/am_kill/am_anr/am_crash/am_watchdog/
    am_low_memory/am_activity_launch_time/am_focused_activity/am_on_resume_called/
    screen_toggled/power_screen_state/keyguard_*/boot_progress，以及 adbd 标签（可看到 adb 执行了什么）。

三、容量上限（默认总量约 130MB 以内，可通过模块目录 config.env 调整后重启）
  - 单小时文件硬上限：timeline 2MB、errors/critical/crash/kernel 各 4MB；到小时边界自动换新文件。
  - 目录上限：timeline 12MB、errors 24MB、critical 16MB、crash 12MB、kernel 16MB、
    anr 16MB、freeze 24MB、boot 4MB、daemon 2MB；清理守护每 5 分钟删最旧文件。
  - 默认保留 14 天；超期先删。legacy_v1 旧证据不自动删，需要空间时请手动清理。
  - 每秒写入行数超限会丢弃并在文件尾记录 dropped_lines，避免刷屏拖累功耗。

四、防死循环 / 低功耗
  - 每个日志流是单条常驻 logcat/dmesg 管道，不每 2 秒重启进程；异常退出按 5→10→20→40→60 秒退避。
  - 每个流只保留一个实例，守护自身用 pid 文件防重复启动。
  - 正常每小时仅做一次超时轮转（间隔约 1 秒）；心跳 60 秒，清理 5 分钟，PSI 15 秒只读两个小文件。
  - PSI 文件不可读时自动降为 60 秒探测，不报错、不空转。
  - 高价值告警直接落盘并 fflush；冻结/ANR/崩溃现场逐条落盘，尽量保证重启前可见。

五、使用与关闭
  - 看当前状态：adb shell cat /sdcard/CoCo_LOG/status.txt
  - 拉取全部：adb pull /sdcard/CoCo_LOG
  - 改容量/周期：编辑 /data/adb/modules/coco_log/config.env 后重启手机。
  - 关闭/卸载：在 Magisk/KernelSU 管理器里移除模块并重启；或执行本模块 uninstall.sh 后重启。
  - 本模块依赖 root（Magisk/KernelSU）；非 root 环境无法读取 /data/adb 与系统日志。

六、Magisk / KernelSU / APatch 动作按钮一键导出（v2.2.0 优化）
  - 安装本模块后，Magisk App（v28.0 及以上，Alpha 分支同样支持）的模块卡片左下角会出现
    「动作 / Action」按钮（带播放三角图标）；点击即由 Magisk 以 root 运行模块根目录 action.sh。
    KernelSU（含 Next/同类支持 action.sh 的管理器）与 APatch 模块卡片的运行/动作按钮同样执行 action.sh。
  - 作用：把当前 /sdcard/CoCo_LOG 已抓到的全部日志和状态文件复制为临时快照，补充导出时统计摘要，
    使用 tar + gzip -1（最快档）压缩，输出到内部存储根目录：
      /sdcard/YYYYMMDD_HHMMSS_诊断日志.tar.gz
    （时间取点击时的系统本地时间；同名已存在时自动加 _2、_3。压缩包内含 export_info.txt 与 CoCo_LOG/ 全目录）
  - v2.2.0：脚本结束前明确打印“结束时间 / [完成] 诊断日志已压缩完成 / 文件位置 / 大小 / 条目数”，
    并尝试通过 `cmd notification post` 发一条系统通知提示压缩包位置；复制/打包/压缩均加 120 秒超时防假死，
    不再对压缩包做整包二次解压统计，KSU/APatch busybox PATH 已兼容。
  - 同时把本次导出结果记录到 /sdcard/CoCo_LOG/state/last_export.txt（不进本次压缩包，留给 WebUI/下次导出查看）。
  - 单实例锁防止连点重复打包；临时快照用完即删，不额外常驻进程、不改变抓取容量与功耗。
  - 输出/失败信息直接显示在管理器的动作控制台里；没有导出时不会自动启动任何压缩。

七、KernelSU WebUI 卡片与统计（v2.2.0）
  - 模块内新增 webroot/index.html；KernelSU 管理器（支持 WebUI 的版本）会在模块卡片显示入口，
    点开就是 CoCo_LOG 的卡片页面（KernelSU Next / 带 WebUI 的 KSU 管理器同样识别 webroot/index.html）。
  - 页面通过 KernelSU JS API 只读执行 CoCo_LOG_stats.sh，显示：守护流存活、总占用/容量预算、
    操作时间线行数、错误/警告行数、高价值异常行数、崩溃日志行数、内核异常行数，以及进程启动、
    Activity 启动、亮灭屏/锁屏、ADB 命令、进程被杀/低内存、ANR 事件、AVC 权限拒绝、崩溃特征、
    ANR/冻结/开机快照文件数、最近一条异常摘要和最近一次导出记录。
  - 页面上也有「整合压缩当前日志」按钮，调用同一个 CoCo_LOG_export.sh，生成同名规则压缩包到 /sdcard；
    打开页面时刷新一次，之后 30 秒自动刷新（页面隐藏时不刷），不改动抓取守护。
  - Magisk 没有 WebUI 入口，但模块卡片动作按钮可用；两条导出路径共用同一脚本与导出锁。

开源仓库与更新：https://github.com/CCDC321/CoCo_LOG
KernelSU / Magisk 管理器模块卡片支持根据 updateJson 检查更新并一键下载安装。

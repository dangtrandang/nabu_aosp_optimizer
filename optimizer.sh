#!/system/bin/sh
MODDIR="${0%/*}"
LOGFILE="$MODDIR/optimizer.log"
APP_RECORD="$MODDIR/optimized_apps.txt"

DEVICE_MODEL=$(getprop ro.product.model)
DEVICE_CODENAME=$(getprop ro.product.device)
[ -z "$DEVICE_MODEL" ] && DEVICE_MODEL="Xiaomi Pad 5"
[ -z "$DEVICE_CODENAME" ] && DEVICE_CODENAME="nabu"

log() {
    local msg="[$(date '+%Y-%m-%d %H:%M:%S')] $1"
    echo "$msg" >> "$LOGFILE"
    echo "$1"
}

write_node() {
    local path="$1"
    local val="$2"
    if [ -w "$path" ]; then
        echo "$val" > "$path" 2>/dev/null
        return $?
    elif [ -e "$path" ]; then
        echo "$val" > "$path" 2>/dev/null
        return $?
    fi
    return 1
}

apply_display_settings() {
    log "--> Dang ap dung cai dat hien thi (tat Window Blur, khoa 120Hz, anim 0.75x, xoa disable_hw_overlays_apps)..."
    if command -v settings >/dev/null 2>&1; then
        if settings put global disable_window_blurs 1 >/dev/null 2>&1; then
            log "  [OK] global disable_window_blurs=1"
        else
            log "  [WARN] Khong ghi duoc disable_window_blurs (settings chua san sang)"
        fi

        if settings put system min_refresh_rate 120 >/dev/null 2>&1 && \
           settings put system peak_refresh_rate 120 >/dev/null 2>&1; then
            log "  [OK] system min/peak_refresh_rate=120/120"
        else
            log "  [WARN] Khong ghi duoc refresh_rate"
        fi

        if settings put global window_animation_scale 0.75 >/dev/null 2>&1 && \
           settings put global transition_animation_scale 0.75 >/dev/null 2>&1 && \
           settings put global animator_duration_scale 0.75 >/dev/null 2>&1; then
            log "  [OK] global anim_scale=0.75/0.75/0.75"
        else
            log "  [WARN] Khong ghi duoc animation_scale"
        fi

        # Disable heavy Lunaris/Axion SystemUI eye-candy (only on Lunaris)
        if [ -n "$(getprop ro.lunaris.display.version)" ]; then
            if settings put secure ax_dynamic_bar_enabled 0 >/dev/null 2>&1 && \
               settings put secure ax_dynamic_bar_keyguard_enabled 0 >/dev/null 2>&1 && \
               settings put system status_bar_custom_header 0 >/dev/null 2>&1 && \
               settings put secure lockscreen_pulse_enabled 0 >/dev/null 2>&1 && \
               settings put secure media_squiggle_animation 0 >/dev/null 2>&1 && \
               settings put system charging_animation 0 >/dev/null 2>&1; then
                log "  [OK] Lunaris SystemUI heavy effects disabled (DynamicBar/Header/Pulse/Squiggle/ChargingAnim)"
            else
                log "  [WARN] Khong ghi duoc mot so setting SystemUI"
            fi
        fi

        local cur_apps
        cur_apps=$(settings get secure disable_hw_overlays_apps 2>/dev/null)
        if [ -n "$cur_apps" ] && [ "$cur_apps" != "null" ]; then
            settings delete secure disable_hw_overlays_apps >/dev/null 2>&1
            log "  [OK] Cleared secure disable_hw_overlays_apps (was: $cur_apps)"
        fi
    fi
}

apply_kernel() {
    log "--> Dang toi uu Kernel EAS, ZRAM, UFS & Network ($DEVICE_MODEL - $DEVICE_CODENAME)..."

    # 1. Scheduler (schedtune + EAS migration thresholds, kernel 4.14)
    if write_node /dev/stune/top-app/schedtune.prefer_idle 1; then
        log "  [OK] top-app/schedtune.prefer_idle=1"
    fi
    if write_node /dev/stune/top-app/schedtune.boost 5; then
        log "  [OK] top-app/schedtune.boost=5"
    fi
    if write_node /dev/stune/foreground/schedtune.prefer_idle 1; then
        log "  [OK] foreground/schedtune.prefer_idle=1"
    fi
    # Write downmigrate BEFORE upmigrate so kernel constraint (down <= up) is satisfied
    if write_node /proc/sys/kernel/sched_downmigrate "65 75"; then
        log "  [OK] sched_downmigrate=65 75"
    fi
    if write_node /proc/sys/kernel/sched_upmigrate "80 85"; then
        log "  [OK] sched_upmigrate=80 85"
    fi

    # 2. ZRAM & VM (6GB RAM + LZ4 ZRAM)
    if write_node /proc/sys/vm/page-cluster 0; then
        log "  [OK] vm.page-cluster=0"
    fi
    if write_node /proc/sys/vm/swappiness 60; then
        log "  [OK] vm.swappiness=60"
    fi
    if write_node /proc/sys/vm/vfs_cache_pressure 60; then
        log "  [OK] vm.vfs_cache_pressure=60"
    fi
    if write_node /proc/sys/vm/watermark_scale_factor 30; then
        log "  [OK] vm.watermark_scale_factor=30"
    fi

    # 3. UFS Storage (sd*)
    local ufs_ra=0
    for b in /sys/block/sd*/queue/read_ahead_kb; do
        if [ -f "$b" ]; then
            echo 128 > "$b" 2>/dev/null && ufs_ra=$((ufs_ra + 1))
        fi
    done
    local ufs_sched=0
    for s in /sys/block/sd*/queue/scheduler; do
        if [ -f "$s" ] && grep -q "noop" "$s"; then
            echo noop > "$s" 2>/dev/null && ufs_sched=$((ufs_sched + 1))
        fi
    done
    for b in /sys/block/sd*/queue/rq_affinity; do
        [ -f "$b" ] && echo 1 > "$b" 2>/dev/null
    done
    for b in /sys/block/sd*/queue/add_random; do
        [ -f "$b" ] && echo 0 > "$b" 2>/dev/null
    done
    for b in /sys/block/sd*/queue/iostats; do
        [ -f "$b" ] && echo 0 > "$b" 2>/dev/null
    done
    log "  [OK] UFS: read_ahead_kb=128 ($ufs_ra nodes), scheduler=noop ($ufs_sched nodes), rq_affinity=1"

    # 4. Network & Disable background tracing
    if grep -q "bbr" /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null; then
        echo bbr > /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null
        log "  [OK] TCP Congestion: bbr"
    fi
    if write_node /proc/sys/net/ipv4/tcp_fastopen 3; then
        log "  [OK] TCP Fast Open: 3"
    fi
    setprop persist.traced.enable 0
    stop traced 2>/dev/null
    stop traced_probes 2>/dev/null
}

smart_dexopt() {
    log "--> Dang quet ung dung/game moi hoac vua cap nhat (Version-aware Smart DEXOpt)..."
    [ ! -f "$APP_RECORD" ] && touch "$APP_RECORD"

    local raw_games games
    raw_games=$(settings get system gamespace_game_list 2>/dev/null)
    games=""
    if [ -n "$raw_games" ] && [ "$raw_games" != "null" ]; then
        games=" $(echo "$raw_games" | tr ';,' '\n\n' | cut -d= -f1 | tr '\n' ' ') "
    fi

    local new_count=0
    local skip_count=0
    local line pkg vc mode cur_status entry
    local tmp_rec="$APP_RECORD.tmp"
    cp "$APP_RECORD" "$tmp_rec" 2>/dev/null || : > "$tmp_rec"

    while IFS= read -r line; do
        [ -z "$line" ] && continue
        pkg=$(echo "$line" | sed -n 's/^package:\([^ ]*\).*/\1/p')
        vc=$(echo "$line" | sed -n 's/.*versionCode:\([0-9]*\).*/\1/p')
        [ -z "$pkg" ] && continue
        [ -z "$vc" ] && vc="0"
        entry="${pkg}:${vc}"

        if grep -qx "$entry" "$tmp_rec" 2>/dev/null; then
            continue
        fi

        mode="speed-profile"
        case "$games" in
            *" $pkg "*) mode="speed" ;;
        esac

        cur_status=$(dumpsys package "$pkg" 2>/dev/null | grep -m 1 "status=" || true)
        if [ "$mode" = "speed" ] && echo "$cur_status" | grep -q "\[status=speed\]"; then
            grep -vE "^${pkg}(:|$)" "$tmp_rec" > "$tmp_rec.2" 2>/dev/null || : > "$tmp_rec.2"
            echo "$entry" >> "$tmp_rec.2"
            mv "$tmp_rec.2" "$tmp_rec"
            skip_count=$((skip_count + 1))
            continue
        elif [ "$mode" = "speed-profile" ] && echo "$cur_status" | grep -qE "\[status=(speed-profile|speed)\]"; then
            grep -vE "^${pkg}(:|$)" "$tmp_rec" > "$tmp_rec.2" 2>/dev/null || : > "$tmp_rec.2"
            echo "$entry" >> "$tmp_rec.2"
            mv "$tmp_rec.2" "$tmp_rec"
            skip_count=$((skip_count + 1))
            continue
        fi

        log "  [Bien dich:$mode] $pkg (vc=$vc)..."
        cmd package compile -m "$mode" -f "$pkg" >/dev/null 2>&1
        grep -vE "^${pkg}(:|$)" "$tmp_rec" > "$tmp_rec.2" 2>/dev/null || : > "$tmp_rec.2"
        echo "$entry" >> "$tmp_rec.2"
        mv "$tmp_rec.2" "$tmp_rec"
        new_count=$((new_count + 1))
    done <<EOF
$(pm list packages -3 --show-versioncode 2>/dev/null)
EOF

    sort -u "$tmp_rec" > "$APP_RECORD" 2>/dev/null
    rm -f "$tmp_rec" "$tmp_rec.2"

    if [ "$new_count" -gt 0 ]; then
        log "  [OK] Da bien dich xong $new_count ung dung/game moi hoac vua cap nhat (bo qua $skip_count da dat chuan)."
    else
        log "  [OK] Tat ca ung dung/game da o muc toi uu (bo qua $skip_count da dat chuan)."
    fi
}

ensure_watchdog() {
    local pidfile="$MODDIR/watchdog.pid"
    local wpid=""
    if [ -f "$pidfile" ]; then
        wpid=$(cat "$pidfile" 2>/dev/null)
        if [ -n "$wpid" ] && [ -d "/proc/$wpid" ] && \
           tr '\0' ' ' < "/proc/$wpid/cmdline" 2>/dev/null | grep -q "launcher_watchdog"; then
            log "  [OK] launcher_watchdog dang chay (pid=$wpid)"
            return 0
        fi
    fi

    if [ -f "$MODDIR/launcher_watchdog.sh" ]; then
        setsid sh "$MODDIR/launcher_watchdog.sh" >/dev/null 2>&1 < /dev/null &
        sleep 1
        wpid=$(cat "$pidfile" 2>/dev/null)
        if [ -n "$wpid" ] && [ -d "/proc/$wpid" ]; then
            log "  [OK] Da khoi dong launcher_watchdog (pid=$wpid)"
        else
            log "  [WARN] Khong xac nhan duoc launcher_watchdog PID"
        fi
    else
        log "  [WARN] Thieu launcher_watchdog.sh"
    fi
}

flush_launcher() {
    local old_pid
    old_pid=$(pidof com.android.launcher3 2>/dev/null)
    am force-stop com.android.launcher3 >/dev/null 2>&1
    am send-trim-memory com.android.systemui RUNNING_LOW >/dev/null 2>&1
    log "  [OK] Da xa Launcher3 (old pid=${old_pid:-none}) + trim SystemUI"
}

print_status() {
    echo "--- TRANG THAI HIEN TAI ($DEVICE_MODEL - $DEVICE_CODENAME) ---"
    echo "supports_background_blur = $(getprop ro.surface_flinger.supports_background_blur)"
    echo "custom.blur.enable       = $(getprop ro.custom.blur.enable)"
    echo "persist.sysui.disableBlur= $(getprop persist.sysui.disableBlur)"
    echo "disable_window_blurs     = $(settings get global disable_window_blurs 2>/dev/null)"
    echo "set_touch_timer_ms       = $(getprop ro.surface_flinger.set_touch_timer_ms)"
    echo "set_idle_timer_ms        = $(getprop ro.surface_flinger.set_idle_timer_ms)"
    echo "min_rr/peak_rr           = $(settings get system min_refresh_rate 2>/dev/null)/$(settings get system peak_refresh_rate 2>/dev/null)"
    echo "anim_scale (w/t/a)       = $(settings get global window_animation_scale 2>/dev/null)/$(settings get global transition_animation_scale 2>/dev/null)/$(settings get global animator_duration_scale 2>/dev/null)"
    echo "debug.sf.latch_unsignaled= $(getprop debug.sf.latch_unsignaled)"
    echo "debug.hwui.renderer      = $(getprop debug.hwui.renderer)"
    echo "persist.sys.ax_hwui_rend = $(getprop persist.sys.ax_hwui_renderer)"
    echo "debug.renderengine.back  = $(getprop debug.renderengine.backend)"
    echo "hwc.min.duration         = $(getprop debug.sf.hwc.min.duration)"
    echo "predict_hwc_strategy     = $(getprop debug.sf.predict_hwc_composition_strategy)"
    echo "enable_uffd_gc           = $(getprop ro.dalvik.vm.enable_uffd_gc)"
    echo "force_disable_uffd_gc    = $(getprop persist.device_config.runtime_native_boot.force_disable_uffd_gc)"
    echo "vendor.gralloc.dis_ubwc  = $(getprop vendor.gralloc.disable_ubwc)"
    echo "debug.gralloc.ubwc_dis   = $(getprop debug.gralloc.gfx_ubwc_disable)"
    echo "disable_hw_overlays_apps = $(settings get secure disable_hw_overlays_apps 2>/dev/null)"
    echo "top-app prefer_idle/boost= $(cat /dev/stune/top-app/schedtune.prefer_idle 2>/dev/null)/$(cat /dev/stune/top-app/schedtune.boost 2>/dev/null)"
    echo "fg prefer_idle           = $(cat /dev/stune/foreground/schedtune.prefer_idle 2>/dev/null)"
    echo "sched_upmigrate          = $(cat /proc/sys/kernel/sched_upmigrate 2>/dev/null)"
    echo "sched_downmigrate        = $(cat /proc/sys/kernel/sched_downmigrate 2>/dev/null)"
    echo "vm page-cluster/swap/vfs = $(cat /proc/sys/vm/page-cluster 2>/dev/null)/$(cat /proc/sys/vm/swappiness 2>/dev/null)/$(cat /proc/sys/vm/vfs_cache_pressure 2>/dev/null)"
    echo "vm watermark_scale_factor= $(cat /proc/sys/vm/watermark_scale_factor 2>/dev/null)"
    echo "sda read_ahead_kb        = $(cat /sys/block/sda/queue/read_ahead_kb 2>/dev/null)"
    echo "sda scheduler            = $(cat /sys/block/sda/queue/scheduler 2>/dev/null)"
    local wpid=""
    local wstate="STOPPED"
    if [ -f "$MODDIR/watchdog.pid" ]; then
        wpid=$(cat "$MODDIR/watchdog.pid" 2>/dev/null)
        if [ -n "$wpid" ] && [ -d "/proc/$wpid" ] && \
           tr '\0' ' ' < "/proc/$wpid/cmdline" 2>/dev/null | grep -q "launcher_watchdog"; then
            wstate="RUNNING (pid=$wpid)"
        fi
    fi
    echo "launcher_watchdog        = $wstate"
    echo "launcher3_pid            = $(pidof com.android.launcher3 2>/dev/null)"
    echo "system_server_egl_kb     = $(dumpsys meminfo system_server 2>/dev/null | awk '/EGL mtrack/{print $3; exit}')"
    local wl
    wl=$(dumpsys deviceidle whitelist 2>/dev/null | awk -F, '/^user,/{print $2}' | paste -sd, -)
    echo "unrestricted_whitelist   = ${wl:-none}"
    local rc=0 rlist="none"
    if [ -f "$MODDIR/restricted_apps.txt" ]; then
        rc=$(grep -c '[^[:space:]]' "$MODDIR/restricted_apps.txt" 2>/dev/null)
        [ -z "$rc" ] && rc=0
        if [ "$rc" -gt 0 ]; then
            rlist=$(tr '\n' ' ' < "$MODDIR/restricted_apps.txt")
        fi
    fi
    echo "auto_restricted_apps($rc) = $rlist"
    if [ -f "$MODDIR/watchdog.log" ]; then
        echo "--- RECENT WATCHDOG LOG ---"
        tail -n 8 "$MODDIR/watchdog.log"
    fi
}

case "$1" in
    boot)
        echo "=== KHOI DONG NABU AOSP 16 OPTIMIZER v1.5.1 ($DEVICE_MODEL - $DEVICE_CODENAME) ===" >> "$LOGFILE"
        apply_display_settings
        apply_kernel
        if [ ! -f "$APP_RECORD" ]; then
            pm list packages -3 --show-versioncode 2>/dev/null | sed -n 's/^package:\([^ ]*\) versionCode:\([0-9]*\).*/\1:\2/p' > "$APP_RECORD"
        fi
        ensure_watchdog
        log "=== NAP THANH CONG (watchdog: auto-sleep 30s + xa Launcher3 4h + auto-dexopt sac/tat man) ==="
        ;;
    scan|manual)
        apply_display_settings
        apply_kernel
        smart_dexopt
        flush_launcher
        ensure_watchdog
        print_status
        ;;
    dexopt)
        smart_dexopt
        ;;
    flush)
        flush_launcher
        ensure_watchdog
        ;;
    sleep)
        sh "$MODDIR/launcher_watchdog.sh" sweep
        ;;
    status)
        print_status
        ;;
    *)
        apply_display_settings
        apply_kernel
        smart_dexopt
        flush_launcher
        ensure_watchdog
        print_status
        ;;
esac

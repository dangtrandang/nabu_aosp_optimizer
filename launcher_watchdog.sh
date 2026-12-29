#!/system/bin/sh
MODDIR="${0%/*}"
PIDFILE="$MODDIR/watchdog.pid"
LOGFILE="$MODDIR/watchdog.log"
STATEFILE="$MODDIR/restricted_apps.txt"
LAST_SWEEP_FILE="$MODDIR/.last_sweep"
LAST_LAUNCHER_FILE="$MODDIR/.last_launcher"
LAST_DEXOPT_FILE="$MODDIR/.last_dexopt"

SCREEN_OFF_DELAY=30
MIN_SLEEP_SWEEP_GAP=300
LAUNCHER_INTERVAL=14400
DEXOPT_INTERVAL=86400
BUCKET_THRESHOLD=30

wlog() {
    local msg="[$(date '+%Y-%m-%d %H:%M:%S')] $1"
    echo "$msg" >> "$LOGFILE"
    if [ -f "$LOGFILE" ]; then
        local lines
        lines=$(wc -l < "$LOGFILE" 2>/dev/null)
        if [ -n "$lines" ] && [ "$lines" -gt 120 ]; then
            tail -n 80 "$LOGFILE" > "$LOGFILE.tmp" 2>/dev/null && mv "$LOGFILE.tmp" "$LOGFILE"
        fi
    fi
}

is_screen_off() {
    local bl=""
    if [ -r /sys/class/backlight/panel0-backlight/brightness ]; then
        bl=$(cat /sys/class/backlight/panel0-backlight/brightness 2>/dev/null)
    elif [ -r /sys/class/backlight/1-0011/brightness ]; then
        bl=$(cat /sys/class/backlight/1-0011/brightness 2>/dev/null)
    fi

    if [ -n "$bl" ] && [ "$bl" != "0" ]; then
        return 1
    fi

    if dumpsys power 2>/dev/null | grep -qE "mWakefulness=(Asleep|Dozing)"; then
        return 0
    fi
    return 1
}

get_protected_pkgs() {
    # 1. Native Android Battery "Unrestricted" whitelist
    dumpsys deviceidle whitelist 2>/dev/null | awk -F, '/^user,/{print $2}'

    # 2. Active default keyboard (IME)
    local ime
    ime=$(settings get secure default_input_method 2>/dev/null | cut -d/ -f1)
    [ -n "$ime" ] && [ "$ime" != "null" ] && echo "$ime"

    # 3. Core essentials (root, backup, launcher, tablet hardware, video/gms)
    for e in \
        com.rifsxd.ksunext \
        me.weishu.kernelsu \
        com.topjohnwu.magisk \
        com.machiav3lli.backup \
        com.nabu.videoenhancement \
        app.revanced.android.gms \
        com.google.android.gms \
        com.android.vending \
        com.android.launcher3 \
        io.chaldeaprjkt.gamespace \
        com.harshit.nabuextensions; do
        echo "$e"
    done

    # 4. Active audio playback processes
    local apids apid pkg
    apids=$(dumpsys audio 2>/dev/null | awk '/AudioPlaybackConfiguration/ && /state:started/{for(i=1;i<=NF;i++) if($i~/^u\/pid:/){split($i,a,"/"); print a[3]}}')
    for apid in $apids; do
        if [ -r "/proc/$apid/cmdline" ]; then
            pkg=$(tr '\0' '\n' < "/proc/$apid/cmdline" 2>/dev/null | head -n 1 | cut -d: -f1)
            [ -n "$pkg" ] && echo "$pkg"
        fi
    done

    # 5. Active VPN owner UID
    local vuids vuid
    vuids=$(dumpsys connectivity 2>/dev/null | awk '/Transports:.*VPN/{for(i=1;i<=NF;i++) if($i=="OwnerUid:"){print $(i+1)}}')
    for vuid in $vuids; do
        pm list packages -U 2>/dev/null | awk -v u="uid:$vuid" '$0 ~ u {sub(/^package:/,"",$1); print $1}'
    done
}

restrict_pkg() {
    local pkg="$1"
    cmd appops set "$pkg" RUN_IN_BACKGROUND ignore >/dev/null 2>&1
    cmd appops set "$pkg" RUN_ANY_IN_BACKGROUND ignore >/dev/null 2>&1
    cmd appops set "$pkg" BOOT_COMPLETED ignore >/dev/null 2>&1
    cmd appops set "$pkg" WAKE_LOCK ignore >/dev/null 2>&1
}

unrestrict_pkg() {
    local pkg="$1"
    cmd appops set "$pkg" RUN_IN_BACKGROUND allow >/dev/null 2>&1
    cmd appops set "$pkg" RUN_ANY_IN_BACKGROUND allow >/dev/null 2>&1
    cmd appops set "$pkg" BOOT_COMPLETED allow >/dev/null 2>&1
    cmd appops set "$pkg" WAKE_LOCK allow >/dev/null 2>&1
}

auto_sleep_rare_apps() {
    touch "$STATEFILE"
    local protected
    protected=" $(get_protected_pkgs | sort -u | tr '\n' ' ') "

    # 1. Auto-unrestrict apps that were promoted back to frequent use or whitelisted
    local tmpstate="$STATEFILE.tmp"
    : > "$tmpstate"
    local rpkg rbkt
    while IFS= read -r rpkg; do
        [ -z "$rpkg" ] && continue
        case "$protected" in
            *" $rpkg "*)
                unrestrict_pkg "$rpkg"
                wlog "Auto-unrestricted $rpkg (whitelisted/protected)"
                continue
                ;;
        esac
        rbkt=$(am get-standby-bucket "$rpkg" 2>/dev/null | tr -dc '0-9')
        if [ -n "$rbkt" ] && [ "$rbkt" -lt "$BUCKET_THRESHOLD" ]; then
            unrestrict_pkg "$rpkg"
            wlog "Auto-unrestricted $rpkg (promoted to bucket=$rbkt)"
            continue
        fi
        echo "$rpkg" >> "$tmpstate"
    done < "$STATEFILE"

    # 2. Scan running third-party apps; force-stop + restrict if bucket >= BUCKET_THRESHOLD
    local stopped=""
    local pkg pid bkt
    for pkg in $(pm list packages -3 2>/dev/null | sed 's/^package://' | sort); do
        [ -z "$pkg" ] && continue
        pid=$(pidof "$pkg" 2>/dev/null)
        [ -z "$pid" ] && continue
        case "$protected" in
            *" $pkg "*)
                continue
                ;;
        esac
        bkt=$(am get-standby-bucket "$pkg" 2>/dev/null | tr -dc '0-9')
        if [ -n "$bkt" ] && [ "$bkt" -ge "$BUCKET_THRESHOLD" ]; then
            restrict_pkg "$pkg"
            am force-stop "$pkg" >/dev/null 2>&1
            if ! grep -qx "$pkg" "$tmpstate" 2>/dev/null; then
                echo "$pkg" >> "$tmpstate"
            fi
            stopped="$stopped $pkg($bkt)"
        fi
    done

    sort -u "$tmpstate" > "$STATEFILE" 2>/dev/null
    rm -f "$tmpstate"

    if [ -n "$stopped" ]; then
        wlog "Auto-slept rare apps:$stopped"
    fi
}

flush_launcher_if_due() {
    local now="$1"
    local last_l=0
    [ -f "$LAST_LAUNCHER_FILE" ] && last_l=$(cat "$LAST_LAUNCHER_FILE" 2>/dev/null | tr -dc '0-9')
    [ -z "$last_l" ] && last_l=0
    local elapsed=$((now - last_l))
    if [ "$elapsed" -ge "$LAUNCHER_INTERVAL" ]; then
        local old_pid
        old_pid=$(pidof com.android.launcher3 2>/dev/null)
        if [ -n "$old_pid" ]; then
            am force-stop com.android.launcher3 >/dev/null 2>&1
            am send-trim-memory com.android.systemui RUNNING_LOW >/dev/null 2>&1
            wlog "Auto-flushed com.android.launcher3 (old pid=$old_pid) after ${elapsed}s while screen OFF"
        else
            wlog "Skipped launcher flush (not running) after ${elapsed}s while screen OFF"
        fi
        echo "$now" > "$LAST_LAUNCHER_FILE"
    fi
}

is_charging() {
    [ "$(cat /sys/class/power_supply/battery/status 2>/dev/null)" = "Charging" ]
}

run_dexopt_if_due() {
    local now="$1"
    if ! is_charging; then
        return 0
    fi
    local last_d=0
    [ -f "$LAST_DEXOPT_FILE" ] && last_d=$(cat "$LAST_DEXOPT_FILE" 2>/dev/null | tr -dc '0-9')
    [ -z "$last_d" ] && last_d=0
    if [ $((now - last_d)) -ge "$DEXOPT_INTERVAL" ]; then
        sh "$MODDIR/optimizer.sh" dexopt >/dev/null 2>&1
        echo "$now" > "$LAST_DEXOPT_FILE"
        wlog "Auto-ran smart_dexopt while charging & screen OFF"
    fi
}

# Allow standalone sweep invocation (e.g. from optimizer.sh sleep)
if [ "$1" = "sweep" ]; then
    auto_sleep_rare_apps
    date +%s > "$LAST_SWEEP_FILE"
    exit 0
fi

# Single-instance PID guard
if [ -f "$PIDFILE" ]; then
    OLD_PID=$(cat "$PIDFILE" 2>/dev/null)
    if [ -n "$OLD_PID" ] && [ "$OLD_PID" != "$$" ] && [ -d "/proc/$OLD_PID" ]; then
        if tr '\0' ' ' < "/proc/$OLD_PID/cmdline" 2>/dev/null | grep -q "launcher_watchdog"; then
            exit 0
        fi
    fi
fi
echo "$$" > "$PIDFILE"

cleanup() {
    pkill -P "$$" 2>/dev/null
    rm -f "$PIDFILE"
    exit 0
}
trap cleanup INT TERM EXIT

# Initialize timestamps if missing
if [ ! -f "$LAST_LAUNCHER_FILE" ]; then
    date +%s > "$LAST_LAUNCHER_FILE"
fi
if [ ! -f "$LAST_SWEEP_FILE" ]; then
    echo 0 > "$LAST_SWEEP_FILE"
fi
if [ ! -f "$LAST_DEXOPT_FILE" ]; then
    echo 0 > "$LAST_DEXOPT_FILE"
fi

wlog "Watchdog v1.5.1 started (pid=$$, delay=${SCREEN_OFF_DELAY}s, bucket>=${BUCKET_THRESHOLD}, launcher_interval=${LAUNCHER_INTERVAL}s, dexopt_interval=${DEXOPT_INTERVAL}s)"

while true; do
    logcat -b events -T 1 -s screen_toggled 2>/dev/null | while IFS= read -r line; do
        case "$line" in
            *"screen_toggled: 0"*)
                sleep "$SCREEN_OFF_DELAY"
                if ! is_screen_off; then
                    continue
                fi
                NOW=$(date +%s)
                LAST_S=0
                [ -f "$LAST_SWEEP_FILE" ] && LAST_S=$(cat "$LAST_SWEEP_FILE" 2>/dev/null | tr -dc '0-9')
                [ -z "$LAST_S" ] && LAST_S=0
                if [ $((NOW - LAST_S)) -ge "$MIN_SLEEP_SWEEP_GAP" ]; then
                    auto_sleep_rare_apps
                    echo "$NOW" > "$LAST_SWEEP_FILE"
                fi
                flush_launcher_if_due "$NOW"
                run_dexopt_if_due "$NOW"
                ;;
        esac
    done
    sleep 5
done

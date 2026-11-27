#!/bin/bash
# CPU + GPU 利用率/温度 连续监控
# 用法: bash /mnt/ai-tools/shell_tools/cpumon.sh [刷新间隔秒, 默认2]      Ctrl+C 退出
INTERVAL=${1:-2}
case "$INTERVAL" in ''|*[!0-9]*) INTERVAL=2;; esac
[ "$INTERVAL" -lt 2 ] && INTERVAL=2

while true; do
    # ---- CPU 利用率（1s 采样窗口）----
    read -r _ a1 b1 c1 d1 e1 f1 g1 _ < /proc/stat
    T1=$((a1+b1+c1+d1+e1+f1+g1)); I1=$((d1+e1))
    sleep 1
    read -r _ a2 b2 c2 d2 e2 f2 g2 _ < /proc/stat
    T2=$((a2+b2+c2+d2+e2+f2+g2)); I2=$((d2+e2))
    DT=$((T2-T1)); DI=$((I2-I1))
    U=0; [ "$DT" -gt 0 ] && U=$(( 100*(DT-DI)/DT ))
    FREQ=$(awk '/cpu MHz/{s+=$4;n++} END{if(n)printf "%.0f",s/n}' /proc/cpuinfo)
    LOAD=$(cut -d' ' -f1-3 /proc/loadavg)

    [ -t 1 ] && clear
    echo "======== $(date '+%F %H:%M:%S') ========"
    printf "CPU利用率 : %3s%%   平均频率: %s MHz   负载: %s\n" "$U" "$FREQ" "$LOAD"
    echo "-------- CPU 温度 --------"
    for h in /sys/class/hwmon/hwmon*; do
        [ "$(cat "$h/name" 2>/dev/null)" = coretemp ] || continue
        for f in "$h"/temp*_input; do
            [ -f "$f" ] || continue
            lbl=$(cat "${f%_input}_label" 2>/dev/null)
            printf "  %-14s %s°C\n" "${lbl:-temp}" "$(( $(cat "$f") / 1000 ))"
        done
    done

    # ---- GPU（枚举所有 /sys/class/drm/cardN）----
    echo "-------- GPU --------"
    found=0
    for c in /sys/class/drm/card*; do
        bn=$(basename "$c")
        case "$bn" in card[0-9]|card[0-9][0-9]) ;; *) continue ;; esac  # 跳过连接器(cardN-XX)
        [ -e "$c/device" ] || continue
        found=1
        pci=$(basename "$(readlink -f "$c/device" 2>/dev/null)" 2>/dev/null)
        short=${pci#0000:}
        name=$(lspci -s "$short" 2>/dev/null | sed -E 's/^[^ ]+ [^:]+: //; s/ \(rev [0-9a-fA-F]+\)$//')
        [ -z "$name" ] && name="GPU $bn"
        util=$(cat "$c/device/gpu_busy_percent" 2>/dev/null)
        mem=$(cat "$c/device/mem_busy_percent" 2>/dev/null)
        tlist=""
        for f in "$c"/device/hwmon/hwmon*/temp*_input; do
            [ -f "$f" ] || continue
            lbl=$(cat "${f%_input}_label" 2>/dev/null)
            tlist="$tlist ${lbl:-temp}=$(( $(cat "$f") / 1000 ))°C"
        done
        sclk=$(grep '\*' "$c/device/pp_dpm_sclk" 2>/dev/null | head -1 | sed -E 's/^[0-9]+: //; s/ \*$//')
        echo "  [$name]"
        if [ -n "$util" ]; then
            printf "    利用率: %s%%   显存: %s%%\n" "$util" "${mem:-?}"
        else
            echo "    利用率: N/A"
        fi
        if [ -n "$tlist" ]; then echo "    温度:$tlist"; else echo "    温度: N/A（该显卡无独立传感器）"; fi
        [ -n "$sclk" ] && echo "    频率: $sclk"
    done
    [ "$found" -eq 0 ] && echo "  未发现 GPU"

    REST=$((INTERVAL-1)); [ "$REST" -gt 0 ] && sleep "$REST"
done

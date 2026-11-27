#!/bin/bash
# 对照实验：移除 qxl 虚拟显卡，让 RX580 成为 guest 唯一显示设备
# 自动备份当前 XML，失败可用 revert 参数还原
set -u

BK=/var/lib/libvirt/win10-with-qxl.xml.bak

case "${1:-run}" in
run)
    echo "===== [1] 前置 ====="
    if virsh domstate win10 2>/dev/null | grep -q running; then
        echo "!! VM 在运行，请先 sudo virsh destroy win10"; exit 1
    fi
    echo -n "  01:00.0 driver: "; readlink -f /sys/bus/pci/devices/0000:01:00.0/driver | sed 's|.*/||'

    echo "===== [2] 备份当前 XML ====="
    virsh dumpxml win10 > "$BK" && echo "  已备份到 $BK ($(wc -c < "$BK") 字节)"

    echo "===== [3] 生成无 video 设备的 XML ====="
    python3 - "$BK" /tmp/win10-novga.xml <<'PY'
import re, sys
src, dst = sys.argv[1], sys.argv[2]
x = open(src).read()
m = re.search(r'[ \t]*<video>.*?</video>\s*\n', x, re.S)
if not m:
    print("  没找到 <video> 段，XML 可能已经改过"); sys.exit(2)
x2 = x[:m.start()] + x[m.end():]
open(dst, 'w').write(x2)
print("  已移除 <video> 段，长度 %d -> %d" % (len(x), len(x2)))
PY
    [ $? -ne 0 ] && exit 1
    grep -c "<video>" /tmp/win10-novga.xml | sed 's/^/  新 XML 中 <video> 数量: /'

    echo "===== [4] define 并启动 ====="
    virsh define /tmp/win10-novga.xml || exit 1
    virsh start win10 || exit 1

    echo
    echo "已启动。现在看接在 RX580 HDMI 口的显示器："
    echo "  - 开机阶段黑屏是正常的（这条 VBIOS 没 UEFI GOP 可执行段）"
    echo "  - 等 Windows 加载驱动，2 分钟内出画面就说明成功了"
    echo "  - 如果 3 分钟仍然黑屏，执行： sudo bash $0 revert"
    ;;
revert)
    echo "===== 还原 ====="
    virsh destroy win10 2>/dev/null
    sleep 2
    virsh define "$BK" || exit 1
    virsh start win10
    echo "已还原为带 qxl 的原配置并启动。"
    ;;
*)
    echo "用法：$0 [run|revert]"; exit 1
    ;;
esac

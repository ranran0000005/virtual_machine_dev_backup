#!/usr/bin/env bash
# 启动带 GPU 直通的 win10（整盘 Great Wall GW600（by-id 绑定）+ RX580）
# 与老脚本的区别：每次启动前都会用 win10-gpu.xml 重新 define，
# 防止「域已存在就跳过 define」导致改过的配置不生效。
set -euo pipefail

VM="win10"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
XML="$SCRIPT_DIR/win10-gpu.xml"

SUDO=""
[ "$(id -u)" != "0" ] && command -v sudo >/dev/null 2>&1 && SUDO="sudo"

GPU=0000:01:00.0
# Windows 系统盘按 ata 序列号绑定，不用 /dev/sdX（编号会随插槽/启动顺序漂移）
BYID=/dev/disk/by-id/ata-Great_Wall_GW600_128GB_2501VE1R910D0750

echo "==> 前置检查"
WINDEV=$(readlink -f "$BYID" 2>/dev/null || echo "")
if [ -z "$WINDEV" ] || [ ! -e "$WINDEV" ]; then
  echo "!! 找不到 Windows 系统盘 $BYID"; exit 1
fi
if findmnt -rn -S "$BYID" >/dev/null 2>&1 || findmnt -rn -S "$WINDEV" >/dev/null 2>&1; then
  echo "!! $BYID（$WINDEV）被宿主机挂载了，拒绝启动（会损坏 Windows 盘）"
  findmnt -rn -S "$BYID"; findmnt -rn -S "$WINDEV"; exit 1
fi
echo "OK  直通盘 $BYID -> $WINDEV，未挂载"

drv=$(basename "$(readlink -f /sys/bus/pci/devices/$GPU/driver 2>/dev/null)" 2>/dev/null || echo none)
if [ "$drv" != "vfio-pci" ]; then
  echo "!! 显卡当前驱动是 $drv，不是 vfio-pci"
  echo "   重启让 /etc/modprobe.d/vfio.conf 生效，或先跑: sudo bash setup-vfio-passthrough.sh hot"
  exit 1
fi
echo "OK  显卡已由 vfio-pci 接管"

echo "==> 定义并启动虚拟机"
state=$($SUDO virsh domstate "$VM" 2>/dev/null || true)
if echo "$state" | grep -qi running; then
  echo "虚拟机已在运行"
  exit 0
fi
$SUDO virsh define "$XML"
$SUDO virsh start "$VM"

echo "==> 状态：$($SUDO virsh domstate "$VM" 2>/dev/null)"
echo "提示：Windows 里首次进系统后装 AMD 驱动、关掉「快速启动」和 BitLocker。"

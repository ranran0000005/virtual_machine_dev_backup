#!/usr/bin/env bash
# 一键启动 Windows 虚拟机（win10，纯虚拟显卡 + 物理盘 sdc）
set -euo pipefail

VM="win10"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
XML="$SCRIPT_DIR/win10-virtual.xml"

SUDO=""
[ "$(id -u)" != "0" ] && command -v sudo >/dev/null 2>&1 && SUDO="sudo"

echo "==> 确保虚拟机定义存在"
$SUDO virsh dominfo "$VM" >/dev/null 2>&1 || $SUDO virsh define "$XML"

echo "==> 启动虚拟机"
if $SUDO virsh domstate "$VM" 2>/dev/null | grep -qi running; then
  echo "虚拟机已在运行"
else
  $SUDO virsh start "$VM"
fi

echo "虚拟机状态：$($SUDO virsh domstate "$VM" 2>/dev/null)"

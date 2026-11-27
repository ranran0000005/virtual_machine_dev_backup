#!/usr/bin/env bash
# Z97-AR + i7-4790K + RX580 2048SP：GPU 直通准备 / 验收脚本
#
# 用法（必须 root）：
#   sudo bash setup-vfio-passthrough.sh check     # 只体检，不改任何东西（默认）
#   sudo bash setup-vfio-passthrough.sh rom       # 导出显卡 ROM，检查有没有 UEFI GOP
#   sudo bash setup-vfio-passthrough.sh apply     # 写 modprobe/udev/initramfs，重启后生效
#   sudo bash setup-vfio-passthrough.sh hot       # 不重启，立刻把显卡交给 vfio-pci（临时，重启失效）
#   sudo bash setup-vfio-passthrough.sh revert    # 撤销 hot，把显卡还给 amdgpu
#
# 说明：apply 只落盘配置，不动正在跑的 dd；真正生效需要下次重启。
set -uo pipefail

GPU=0000:01:00.0
GAUD=0000:01:00.1
RP=0000:00:01.0
IDS="8086:0c01,1002:6fdf,1002:aaf0"
# Windows 系统盘 = Great Wall GW600 128GB，一律按 ata 序列号绑定，绝不用 /dev/sdX
BYID=/dev/disk/by-id/ata-Great_Wall_GW600_128GB_2501VE1R910D0750
WINDEV=$(readlink -f "$BYID" 2>/dev/null || echo "")   # 整盘直通，宿主机禁止挂载
MODE="${1:-check}"

[ "$(id -u)" -eq 0 ] || { echo "请用 sudo root 运行"; exit 1; }

say() { printf '\n===> %s\n' "$*"; }
drv() { basename "$(readlink -f "/sys/bus/pci/devices/$1/driver" 2>/dev/null)" 2>/dev/null || echo none; }

precheck() {
  say "安全检查"
  [ -e "$BYID" ] || { echo "!! 找不到 $BYID（盘没接上？）"; exit 1; }
  [ -n "$WINDEV" ] && [ "$WINDEV" != "/" ] || { echo "!! by-id 解析异常"; exit 1; }
  if findmnt -rn -S "$BYID" >/dev/null 2>&1 || findmnt -rn -S "$WINDEV" >/dev/null 2>&1; then
    echo "!! 直通盘已被挂载，先卸载再继续："; findmnt -rn -S "$BYID"; findmnt -rn -S "$WINDEV"; exit 1
  fi
  echo "OK  $BYID -> $WINDEV 未挂载"
  if fuser -s "$WINDEV" 2>/dev/null; then
    echo "!! $WINDEV 正被进程占用："; fuser -v "$WINDEV" 2>&1; exit 1
  fi
  echo "OK  $WINDEV 无进程占用"
  [ -e "/sys/bus/pci/devices/$GPU" ] || { echo "!! 找不到设备 $GPU"; exit 1; }
  case "$(cat /sys/bus/pci/devices/$GPU/power_state 2>/dev/null)" in
    D3*) echo "注意：显卡当前在 D3cold（amdgpu 已让它休眠），hot 模式会先手动唤醒" ;;
  esac
  if pgrep -af 'dd if=' 2>/dev/null | grep -q 'of=/dev/'; then
    echo "注意：有 dd 正在写块设备（机械盘测试）。apply 本身不碰磁盘，但别在此期间"
    echo "      启动 12GiB 的虚拟机，内存回收会明显拖慢 dd。"
  fi
}

check() {
  precheck
  say "IOMMU / 分组"
  echo "cmdline: $(cat /proc/cmdline)"
  echo "GPU 分组: $(basename "$(readlink -f /sys/bus/pci/devices/$GPU/iommu_group)")"
  echo "当前驱动: 根端口=$(drv $RP)  GPU=$(drv $GPU)  音频=$(drv $GAUD)"
  say "持久化配置"
  if [ -f /etc/modprobe.d/vfio.conf ]; then echo "/etc/modprobe.d/vfio.conf:"; sed 's/^/    /' /etc/modprobe.d/vfio.conf
  else echo "未安装 /etc/modprobe.d/vfio.conf（$(pwd) 里那份还没生效）"; fi
  echo "initramfs 强制模块: $(grep -E '^vfio' /etc/initramfs-tools/modules 2>/dev/null | tr '\n' ' ')"
  echo "udev 防挂载规则: $(ls /etc/udev/rules.d/*win10* 2>/dev/null || echo 无)"
  say "Windows 盘"
  lsblk -o NAME,SIZE,FSTYPE,MOUNTPOINT "$BYID" 2>/dev/null
  echo "by-id 解析: $BYID -> $WINDEV"
}

apply() {
  precheck
  say "写入 /etc/modprobe.d/vfio.conf"
  [ -f /etc/modprobe.d/vfio.conf ] && cp -a /etc/modprobe.d/vfio.conf "/etc/modprobe.d/vfio.conf.bak.$(date +%s)"
  cat > /etc/modprobe.d/vfio.conf <<EOF
# GPU 直通：CPU x16 根端口 + RX580 显示/音频 同属 group 2，必须整组交给 vfio-pci
options vfio-pci ids=$IDS disable_idle_d3=1
# 保证 vfio-pci 比 amdgpu 先加载，开机即抢占，避免 amdgpu 先把卡抓走
softdep amdgpu pre: vfio-pci
EOF
  sed 's/^/    /' /etc/modprobe.d/vfio.conf

  say "把 vfio 模块加进 initramfs"
  for m in vfio vfio_iommu_type1 vfio_pci; do
    grep -qx "$m" /etc/initramfs-tools/modules 2>/dev/null || echo "$m" >> /etc/initramfs-tools/modules
  done
  grep -E '^vfio' /etc/initramfs-tools/modules | sed 's/^/    /'

  say "禁止宿主机自动挂载这块直通盘"
  cat > /etc/udev/rules.d/99-win10-rawdisk.rules <<'EOF'
# sdd = Windows 系统盘，整盘直通给虚拟机；禁止 udisks/桌面自动挂载，防止宿主机写入损坏 NTFS
ACTION=="add|change", SUBSYSTEM=="block", ENV{ID_SERIAL_SHORT}=="2501VE1R910D0750", ENV{UDISKS_IGNORE}="1", ENV{UDISKS_AUTO}="0"
EOF
  udevadm control --reload-rules
  udevadm trigger --subsystem-match=block
  echo "OK 规则已加载"

  say "重建 initramfs（只重建当前内核，几秒到一分钟）"
  update-initramfs -u -k "$(uname -r)"
  say "完成。配置在下次重启生效。重启前请确认 dd 测试已结束。"
}

hot() {
  precheck
  say "唤醒显卡 D3cold -> D0"
  echo on > "/sys/bus/pci/devices/$GPU/power/control" 2>/dev/null || true
  sleep 1
  echo "power_state=$(cat /sys/bus/pci/devices/$GPU/power_state 2>/dev/null)"

  modprobe vfio_pci || { echo "!! modprobe vfio_pci 失败"; exit 1; }

  say "接管 GPU 与 HDMI 音频"
  for d in "$GAUD" "$GPU"; do
    cur=$(drv "$d")
    if [ "$cur" != none ]; then echo "解绑 $d（原驱动 $cur）"; echo "$d" > "/sys/bus/pci/devices/$d/driver/unbind" || true; fi
    echo vfio-pci > "/sys/bus/pci/devices/$d/driver_override"
    echo "$d" > /sys/bus/pci/drivers/vfio-pci/bind || { echo "!! $d 绑定失败"; exit 1; }
  done

  say "接管同组的 CPU x16 根端口 $RP（不接管则 VFIO 组不可用）"
  cur=$(drv "$RP")
  [ "$cur" != none ] && { echo "解绑 $RP（原驱动 $cur）"; echo "$RP" > "/sys/bus/pci/devices/$RP/driver/unbind" || true; }
  echo vfio-pci > "/sys/bus/pci/devices/$RP/driver_override"
  echo "$RP" > /sys/bus/pci/drivers/vfio-pci/bind || { echo "!! 根端口绑定失败"; exit 1; }

  say "结果"
  for d in "$RP" "$GPU" "$GAUD"; do
    printf '    %-14s %s %-10s drv=%s\n' "$d" "$(cat /sys/bus/pci/devices/$d/vendor)" "$(cat /sys/bus/pci/devices/$d/device)" "$(drv "$d")"
  done
  ls -l /dev/vfio/
  echo "hot 模式仅本次开机有效；重启后由 /etc/modprobe.d/vfio.conf 接管。"
}

revert() {
  say "撤销：把显卡还给 amdgpu / pcieport / snd_hda_intel"
  for d in "$GAUD" "$GPU" "$RP"; do
    [ "$(drv "$d")" = vfio-pci ] && echo "$d" > /sys/bus/pci/drivers/vfio-pci/unbind 2>/dev/null || true
    echo "" > "/sys/bus/pci/devices/$d/driver_override" 2>/dev/null || true
  done
  for pair in "$RP:pcieport" "$GPU:amdgpu" "$GAUD:snd_hda_intel"; do
    d=${pair%%:*}; m=${pair##*:}
    echo "$d" > "/sys/bus/pci/drivers/$m/bind" 2>/dev/null || echo "  绑定 $d 到 $m 失败（可能需要重载模块）"
  done
  for d in "$RP" "$GPU" "$GAUD"; do printf '    %-14s drv=%s\n' "$d" "$(drv "$d")"; done
}

rom() {
  precheck
  say "导出 ROM（会短暂唤醒显卡，不碰任何磁盘）"
  echo on > "/sys/bus/pci/devices/$GPU/power/control" 2>/dev/null || true
  sleep 1
  echo 1 > "/sys/bus/pci/devices/$GPU/rom"
  dd if="/sys/bus/pci/devices/$GPU/rom" of=/tmp/rx580.rom bs=1 status=none 2>/dev/null || true
  echo 0 > "/sys/bus/pci/devices/$GPU/rom"
  python3 - <<'PY'
data = open('/tmp/rx580.rom','rb').read() if __import__('os').path.exists('/tmp/rx580.rom') else b''
print(f"    ROM 大小: {len(data)} 字节")
if len(data) < 0x20:
    print("    !! 读不到 ROM（部分矿卡/改版卡 ROM 为空），直通时不要开 rom bar")
elif data[:2] != b'\x55\xaa':
    print("    !! 不是合法 option ROM")
else:
    off = data[0x18]
    found_efi = False
    while 0 < off < len(data) and off + 0x1a <= len(data) and data[off:off+4] == b'PCIR':
        t = data[off+0x15]
        name = {0:'x86 legacy VGA', 1:'x86', 2:'x86', 3:'EFI (UEFI GOP)'}.get(t, hex(t))
        print(f"    image type {t:#04x} -> {name}")
        found_efi = found_efi or t == 3
        sh = data[off+0x16]
        if not sh: break
        off += sh * 512
    print("    结论: 有 UEFI GOP，OVMF 下开机画面可直接在显示器上看" if found_efi
          else "    结论: 无 UEFI GOP，OVMF 下 POST/BIOS 画面只能看 qxl-spice，Windows 驱动加载后显示器才出画面")
PY
}

vbios() {
  precheck
  say "从 debugfs 取出 amdgpu 解析到的 VBIOS 副本（本机来源是 ACPI VFCT，不是卡上的 ROM BAR）"
  local node="" d out=/var/lib/libvirt/images/rx580.rom
  for d in /sys/kernel/debug/dri/*; do
    [ -e "$d/amdgpu_vbios" ] && node="$d"
  done
  if [ -z "$node" ]; then
    echo "!! debugfs 里没有 amdgpu_vbios（debugfs 未挂载或内核未开 DEBUG_FS）"
    echo "   可尝试: sudo mount -t debugfs none /sys/kernel/debug"
    exit 1
  fi
  echo "    来源节点: $node/amdgpu_vbios"
  cat "$node/amdgpu_vbios" > /tmp/rx580-vfct.rom 2>/dev/null || true
  ls -l /tmp/rx580-vfct.rom
  python3 - <<'PY'
import os
p='/tmp/rx580-vfct.rom'
data = open(p,'rb').read() if os.path.exists(p) else b''
print(f"    镜像大小: {len(data)} 字节")
if len(data) < 0x30:
    print("    !! 拿不到有效镜像"); raise SystemExit
if data[:2] != b'\x55\xaa':
    print("    !! 开头不是 0x55AA，可能不是完整 VBIOS")
off = data[0x18]
found_efi = False
while 0 < off < len(data) and off + 0x1a <= len(data) and data[off:off+4] == b'PCIR':
    t = data[off+0x15]
    name = {0:'x86 legacy VGA', 1:'x86', 2:'x86', 3:'EFI (UEFI GOP)'}.get(t, hex(t))
    print(f"    image type {t:#04x} -> {name}")
    found_efi = found_efi or t == 3
    sh = data[off+0x16]
    if not sh: break
    off += sh * 512
if found_efi:
    print("    结论: 含 UEFI GOP —— 可以用 romfile，且开机画面有机会直接显示在显示器上")
else:
    print("    结论: 只有 legacy 镜像，没有 UEFI GOP —— 仍可用 romfile 喂给 Windows 驱动，")
    print("          但 OVMF 下 POST/BIOS 画面只能看 qxl-spice")
PY
  say "落盘"
  mkdir -p /var/lib/libvirt/images
  cp /tmp/rx580-vfct.rom "$out"
  chown root:root "$out"; chmod 644 "$out"
  ls -l "$out"
  echo "在 win10-gpu.xml 的 GPU hostdev 里加一行（需要重新 define）："
  echo "    <hostdev mode='subsystem' type='pci' managed='yes'>"
  echo "      <rom bar='on' file='$out'/>"
  echo "      <source>...</source>"
  echo "    </hostdev>"
}

aa() {
  say "AppArmor：允许 qemu(libvirt-qemu) 读取直通显卡的 romfile"
  local f=/etc/apparmor.d/local/abstractions/libvirt-qemu
  mkdir -p /etc/apparmor.d/local/abstractions
  touch "$f"
  if ! grep -qF '/var/lib/libvirt/images/rx580.rom' "$f"; then
    printf '\n# GPU 直通 romfile\n/var/lib/libvirt/images/rx580.rom r,\n' >> "$f"
  fi
  sed 's/^/    /' "$f"
  apparmor_parser -r /etc/apparmor.d/usr.sbin.libvirtd 2>/dev/null && echo "    已重载 libvirtd 策略" || true
  echo "OK  虚拟机下次启动时会带着这条规则生成 profile"
}

stub() {
  say "用 pci-stub 占住同组根端口 00:01.0（仅在报 group not viable 时才需要）"
  modprobe pci_stub || { echo "!! pci_stub 模块不可用"; exit 1; }
  local d=0000:00:01.0
  if [ "$(drv $d)" != pci-stub ]; then
    echo "$d" > "/sys/bus/pci/devices/$d/driver/unbind" 2>/dev/null || true
    echo pci-stub > "/sys/bus/pci/devices/$d/driver_override"
    echo "$d" > /sys/bus/pci/drivers/pci-stub/bind || { echo "!! 绑定 pci-stub 失败"; exit 1; }
  fi
  printf '    根端口当前驱动: %s\n' "$(drv $d)"

  say "持久化（下次开机也由 pci-stub 先占住）"
  cat > /etc/modprobe.d/pci-stub-rootport.conf <<'EOF'
# CPU x16 根端口与 RX580 同属 IOMMU group 2；用 pci-stub 占位，避免 vfio 判组不可用
options pci-stub ids=8086:0c01
EOF
  sed 's/^/    /' /etc/modprobe.d/pci-stub-rootport.conf
  grep -qx pci_stub /etc/initramfs-tools/modules 2>/dev/null || echo pci_stub >> /etc/initramfs-tools/modules
  update-initramfs -u -k "$(uname -r)"
  echo "OK  若之后又想撤销，删掉 /etc/modprobe.d/pci-stub-rootport.conf 与 /etc/initramfs-tools/modules 里那行 pci_stub 即可"
}

case "$MODE" in
  check)  check ;;
  rom)    rom ;;
  vbios)  vbios ;;
  aa)     aa ;;
  stub)   stub ;;
  apply)  apply ;;
  hot)    hot ;;
  revert) revert ;;
  *) echo "用法: $0 [check|rom|apply|hot|revert]"; exit 2 ;;
esac

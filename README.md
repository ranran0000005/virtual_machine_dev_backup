# GPU 直通排查备份说明(失败）

本目录为 ASUS Z97-AR + i7-4790K（Ubuntu 宿主机）RX580 整卡直通排查的配置备份，
来源于宿主机 `/home/ranran/gpu-passthrough-backup-20261126.tar.gz`，拉取后解压为 `gpu-backup/`。

## 目录结构

```
vm-backup/
├── gpu-passthrough-backup-20261126.tar.gz   # 原始备份包
├── 说明.md                                   # 本文件
└── gpu-backup/
    ├── xml/              # 三台虚拟机的完整 libvirt XML
    ├── shell_tools/      # 直通相关脚本与历史配置
    ├── configs/          # 宿主机系统配置（modprobe/udev/apparmor/initramfs）
    ├── roms/             # RX580 ROM 文件
    ├── no-bus-reset/     # 备份包内为空，源码见项目根目录 ../no-bus-reset/
    └── logs/             # 备份包内为空
```

## 虚拟机 XML（gpu-backup/xml/）

| 文件 | 机器类型 | 用途 |
|---|---|---|
| `win10.xml` | q35 | 备份时的 win10 配置（含 GPU/音频 hostdev）。**当前实际运行的 win10 已恢复为不直通的普通配置**（qxl 虚拟显卡，GW600 系统盘 by-id 保留） |
| `gpufix-test.xml` | q35 | Linux live 对照测试机，qxl + RX580 直通，用于复现 `ring gfx -110` |
| `gpufix-i440.xml` | i440fx(pc) | 换用 i440fx 总线的对照机，验证与虚拟拓扑无关，同样 -110 |

## 脚本（gpu-backup/shell_tools/）

- `setup-vfio-passthrough.sh`：一键配置 vfio 直通
- `start-win10-gpu.sh` / `start-win10.sh`：启动直通版/普通版 win10
- `try-gpu-primary.sh`：主显卡切换尝试
- `cpumon.sh` / `log_.sh`：CPU 监控与日志工具
- `win10-gpu.xml` / `win10-virtual.xml` / `win10.xml`：历史 win10 配置副本
- `vfio.conf`：modprobe 配置副本

## 宿主机配置（gpu-backup/configs/）

- `vfio.conf`：原 `/etc/modprobe.d/vfio.conf`，强制把 RX580(1002:6fdf)、音频(1002:aaf0) 绑定到 vfio-pci 并设 softdep。**已在宿主机改名为 `vfio.conf.disabled-20261126` 停用**
- `99-win10-rawdisk.rules`：原 udev 规则，让宿主机忽略 GW600 直通盘（win10 仍在使用，保留）
- `libvirt-qemu.apparmor`：原 AppArmor 本地配置，含 rx580.rom 只读授权
- `initramfs-modules`：原 `/etc/initramfs-tools/modules`，含通用 vfio 模块条目（无 vfio.conf 的 id 不会抓显卡，无害）

## ROM（gpu-backup/roms/）

- `rx580.rom`（131072 字节）：改造版，修正 ROM 大小声明以解决开机花屏，**仅影响 GOP 开机画面，与 ring -110 根因无关**
- `rx580-512k.rom`（524288 字节）：amdvbflash 导出的原始完整 ROM

## 最终结论

- 故障定性：虚拟化环境下 GPU 命令处理器（GFX/CP）无法工作，Linux guest 报 `ring gfx test failed (-110)`，Windows 报 `VIDEO_TDR_FAILURE 0x116`、0 时钟。
- 已逐一排除：复位（vendor-reset / NO_BUS_RESET）、冷断电、PCIe Gen2/Gen3、MSI/INTx、romfile/GOP、缺固件、KVM hidden、q35/i440fx 拓扑。
- 卡本体、VBIOS、同盘同卡同驱动在物理机原生启动均正常；问题仅存在于 vfio 层，判断为 7.0 内核 vfio 回归或 Z97 平台 VT-d 限制。
- 收尾状态：win10 恢复普通虚拟机；RX580 已解绑 vfio、重新挂回宿主机 amdgpu（音频挂 snd_hda_intel），主机可正常使用。

#!/bin/bash

# ============================================
# 硬件功能自动循环测试脚本
# 适用于 Ubuntu 26.04 + AMD RX 580
# ============================================

# 配置参数
TEST_INTERVAL=60          # 测试间隔（秒），默认60秒
LOG_DIR="$HOME/hw_test_logs"  # 日志保存目录
REPORT_FILE="$LOG_DIR/test_report_$(date +%Y%m%d_%H%M%S).log"
ERROR_COUNT=0
TEST_CYCLE=0

# 颜色输出
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# 创建日志目录
mkdir -p "$LOG_DIR"

# 打印带时间戳的消息
log_message() {
    local level=$1
    local message=$2
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    
    case $level in
        "INFO")
            echo -e "${GREEN}[$timestamp] [INFO]${NC} $message" | tee -a "$REPORT_FILE"
            ;;
        "WARN")
            echo -e "${YELLOW}[$timestamp] [WARN]${NC} $message" | tee -a "$REPORT_FILE"
            ;;
        "ERROR")
            echo -e "${RED}[$timestamp] [ERROR]${NC} $message" | tee -a "$REPORT_FILE"
            ((ERROR_COUNT++))
            ;;
        "TEST")
            echo -e "${BLUE}[$timestamp] [TEST]${NC} $message" | tee -a "$REPORT_FILE"
            ;;
        *)
            echo "$message" | tee -a "$REPORT_FILE"
            ;;
    esac
}

# 测试1: GPU 检测和驱动状态
test_gpu() {
    log_message "TEST" "========== 测试 GPU 状态 =========="
    
    # 检查 AMD 显卡是否存在
    if lspci | grep -i "AMD.*Radeon" > /dev/null; then
        local gpu_info=$(lspci | grep -i "AMD.*Radeon")
        log_message "INFO" "✓ 检测到 AMD 显卡: $gpu_info"
    else
        log_message "ERROR" "✗ 未检测到 AMD 显卡"
        return 1
    fi
    
    # 检查 amdgpu 驱动是否加载
    if lsmod | grep amdgpu > /dev/null; then
        local driver_ver=$(modinfo amdgpu | grep "^version:" | awk '{print $2}')
        log_message "INFO" "✓ amdgpu 驱动已加载 (版本: $driver_ver)"
    else
        log_message "ERROR" "✗ amdgpu 驱动未加载"
        return 1
    fi
    
    # 检查 GPU 温度（如果有传感器）
    if command -v sensors > /dev/null; then
        local gpu_temp=$(sensors 2>/dev/null | grep -i "temp.*gpu" -A 1 | grep -oP '\+?\d+\.\d+°C' | head -1)
        if [ -n "$gpu_temp" ]; then
            log_message "INFO" "✓ GPU 温度: $gpu_temp"
        else
            log_message "WARN" "⚠ 无法读取 GPU 温度"
        fi
    fi
    
    # 检查 DRI 设备
    if [ -e /dev/dri/renderD128 ]; then
        log_message "INFO" "✓ DRI 设备存在 (/dev/dri/renderD128)"
    else
        log_message "WARN" "⚠ DRI 设备不存在"
    fi
    
    return 0
}

# 测试2: CPU 状态
test_cpu() {
    log_message "TEST" "========== 测试 CPU 状态 =========="
    
    # CPU 型号
    local cpu_model=$(grep "model name" /proc/cpuinfo | head -1 | cut -d':' -f2 | xargs)
    log_message "INFO" "✓ CPU 型号: $cpu_model"
    
    # CPU 核心数
    local cpu_cores=$(nproc)
    log_message "INFO" "✓ CPU 核心数: $cpu_cores"
    
    # CPU 使用率
    local cpu_usage=$(top -bn1 | grep "Cpu(s)" | awk '{print $2}' | cut -d'%' -f1)
    log_message "INFO" "✓ CPU 使用率: ${cpu_usage}%"
    
    # CPU 温度
    if [ -f /sys/class/thermal/thermal_zone0/temp ]; then
        local cpu_temp=$(cat /sys/class/thermal/thermal_zone0/temp)
        cpu_temp=$(echo "scale=1; $cpu_temp/1000" | bc)
        log_message "INFO" "✓ CPU 温度: ${cpu_temp}°C"
    fi
    
    # 检查 CPU 频率
    local cpu_freq=$(lscpu | grep "MHz" | head -1 | awk '{print $3}')
    if [ -n "$cpu_freq" ]; then
        log_message "INFO" "✓ CPU 频率: ${cpu_freq} MHz"
    fi
    
    return 0
}

# 测试3: 内存状态
test_memory() {
    log_message "TEST" "========== 测试内存状态 =========="
    
    # 总内存
    local total_mem=$(free -h | grep "^Mem:" | awk '{print $2}')
    local used_mem=$(free -h | grep "^Mem:" | awk '{print $3}')
    local free_mem=$(free -h | grep "^Mem:" | awk '{print $4}')
    
    log_message "INFO" "✓ 内存总量: $total_mem"
    log_message "INFO" "✓ 已用内存: $used_mem"
    log_message "INFO" "✓ 可用内存: $free_mem"
    
    # 检查交换空间
    local swap_total=$(free -h | grep "^Swap:" | awk '{print $2}')
    if [ "$swap_total" != "0B" ] && [ -n "$swap_total" ]; then
        log_message "INFO" "✓ 交换空间: $swap_total"
    else
        log_message "WARN" "⚠ 未配置交换空间"
    fi
    
    # 内存压力测试（简单的内存分配测试）
    log_message "INFO" "执行快速内存分配测试..."
    if dd if=/dev/zero of=/dev/shm/memtest bs=1M count=100 2>/dev/null; then
        rm -f /dev/shm/memtest
        log_message "INFO" "✓ 内存分配测试通过"
    else
        log_message "WARN" "⚠ 内存分配测试失败"
    fi
    
    return 0
}

# 测试4: 磁盘状态
test_disk() {
    log_message "TEST" "========== 测试磁盘状态 =========="
    
    # 列出磁盘和分区
    local disk_list=$(lsblk -d -o NAME,SIZE,TYPE | grep "disk")
    log_message "INFO" "检测到的磁盘:"
    echo "$disk_list" | while read line; do
        log_message "INFO" "  - $line"
    done
    
    # 检查根分区使用率
    local root_usage=$(df -h / | tail -1 | awk '{print $5}' | sed 's/%//')
    local root_used=$(df -h / | tail -1 | awk '{print $3}')
    local root_total=$(df -h / | tail -1 | awk '{print $2}')
    
    log_message "INFO" "✓ 根分区使用: $root_used / $root_total (${root_usage}%)"
    
    if [ $root_usage -gt 90 ]; then
        log_message "WARN" "⚠ 根分区使用率超过 90%，建议清理"
    fi
    
    # 测试磁盘写入（小文件）
    log_message "INFO" "执行磁盘写入测试..."
    if dd if=/dev/zero of=/tmp/test_write bs=1M count=10 oflag=direct 2>/dev/null; then
        local write_speed=$(dd if=/dev/zero of=/tmp/test_write bs=1M count=100 oflag=direct 2>&1 | grep "copied" | awk '{print $(NF-1)}')
        rm -f /tmp/test_write
        log_message "INFO" "✓ 磁盘写入测试通过 (速度约: ${write_speed:-未知})"
    else
        log_message "WARN" "⚠ 磁盘写入测试失败"
    fi
    
    return 0
}

# 测试5: 网络状态
test_network() {
    log_message "TEST" "========== 测试网络状态 =========="
    
    # 列出网络接口
    local interfaces=$(ip -br link show | grep -v "lo" | awk '{print $1}')
    local has_network=0
    
    for iface in $interfaces; do
        local state=$(ip -br link show $iface | awk '{print $2}')
        if [ "$state" == "UP" ]; then
            local ip_addr=$(ip -4 addr show $iface | grep -oP '(?<=inet\s)\d+(\.\d+){3}' | head -1)
            log_message "INFO" "✓ 网卡 $iface: UP (IP: ${ip_addr:-无})"
            has_network=1
        else
            log_message "INFO" "  网卡 $iface: DOWN"
        fi
    done
    
    # 测试外网连接
    if [ $has_network -eq 1 ]; then
        log_message "INFO" "测试外网连接..."
        if ping -c 2 -W 3 8.8.8.8 > /dev/null 2>&1; then
            log_message "INFO" "✓ 外网连接正常 (8.8.8.8)"
        else
            log_message "WARN" "⚠ 无法连接外网"
        fi
    else
        log_message "WARN" "⚠ 未检测到活动的网络接口"
    fi
    
    return 0
}

# 测试6: USB 设备
test_usb() {
    log_message "TEST" "========== 测试 USB 设备 =========="
    
    # 列出 USB 设备
    local usb_devices=$(lsusb)
    local usb_count=$(echo "$usb_devices" | wc -l)
    
    log_message "INFO" "检测到 $usb_count 个 USB 设备"
    
    if [ $usb_count -gt 0 ]; then
        echo "$usb_devices" | head -5 | while read line; do
            log_message "INFO" "  - $line"
        done
        if [ $usb_count -gt 5 ]; then
            log_message "INFO" "  ... 还有 $((usb_count - 5)) 个设备"
        fi
    else
        log_message "WARN" "⚠ 未检测到 USB 设备"
    fi
    
    # 检查 USB 控制器
    if lsusb -t > /dev/null 2>&1; then
        log_message "INFO" "✓ USB 控制器正常"
    else
        log_message "WARN" "⚠ USB 控制器状态未知"
    fi
    
    return 0
}

# 测试7: 音频设备
test_audio() {
    log_message "TEST" "========== 测试音频设备 =========="
    
    # 列出音频设备
    if command -v aplay > /dev/null; then
        local audio_cards=$(aplay -l 2>/dev/null | grep "card" | wc -l)
        if [ $audio_cards -gt 0 ]; then
            log_message "INFO" "检测到 $audio_cards 个音频设备"
            aplay -l 2>/dev/null | grep "card" | head -3 | while read line; do
                log_message "INFO" "  - $line"
            done
        else
            log_message "WARN" "⚠ 未检测到音频输出设备"
        fi
    else
        log_message "WARN" "⚠ aplay 命令不可用，请安装 alsa-utils"
    fi
    
    # 检查 PulseAudio/PipeWire
    if pgrep -x "pipewire" > /dev/null; then
        log_message "INFO" "✓ PipeWire 音频服务运行中"
    elif pgrep -x "pulseaudio" > /dev/null; then
        log_message "INFO" "✓ PulseAudio 音频服务运行中"
    else
        log_message "WARN" "⚠ 未检测到音频服务"
    fi
    
    return 0
}

# 测试8: 系统日志检查（检查硬件错误）
test_system_errors() {
    log_message "TEST" "========== 检查系统错误日志 =========="
    
    # 检查最近的硬件相关错误
    local errors=$(journalctl -k -p 3 -n 50 --no-pager 2>/dev/null | grep -iE "error|fail|hardware|amd|gpu|drm" | head -10)
    
    if [ -n "$errors" ]; then
        local error_count=$(echo "$errors" | wc -l)
        log_message "WARN" "检测到 $error_count 条内核错误/警告（最近50条）"
        echo "$errors" | while read line; do
            log_message "WARN" "  - $line"
        done
    else
        log_message "INFO" "✓ 未检测到严重的硬件相关错误"
    fi
    
    return 0
}

# 生成测试摘要
print_summary() {
    log_message "TEST" ""
    log_message "TEST" "========== 测试周期摘要 =========="
    log_message "INFO" "测试周期: #$TEST_CYCLE"
    log_message "INFO" "本轮错误数: $ERROR_COUNT"
    log_message "INFO" "日志文件: $REPORT_FILE"
    
    if [ $ERROR_COUNT -eq 0 ]; then
        log_message "INFO" "✓ 所有测试通过！"
    else
        log_message "WARN" "⚠ 本轮发现 $ERROR_COUNT 个问题"
    fi
    
    echo ""
}

# 主循环
main() {
    log_message "INFO" "=========================================="
    log_message "INFO" "硬件功能自动测试脚本启动"
    log_message "INFO" "测试间隔: ${TEST_INTERVAL}秒"
    log_message "INFO" "日志保存: $REPORT_FILE"
    log_message "INFO" "按 Ctrl+C 停止测试"
    log_message "INFO" "=========================================="
    echo ""
    
    # 捕获 Ctrl+C 信号
    trap 'log_message "INFO" "收到中断信号，停止测试..."; print_summary; exit 0' INT
    
    while true; do
        ((TEST_CYCLE++))
        ERROR_COUNT=0
        
        log_message "TEST" ""
        log_message "TEST" "########################################"
        log_message "TEST" "#       开始第 $TEST_CYCLE 轮测试        #"
        log_message "TEST" "########################################"
        
        # 执行各项测试
        test_gpu
        test_cpu
        test_memory
        test_disk
        test_network
        test_usb
        test_audio
        test_system_errors
        
        # 打印摘要
        print_summary
        
        # 等待下一轮
        if [ $TEST_INTERVAL -gt 0 ]; then
            log_message "INFO" "等待 ${TEST_INTERVAL} 秒后进行下一轮测试..."
            sleep $TEST_INTERVAL
        fi
    done
}

# 解析命令行参数
while [[ $# -gt 0 ]]; do
    case $1 in
        -i|--interval)
            TEST_INTERVAL="$2"
            shift 2
            ;;
        -h|--help)
            echo "用法: $0 [选项]"
            echo "选项:"
            echo "  -i, --interval SECONDS  设置测试间隔（秒），默认 60"
            echo "  -h, --help              显示此帮助信息"
            echo ""
            echo "示例:"
            echo "  $0                      # 每60秒测试一次"
            echo "  $0 -i 300              # 每5分钟测试一次"
            exit 0
            ;;
        *)
            echo "未知选项: $1"
            echo "使用 -h 查看帮助"
            exit 1
            ;;
    esac
done

# 运行主程序
main
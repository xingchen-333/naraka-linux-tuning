#!/usr/bin/env bash
# ============================================================================
#  重建 zram swap (zstd -> lz4)
#
#  为什么需要:
#    永劫这类大内存游戏在 16GB 机器上会把内存吃满, 被换到 zram。
#    zram 默认用 zstd, **解压慢**: 每次换入一页, 主线程都要等解压完成 ->
#    直接表现为"每秒一次卡顿"。实测换页期间 vmstat 的 sy(系统态CPU) 高达 50%+,
#    而 us(用户态) 只有 6% —— CPU 几乎全在解压。
#    换成 lz4, 解压快 10-20 倍。代价: 压缩比略差(约 2:1 vs 3:1),
#    同样数据多占约 50% 物理内存。
#
#  踩过的坑 (顺序不能乱):
#    1) swapoff 之后必须 reset 设备, 否则旧状态残留
#    2) comp_algorithm 必须在 reset **之后**写, 否则报 "Device or resource busy"
#    3) reset 会清掉交换区头, **必须重新 mkswap**, 否则 swapon 报"读交换区头失败"
#    4) zram 默认 swap 优先级是 -2(极低), 必须 swapon --priority 100
#
#  用法:
#    sudo scripts/fix-zram.sh            # 换 lz4 (推荐)
#    sudo scripts/fix-zram.sh zstd       # 换回 zstd
#
#  开机自动生效: 见 /etc/systemd/zram-generator.conf
# ============================================================================
set -euo pipefail

ALGO="${1:-lz4}"
DEV=/dev/zram0
SYS=/sys/block/zram0

[ -b "$DEV" ] || { echo "没有 $DEV, 检查 /etc/systemd/zram-generator.conf"; exit 1; }
[ "$(id -u)" -eq 0 ] || { echo "需要 root: sudo $0"; exit 1; }

echo "[1/6] 关闭旧 swap"
swapoff "$DEV" 2>/dev/null || true
sleep 1

echo "[2/6] reset 设备 (清掉旧状态与交换区头)"
echo 1 > "$SYS/reset"
sleep 1

echo "[3/6] 设置压缩算法 = $ALGO (必须在 reset 之后)"
echo "$ALGO" > "$SYS/comp_algorithm"
echo "      当前: $(cat "$SYS/comp_algorithm" | tr ' ' '\n' | grep -E '^\[')"

echo "[4/6] 设置容量 = 物理内存大小"
# MemTotal 是 kB; zram disksize 接受 K/M/G 后缀
# disksize 的单位是 512 字节的扇区
# MemTotal 是 kB -> 扇区数 = kB * 1024 / 512 = kB * 2
# (实测: 写 31966112 -> swapon 显示 15.2G)
MEM_KB=$(grep '^MemTotal' /proc/meminfo | tr -s ' ' | cut -d' ' -f2)
SECTORS=$(( MEM_KB * 2 ))
echo "$SECTORS" > "$SYS/disksize"
echo "      当前: $(cat "$SYS/disksize")"

echo "[5/6] mkswap 重新初始化交换区头 (reset 后必须这步)"
mkswap "$DEV" >/dev/null

echo "[6/6] 启用并把优先级设为 100"
swapon --priority 100 "$DEV"

echo
echo "完成:"
swapon --show
zramctl 2>/dev/null | tail -1
free -m | head -3

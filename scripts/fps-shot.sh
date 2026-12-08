#!/usr/bin/env bash
# 抓取游戏内 DXVK HUD 的帧率画面(证据用)
# 用法: scripts/fps-shot.sh [输出目录]
OUT="${1:-/tmp/naraka-fps}"
mkdir -p "$OUT"
STAMP=$(date +%Y%m%d-%H%M%S)
if ! pgrep -f '[N]arakaBladepoint' >/dev/null 2>&1; then
  echo "游戏未运行, 先用 scripts/steam-restart.sh start 启动"
  exit 1
fi
echo "抓取 4 帧(间隔 1 秒)…"
i=1
while [ $i -le 4 ]; do
  spectacle -b -n -f -o "$OUT/full-$STAMP-$i.png" >/dev/null 2>&1
  ffmpeg -loglevel error -y -i "$OUT/full-$STAMP-$i.png" -vf "crop=460:40:0:78" "$OUT/hud-$STAMP-$i.png" 2>/dev/null
  sleep 1
  i=$((i+1))
done
ffmpeg -loglevel error -y -i "$OUT/hud-$STAMP-%d.png" -vf "tile=1x4" "$OUT/hud-stack-$STAMP.png" 2>/dev/null
echo "已保存:"
ls -1 "$OUT" | grep "$STAMP" | sed 's/^/  /'
echo "HUD 区域(帧率读数)在 $OUT/hud-stack-$STAMP.png, 整屏在 $OUT/full-$STAMP-*.png"

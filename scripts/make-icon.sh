#!/bin/zsh
# 把一张方形 PNG 规范化为 macOS App 图标并转成 AppIcon.icns。
#
# 用法: ./scripts/make-icon.sh <源图.png> [--raw]
#   --raw  跳过规范化（不裁边、不缩放），原样转档
#
# 规范化做的事：裁到内容包围盒 → 等比缩放到画布 80.5% → 居中到 1024 透明画布。
# macOS 的 squircle 图标规范就是这个比例；直接拿满幅图会在 Dock 里显大。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${1:-$ROOT/Resources/icon-source.png}"
MODE="${2:-}"
OUT="$ROOT/Resources/AppIcon.icns"
WORK="$(mktemp -d)"
ICONSET="$WORK/AppIcon.iconset"
mkdir -p "$ICONSET"

[[ -f "$SRC" ]] || { echo "找不到源图: $SRC"; exit 1; }

CANVAS=1024
NORMALIZED="$WORK/normalized.png"

if [[ "$MODE" == "--raw" ]]; then
    echo "==> 跳过规范化，直接转档"
    NORMALIZED="$SRC"
else
    echo "==> 规范化（裁边 + 80.5% 居中）"
    python3 - "$SRC" "$NORMALIZED" "$CANVAS" <<'PY'
import sys
from PIL import Image

src, dst, canvas = sys.argv[1], sys.argv[2], int(sys.argv[3])
im = Image.open(src).convert("RGBA")

bbox = im.getchannel("A").getbbox()
if bbox is None:
    sys.exit("源图完全不透明或全透明，无法确定内容边界")
content = im.crop(bbox)
cw, ch = content.size
print(f"    原始画布 {im.size}，内容 {cw}x{ch}，占比 {cw/im.width*100:.1f}%")

# 目标内容尺寸：画布的 80.5%
target = round(canvas * 0.805)
scale = target / max(cw, ch)
new_w, new_h = max(1, round(cw * scale)), max(1, round(ch * scale))
content = content.resize((new_w, new_h), Image.LANCZOS)
print(f"    内容缩放到 {new_w}x{new_h}（长边 {target}，占画布 {target/canvas*100:.1f}%）")

# 居中粘贴。用 alpha_composite 而非 paste，保证半透明边缘与画布正确叠加。
layer = Image.new("RGBA", (canvas, canvas), (0, 0, 0, 0))
layer.alpha_composite(content, ((canvas - new_w) // 2, (canvas - new_h) // 2))
layer.save(dst, "PNG")
print(f"    输出 {canvas}x{canvas} 居中画布")
PY
fi

# iconutil 要求的 10 档固定尺寸，少一档系统会拒绝。
for spec in "16 icon_16x16" "32 icon_16x16@2x" "32 icon_32x32" "64 icon_32x32@2x" \
            "128 icon_128x128" "256 icon_128x128@2x" "256 icon_256x256" \
            "512 icon_256x256@2x" "512 icon_512x512" "1024 icon_512x512@2x"; do
    size="${spec%% *}"
    name="${spec##* }"
    sips -z "$size" "$size" "$NORMALIZED" --out "$ICONSET/$name.png" >/dev/null
done

iconutil -c icns "$ICONSET" -o "$OUT"
rm -rf "$WORK"
echo "已生成: $OUT"

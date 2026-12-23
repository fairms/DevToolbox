#!/bin/zsh
# Builds DevToolbox, assembles a launchable .app bundle, and installs it
# into /Applications so the updated build is always the one you launch.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
CONFIG="${1:-release}"
APP="$ROOT/build/DevToolbox.app"
INSTALLED="/Applications/DevToolbox.app"

echo "==> Building ($CONFIG)"
swift build -c "$CONFIG" --disable-sandbox --package-path "$ROOT"

BINARY="$(swift build -c "$CONFIG" --disable-sandbox --package-path "$ROOT" --show-bin-path)/DevToolbox"

echo "==> Assembling bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/DevToolbox"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
# Bundle 里的 .icns 文件名必须和 Info.plist 的 CFBundleIconFile 对上，
# 而且必须放在 Contents/Resources，放根目录 Finder 不认。
if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
    cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
else
    echo "    (警告: Resources/AppIcon.icns 不存在，将使用系统默认图标)"
fi
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> Signing (ad-hoc)"
codesign --force --sign - --timestamp=none "$APP" >/dev/null 2>&1 || \
    echo "    (ad-hoc signing skipped)"

echo "==> Installing to /Applications"
# Quit any running copy first: a resident process keeps the old executable busy
# and makes the bundle swap unreliable.
pkill -x DevToolbox >/dev/null 2>&1 || true
sleep 0.3

if [[ -w /Applications ]]; then
    rm -rf "$INSTALLED"
    # ditto preserves bundle structure and extended attributes better than cp -R.
    ditto "$APP" "$INSTALLED"
    xattr -dr com.apple.quarantine "$INSTALLED" >/dev/null 2>&1 || true
    echo "==> Installed: $INSTALLED"
else
    echo "    /Applications is not writable by $(whoami); bundle left at:"
    echo "    $APP"
    echo "    Re-run with: sudo ditto \"$APP\" \"$INSTALLED\""
fi

echo "==> Done"

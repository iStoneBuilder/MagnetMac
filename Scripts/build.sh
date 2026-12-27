#!/bin/bash
# MagnetMac 构建脚本：swift build + 组装 .app + ad-hoc 签名 + LaunchServices 注册
#
# 用法：
#   ./Scripts/build.sh            # Debug 构建（开发）
#   ./Scripts/build.sh --release  # Release 构建
#
# 产出：build/MagnetMac.app
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"

# SwiftUI 宏插件（SwiftUIMacros）在完整 Xcode 里；若 xcode-select 指向
# Command Line Tools，自动探测常见 Xcode 安装路径并用 DEVELOPER_DIR 指过去。
if xcode-select -p 2>/dev/null | grep -q "CommandLineTools"; then
    for xcode in "/Applications/开发工具/Xcode.app" "/Applications/Xcode.app" "$HOME/Applications/Xcode.app"; do
        if [[ -d "$xcode/Contents/Developer" ]]; then
            export DEVELOPER_DIR="$xcode/Contents/Developer"
            echo "==> 使用完整 Xcode 工具链：$DEVELOPER_DIR"
            break
        fi
    done
fi

CONFIG="debug"
if [[ "${1:-}" == "--release" ]]; then
    CONFIG="release"
fi

echo "==> swift build (-c $CONFIG)"
swift build -c "$CONFIG"

# 不同 SwiftPM 版本的产物路径不同（.build/<triple>/release、.build/release、
# .build/out/Products/Release 等），统一用 find 定位
find_binary() {
    local name="$1"
    find "$ROOT/.build" -type f -name "$name" -perm +111 2>/dev/null | head -1
}

APP="$ROOT/build/MagnetMac.app"

echo "==> 组装 $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# 主程序
MAIN_BIN="$(find_binary MagnetMac)"
if [[ -z "$MAIN_BIN" ]]; then
    echo "错误：找不到构建产物 MagnetMac" >&2
    exit 1
fi
cp "$MAIN_BIN" "$APP/Contents/MacOS/MagnetMac"
chmod +x "$APP/Contents/MacOS/MagnetMac"

# Info.plist / PkgInfo
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"

# 应用图标（Resources/AppIcon.icns 亮色 + AppIconDark.icns 暗色运行时切换；
# 由 Scripts/make-icon.swift 生成，变体 i / k）
if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
    cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
if [ -f "$ROOT/Resources/AppIconDark.icns" ]; then
    cp "$ROOT/Resources/AppIconDark.icns" "$APP/Contents/Resources/AppIconDark.icns"
fi
printf 'APPL????' > "$APP/Contents/PkgInfo"

# 验收工具（不进 .app，放在 build/ 下便于脚本调用）
SMOKE_BIN="$(find_binary EngineSmoke)"
if [[ -n "$SMOKE_BIN" ]]; then
    cp "$SMOKE_BIN" "$ROOT/build/EngineSmoke"
    chmod +x "$ROOT/build/EngineSmoke"
fi

echo "==> ad-hoc 签名"
codesign --force --sign - "$APP" 2>/dev/null || {
    echo "    codesign 失败，尝试 --deep"
    codesign --force --deep --sign - "$APP"
}

echo "==> 注册 LaunchServices（magnet: 协议）"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "$LSREGISTER" ]]; then
    "$LSREGISTER" -f "$APP" 2>/dev/null || true
fi

echo ""
echo "完成：$APP"
echo "运行：open \"$APP\""

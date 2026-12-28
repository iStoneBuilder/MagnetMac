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
    find "$ROOT/.build" -type f -name "$name" -perm +111 -print -quit 2>/dev/null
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

# ── 引擎捆绑（MAS 沙盒要求子进程只能启动包内可执行文件；普通安装也零依赖）──
echo "==> 捆绑 transmission 引擎到 Contents/Frameworks"
ENGINE_DST="$APP/Contents/Frameworks"
mkdir -p "$ENGINE_DST"
TC_BIN="$(find -L "$(brew --prefix transmission-cli 2>/dev/null || echo /nonexistent)" -type f -name transmission-daemon -print -quit 2>/dev/null)"
BUNDLED_ENGINE=0
if [ -n "$TC_BIN" ]; then
    cp "$TC_BIN" "$ENGINE_DST/transmission-daemon"
    for lib in libevent-2.1.7.dylib libpsl.5.dylib libminiupnpc.21.dylib; do
        lib_path="$(find -L /opt/homebrew/opt /usr/local/opt -type f -name "$lib" -print -quit 2>/dev/null)"
        if [ -n "$lib_path" ]; then cp "$lib_path" "$ENGINE_DST/$lib"; fi
    done
    # daemon 的非系统动态库引用改写为 @loader_path（包内相对）
    otool -L "$ENGINE_DST/transmission-daemon" | tail -n +2 | awk '{print $1}' \
      | grep -vE "^(/usr/lib|/System)" | while read -r old; do
        name="$(basename "$old")"
        [ -f "$ENGINE_DST/$name" ] && install_name_tool -change "$old" "@loader_path/$name" "$ENGINE_DST/transmission-daemon"
    done
    for lib in "$ENGINE_DST"/*.dylib; do
        install_name_tool -id "@loader_path/$(basename "$lib")" "$lib" 2>/dev/null || true
    done
    BUNDLED_ENGINE=1
    xattr -cr "$ENGINE_DST" 2>/dev/null || true
else
    echo "    警告：未找到 transmission-daemon（Homebrew 未装？），跳过捆绑"
fi

# ── 离线翻译运行时捆绑（幂等：缓存目录 build/translate 已备则跳过下载/构建）──
# 模型 ~1GB 只下载一次进缓存；每次构建从缓存拷进 .app（APFS 克隆拷贝秒级）
echo "==> 捆绑离线翻译运行时（llama-server + Qwen 模型）"
TRANS_CACHE="$ROOT/build/translate"
RES_DST="$APP/Contents/Resources"
mkdir -p "$TRANS_CACHE" "$RES_DST"
if [ ! -f "$TRANS_CACHE/qwen.gguf" ]; then
    echo "    下载模型 qwen2.5-1.5b-instruct q4_k_m（~1GB，仅首次）…"
    curl -sL --retry 2 -o "$TRANS_CACHE/qwen.gguf.part" \
        "https://hf-mirror.com/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf"
    mv "$TRANS_CACHE/qwen.gguf.part" "$TRANS_CACHE/qwen.gguf"
fi
if [ ! -x "$TRANS_CACHE/llama-server" ]; then
    LLAMA_SRC="$ROOT/Scripts/.llama-src"
    LLAMA_BUILD="$ROOT/Scripts/.llama-build"
    if [ ! -d "$LLAMA_SRC/.git" ]; then
        git clone --depth 1 https://github.com/ggml-org/llama.cpp.git "$LLAMA_SRC"
    fi
    # DEVELOPER_DIR 路径含中文会让 CMake 编译器探测生成非法转义；llama.cpp 不需要完整 Xcode，单独 unset
    env -u DEVELOPER_DIR cmake -S "$LLAMA_SRC" -B "$LLAMA_BUILD" -DCMAKE_BUILD_TYPE=Release \
        -DBUILD_SHARED_LIBS=OFF -DGGML_METAL=ON -DLLAMA_CURL=OFF \
        -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF > /dev/null
    env -u DEVELOPER_DIR cmake --build "$LLAMA_BUILD" --target llama-server -j 8 > /dev/null
    LLAMA_BIN="$(find "$LLAMA_BUILD" -type f -name llama-server -perm +111 -print -quit)"
    cp "$LLAMA_BIN" "$TRANS_CACHE/llama-server"
    chmod +x "$TRANS_CACHE/llama-server"
fi
cp -c "$TRANS_CACHE/qwen.gguf" "$RES_DST/qwen.gguf" 2>/dev/null || cp -f "$TRANS_CACHE/qwen.gguf" "$RES_DST/qwen.gguf"
cp -c "$TRANS_CACHE/llama-server" "$RES_DST/llama-server" 2>/dev/null || cp -f "$TRANS_CACHE/llama-server" "$RES_DST/llama-server"
# llama-server 动态链接 brew openssl@4；沙盒读不了包外路径 → dylib 一起捆绑并改写 @loader_path
for lib in libssl.4.dylib libcrypto.4.dylib; do
    lib_path="$(find -L /opt/homebrew/opt/openssl@4/lib -type f -name "$lib" -print -quit 2>/dev/null)"
    if [ -n "$lib_path" ]; then cp "$lib_path" "$RES_DST/$lib"; fi
done
for target in "$RES_DST/llama-server" "$RES_DST/libssl.4.dylib" "$RES_DST/libcrypto.4.dylib"; do
    [ -f "$target" ] || continue
    otool -L "$target" | tail -n +2 | awk '{print $1}' | grep -E "^/opt/homebrew" | while read -r old; do
        name="$(basename "$old")"
        [ -f "$RES_DST/$name" ] && install_name_tool -change "$old" "@loader_path/$name" "$target"
    done
done
for lib in "$RES_DST"/libssl.4.dylib "$RES_DST"/libcrypto.4.dylib; do
    [ -f "$lib" ] && install_name_tool -id "@loader_path/$(basename "$lib")" "$lib" 2>/dev/null || true
done
codesign --force --sign - "$RES_DST/llama-server" 2>/dev/null || true
for lib in "$RES_DST"/libssl.4.dylib "$RES_DST"/libcrypto.4.dylib; do
    [ -f "$lib" ] && codesign --force --sign - "$lib" 2>/dev/null || true
done
xattr -cr "$RES_DST" 2>/dev/null || true

# ── entitlements / 隐私清单（构建时生成，不入仓库）──
echo "==> 生成 entitlements / PrivacyInfo"
mkdir -p "$ROOT/build"
cat > "$ROOT/build/entitlements-app.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.app-sandbox</key>
    <true/>
    <key>com.apple.security.network.client</key>
    <true/>
    <key>com.apple.security.network.server</key>
    <true/>
    <key>com.apple.security.files.downloads.read-write</key>
    <true/>
    <key>com.apple.security.files.user-selected.read-write</key>
    <true/>
</dict>
</plist>
PLIST
cat > "$ROOT/build/entitlements-daemon.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.inherit</key>
    <true/>
    <key>com.apple.security.network.client</key>
    <true/>
    <key>com.apple.security.network.server</key>
    <true/>
    <key>com.apple.security.files.downloads.read-write</key>
    <true/>
</dict>
</plist>
PLIST
cat > "$APP/Contents/Resources/PrivacyInfo.xcprivacy" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>NSPrivacyTracking</key>
    <false/>
    <key>NSPrivacyTrackingDomains</key>
    <array/>
    <key>NSPrivacyCollectedDataTypes</key>
    <array/>
    <key>NSPrivacyAccessedAPITypes</key>
    <array/>
</dict>
</plist>
PLIST

# ── 签名：先引擎（daemon 带 entitlements），后 app（带 App Sandbox）──
if [ "$BUNDLED_ENGINE" = "1" ]; then
    for lib in "$ENGINE_DST"/*.dylib; do
        codesign --force --sign - "$lib"
    done
    codesign --force --sign - --entitlements "$ROOT/build/entitlements-daemon.plist" "$ENGINE_DST/transmission-daemon"
fi
codesign --force --sign - --entitlements "$ROOT/build/entitlements-app.plist" "$APP" 2>/dev/null || {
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

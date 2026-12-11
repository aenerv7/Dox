#!/bin/bash
# 构建完整 App，不注册服务、不启动共享。
set -euo pipefail
cd "$(dirname "$0")"
identity=${CODESIGN_IDENTITY:--}
install=0
while (($#)); do
    case "$1" in
        --install) install=1; shift ;;
        --identity) identity=${2:?缺少签名身份}; shift 2 ;;
        --help|-h) echo 'build.sh [--identity 证书名称] [--install]'; exit ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done
[[ $identity != none ]] || identity=-
name=$(plutil -extract CFBundleDisplayName raw Resources/Info.plist)
executable=$(plutil -extract CFBundleExecutable raw Resources/Info.plist)
app="build/$name.app"
contents="$app/Contents"
resources=Resources
mkdir -p "$contents/MacOS" "$contents/Resources" "$contents/Library/LaunchDaemons"
swift build -c release
bin=$(swift build -c release --show-bin-path)
cp "$bin/$executable" "$bin/SharingHelper" "$contents/MacOS/"
cp "$resources/Info.plist" "$contents/"
cp "$resources/AppIcon.icns" "$resources/MenuTemplate.png" "$resources/MenuTemplate@2x.png" "$contents/Resources/"
cp -R "$resources/"*.lproj "$contents/Resources/"
cp "$resources/"*.watchdog.plist "$contents/Library/LaunchDaemons/"
plutil -lint "$contents/Info.plist" "$contents/Library/LaunchDaemons/"*.plist
id=$(plutil -extract CFBundleIdentifier raw "$contents/Info.plist")
codesign --force --timestamp=none --sign "$identity" --identifier "$id.watchdog" "$contents/MacOS/SharingHelper"
codesign --force --timestamp=none --sign "$identity" "$app"
codesign --verify --deep --strict "$app"
echo "$(pwd)/$app"

if ((install)); then
    destination="/Applications/$name.app"
    if [[ -e "$destination" ]]; then
        echo "已有 $destination；请先在旧版中注销保活和登录项、退出后再替换。" >&2
        exit 1
    fi
    ditto "$app" "$destination"
    open "$destination"
fi

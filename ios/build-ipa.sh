#!/usr/bin/env bash
# 在 Mac 上编译并导出 ad-hoc 签名的 IPA（无需开发者账号）
set -euo pipefail
cd "$(dirname "$0")"

echo "→ 使用 Xcode: $(xcodebuild -version | head -1)"
mkdir -p build

xcodebuild \
  -project OpenCodeRemote.xcodeproj \
  -scheme OpenCodeRemote \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$PWD/build/OpenCodeRemote.xcarchive" \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=NO \
  DEVELOPMENT_TEAM="" \
  clean archive

xcodebuild -exportArchive \
  -archivePath "$PWD/build/OpenCodeRemote.xcarchive" \
  -exportPath "$PWD/build/export" \
  -exportOptionsPlist ExportOptions.plist

IPA=$(find "$PWD/build/export" -name '*.ipa' | head -1)
echo ""
echo "✅ IPA 已生成: $IPA"
echo "   大小: $(du -h "$IPA" | cut -f1)"
echo ""
echo "安装方式：Xcode → Window → Devices and Simulators → 选 iPhone → + 添加该 IPA"
echo "或用 AltStore / Sideloadly 侧载（ad-hoc 签名有效期 7 天，到期重签即可）"

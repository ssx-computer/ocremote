#!/usr/bin/env bash
# 编译 ocbridge 全平台
set -e
cd "$(dirname "$0")"
OUT=../bin
mkdir -p "$OUT"

build() {
  local GOOS=$1 GOARCH=$2 EXT=$3
  echo "→ $GOOS/$GOARCH"
  if [ "$GOOS" = "windows" ]; then
    # -H=windowsgui：无控制台窗口，系统托盘 + GUI 模式静默运行
    CGO_ENABLED=0 GOOS=$GOOS GOARCH=$GOARCH go build -ldflags "-s -w -H=windowsgui" -o "$OUT/ocbridge_${GOOS}_${GOARCH}${EXT}" .
  else
    CGO_ENABLED=0 GOOS=$GOOS GOARCH=$GOARCH go build -ldflags "-s -w" -o "$OUT/ocbridge_${GOOS}_${GOARCH}${EXT}" .
  fi
}

build windows amd64 .exe
build linux   amd64 ""
build darwin  amd64 ""
build darwin  arm64 ""

echo "完成，产物在 $OUT/"
ls -la "$OUT/"

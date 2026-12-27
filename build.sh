#!/usr/bin/env bash
# Build RFPCore (roothide)
#
# Chạy được trên macOS, Linux (WSL2) và trên chính máy jailbreak.
# BẮT BUỘC dùng Theos của roothide, không phải theos/theos gốc:
#   git clone --recursive https://github.com/roothide/theos.git ~/theos
#   ~/theos/bin/install-sdk latest
# Lý do: scheme "roothide" chỉ tồn tại ở ~/theos/vendor/mod/roothide.
set -e

cd "$(dirname "$0")"

if [ -z "$THEOS" ]; then
  export THEOS="$HOME/theos"
fi

if [ ! -d "$THEOS/makefiles" ]; then
  echo "[!] Không tìm thấy Theos ở: $THEOS"
  echo "    git clone --recursive https://github.com/roothide/theos.git ~/theos"
  echo "    export THEOS=~/theos"
  echo "    ~/theos/bin/install-sdk latest"
  exit 1
fi

if [ ! -d "$THEOS/vendor/mod/roothide" ]; then
  echo "[!] Theos này KHÔNG có scheme roothide (đây là theos/theos gốc)."
  echo "    Cài bản fork: git clone --recursive https://github.com/roothide/theos.git ~/theos"
  exit 1
fi

echo "[*] THEOS  = $THEOS"
echo "[*] SCHEME = roothide (package arch iphoneos-arm64e)"
echo "[*] Đang build..."

make clean >/dev/null 2>&1 || true
make package THEOS_PACKAGE_SCHEME=roothide FINALPACKAGE=1 DEBUG=0

echo
echo "[OK] File .deb:"
ls -1 packages/*.deb 2>/dev/null || echo "    (không thấy .deb - xem log phía trên)"

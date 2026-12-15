#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

echo "=== OpenWrt U-Boot 2026.07 MT7621 reference build ==="

# U-Boot 2026.07 needs Python 3; the workflow's Yuzhii step switches
# /usr/bin/python to Python 2, so restore Python 3 and install host tools.
sudo apt-get update
sudo apt-get install -y \
  build-essential bison flex libssl-dev libgnutls28-dev \
  python3-dev python3-pip python3-setuptools python3-pyelftools python3-ply \
  swig device-tree-compiler xz-utils bc libelf-dev uuid-dev pkg-config
sudo ln -sf /usr/bin/python3 /usr/bin/python

# Find the MIPS toolchain downloaded by the workflow, or fetch it.
GCC="$(find "$ROOT" -name 'mipsel-openwrt-linux-musl-gcc' -print -quit || true)"
if [ -z "$GCC" ]; then
  curl -L --fail -o toolchain.tar.xz \
    https://github.com/DragonBluep/uboot-mt7621/releases/download/20230517/openwrt-toolchain-ramips-mt7621_gcc-12.3.0_musl.Linux-x86_64.tar.xz
  tar -xJf toolchain.tar.xz
  GCC="$(find "$ROOT" -name 'mipsel-openwrt-linux-musl-gcc' -print -quit)"
fi
if [ -z "$GCC" ]; then
  echo "ERROR: MIPS toolchain not found"
  find "$ROOT" -maxdepth 6 -name '*mipsel*gcc*' | head -20 || true
  exit 1
fi
CROSS_COMPILE="$(dirname "$GCC")/mipsel-openwrt-linux-musl-"
echo "CROSS_COMPILE=$CROSS_COMPILE"

if [ ! -d u-boot-2026.07 ]; then
  curl -L --fail -o u-boot.tar.gz \
    https://github.com/u-boot/u-boot/archive/refs/tags/v2026.07.tar.gz
  tar -xzf u-boot.tar.gz
fi

if [ ! -d openwrt-src/package/boot/uboot-mediatek/patches ]; then
  rm -rf openwrt-src
  git clone --depth 1 --filter=blob:none --sparse \
    https://github.com/openwrt/openwrt.git openwrt-src
  git -C openwrt-src sparse-checkout set --no-cone 'package/boot/uboot-mediatek/'
  git -C openwrt-src fetch --depth 1 --filter=blob:none origin \
    14d187f4a3c45fd917881070da15691f3243629d
  git -C openwrt-src checkout FETCH_HEAD
fi

PATCHES="$ROOT/openwrt-src/package/boot/uboot-mediatek/patches"

if [ ! -f u-boot-2026.07/.openwrt-patches-applied ]; then
  cd u-boot-2026.07
  for p in $(ls "$PATCHES"/*.patch | sort); do
    echo "== $(basename "$p")"
    patch -p1 --batch --forward --no-backup-if-mismatch < "$p" || exit 1
  done
  touch .openwrt-patches-applied
  cd "$ROOT"
fi

# ZR-2660 board files and small Makefile patch
cp "$ROOT/openwrt-uboot/mediatek,mt7621-zr2660.dts" "$ROOT/u-boot-2026.07/arch/mips/dts/"
cp "$ROOT/openwrt-uboot/mt7621_zr2660_defconfig" "$ROOT/u-boot-2026.07/configs/"
mkdir -p "$ROOT/u-boot-2026.07/defenvs"
cp "$ROOT/openwrt-uboot/zr2660_env" "$ROOT/u-boot-2026.07/defenvs/zr2660_env"
cp "$ROOT/openwrt-uboot/board_nmbm.c" "$ROOT/u-boot-2026.07/arch/mips/mach-mtmips/mt7621/"
DTSMAKE="$ROOT/u-boot-2026.07/arch/mips/dts/Makefile"
if ! grep -q 'mediatek,mt7621-zr2660.dtb' "$DTSMAKE"; then
  if grep -q 'mediatek,mt7621-nand-rfb.dtb' "$DTSMAKE"; then
    sed -i '/mediatek,mt7621-nand-rfb.dtb/a dtb-$(CONFIG_BOARD_MT7621_NAND_RFB) += mediatek,mt7621-zr2660.dtb' "$DTSMAKE"
  else
    echo 'dtb-$(CONFIG_BOARD_MT7621_NAND_RFB) += mediatek,mt7621-zr2660.dtb' >> "$DTSMAKE"
  fi
fi
MTMAKE="$ROOT/u-boot-2026.07/arch/mips/mach-mtmips/mt7621/Makefile"
if ! grep -q 'board_nmbm.o' "$MTMAKE"; then
  printf '\nifneq ($(CONFIG_XPL_BUILD),y)\nobj-$(CONFIG_NMBM_MTD) += board_nmbm.o\nendif\n' >> "$MTMAKE"
fi

# MediaTek TCP/HTTP/DHCP/DNS/TELNET stack from Yuzhii MT798x U-Boot
cp "$ROOT/openwrt-uboot/mtk-net/net/"*.c "$ROOT/u-boot-2026.07/net/"
cp "$ROOT/openwrt-uboot/mtk-net/net/"*.h "$ROOT/u-boot-2026.07/net/"
cp "$ROOT/openwrt-uboot/mtk-net/include/net/"*.h "$ROOT/u-boot-2026.07/include/net/"
cp "$ROOT/openwrt-uboot/mtk-net/include/net_abort.h" "$ROOT/u-boot-2026.07/include/"
if ! grep -q 'config MTK_TCP' "$ROOT/u-boot-2026.07/net/Kconfig"; then
  cat "$ROOT/openwrt-uboot/mtk-net/Kconfig.mtk" >> "$ROOT/u-boot-2026.07/net/Kconfig"
fi
if ! grep -q 'mtk_tcp.o' "$ROOT/u-boot-2026.07/net/Makefile"; then
  cat "$ROOT/openwrt-uboot/mtk-net/Makefile.mtk" >> "$ROOT/u-boot-2026.07/net/Makefile"
fi
if ! grep -q 'void arp_wait_clear' "$ROOT/u-boot-2026.07/net/arp.c"; then
  cat >> "$ROOT/u-boot-2026.07/net/arp.c" <<'EOF'

void arp_wait_clear(void)
{
	net_arp_wait_packet_ip.s_addr = 0;
	net_arp_wait_reply_ip.s_addr = 0;
	arp_wait_packet_ethaddr = NULL;
	arp_wait_tx_packet_size = 0;
	arp_wait_try = 0;
}
EOF
fi
if ! grep -q 'void arp_wait_clear(void);' "$ROOT/u-boot-2026.07/net/arp.h"; then
  echo 'void arp_wait_clear(void);' >> "$ROOT/u-boot-2026.07/net/arp.h"
fi

# Yuzhii MT798x failsafe Web UI and its board compatibility headers
cp -r "$ROOT/openwrt-uboot/failsafe" "$ROOT/u-boot-2026.07/failsafe"
cp -r "$ROOT/openwrt-uboot/include/failsafe" "$ROOT/u-boot-2026.07/include/"
# Install the Node.js tools used to minify/compress the embedded Web UI.
(cd "$ROOT/u-boot-2026.07/failsafe/embedded" && npm ci --no-audit --no-fund)
mkdir -p "$ROOT/u-boot-2026.07/board/mediatek/common"
cp "$ROOT/openwrt-uboot/board/mediatek/common/"*.h "$ROOT/u-boot-2026.07/board/mediatek/common/"
if ! grep -q 'source "failsafe/Kconfig"' "$ROOT/u-boot-2026.07/Kconfig"; then
  echo 'source "failsafe/Kconfig"' >> "$ROOT/u-boot-2026.07/Kconfig"
fi
if ! grep -q 'libs-$(CONFIG_WEBUI_FAILSAFE) += failsafe/' "$ROOT/u-boot-2026.07/Makefile"; then
  sed -i '/^libs-y.*sort.*libs-y/i libs-$(CONFIG_WEBUI_FAILSAFE) += failsafe/' "$ROOT/u-boot-2026.07/Makefile"
fi

if [ ! -f u-boot-2026.07/mt7621_stage_sram.bin ]; then
  curl -L --fail -o u-boot-2026.07/mt7621_stage_sram.bin \
    https://raw.githubusercontent.com/mtk-openwrt/mt7621-lowlevel-preloader/master/mt7621_stage_sram_noprint.bin
fi

cd u-boot-2026.07
make mt7621_zr2660_defconfig
scripts/config --disable TOOLS_KWBIMAGE --disable TOOLS_LIBCRYPTO --disable TOOLS_MKEFICAPSULE || true
make olddefconfig
make -j"$(nproc)" CROSS_COMPILE="$CROSS_COMPILE" 2>&1 | tee build.log

mkdir -p "$ROOT/archive"
cp u-boot-mt7621.bin "$ROOT/archive/u-boot-mt7621.bin"
[ -f u-boot.bin ] && cp u-boot.bin "$ROOT/archive/u-boot.bin" || true
cp .config "$ROOT/archive/u-boot-mt7621.config"
cp build.log "$ROOT/archive/openwrt-u-boot-build.log"
echo "=== Build complete; artifacts in archive/ ==="

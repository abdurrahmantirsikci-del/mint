#!/bin/bash
# BloodReaper+ kernel, T507 (gta4l)
set -euo pipefail
sudo apt-get update -qq
sudo apt-get install -y -qq clang lld llvm gcc-aarch64-linux-gnu gcc-arm-linux-gnueabi bc bison flex libssl-dev libelf-dev >/dev/null
git clone --depth=1 --recurse-submodules "$REPO" k
cd k
# LTE defconfig'i bul (wifi olani alma)
C=arch/arm64/configs
DEF=$(cd $C && find . -type f -name '*gta4l*' ! -name '*wifi*' | head -n1 | sed 's|^\./||')
if [ -z "$DEF" ]; then
  echo "HATA: gta4l (LTE) defconfig yok. Mevcutlar:"; find $C -type f; exit 1
fi
echo "defconfig: $DEF"
M=(O=out ARCH=arm64 CC=clang LD=ld.lld AR=llvm-ar NM=llvm-nm OBJCOPY=llvm-objcopy
   CLANG_TRIPLE=aarch64-linux-gnu- CROSS_COMPILE=aarch64-linux-gnu-
   CROSS_COMPILE_ARM32=arm-linux-gnueabi- KCFLAGS=-Wno-error)
make "${M[@]}" "$DEF"
scripts/config --file out/.config -e EROFS_FS -e EROFS_FS_ZIP
make "${M[@]}" olddefconfig
make "${M[@]}" -j"$(nproc)" Image
mkdir -p ../kernel && cp out/arch/arm64/boot/Image out/.config ../kernel/

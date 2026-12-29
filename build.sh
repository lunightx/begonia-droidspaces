#!/usr/bin/env bash
# Сборка Suzaku (begonia) с опциями Droidspaces и упаковка в AnyKernel3
set -euo pipefail
ROOT=$PWD
W=$ROOT/work
KREPO=${KREPO:-https://github.com/WuXing90/begonia_kernel_dev}
KBRANCH=${KBRANCH:-Suzaku-bka}
CLANG_URL=${CLANG_URL:-https://github.com/llvm/llvm-project/releases/download/llvmorg-21.1.0/LLVM-21.1.0-Linux-X64.tar.xz}

mkdir -p "$W/clang"; cd "$W"
[ -d kernel ] || git clone --depth=1 --recurse-submodules -b "$KBRANCH" "$KREPO" kernel
[ -d ds ] || git clone --depth=1 https://github.com/ravindu644/Droidspaces-OSS ds
[ -d ak3 ] || git clone --depth=1 https://github.com/osm0sis/AnyKernel3 ak3
[ -x clang/bin/clang ] || curl -fL "$CLANG_URL" | tar -xJ -C clang --strip-components=1
export PATH="$W/clang/bin:$PATH"

cd kernel
# Патчи Droidspaces для non-GKI
for p in "$W"/ds/Documentation/resources/kernel-patches/non-GKI/*.patch; do
  [ -e "$p" ] || { echo "Патчи не найдены"; exit 1; }
  if patch -p1 -N --dry-run < "$p" >/dev/null; then
    patch -p1 -N < "$p"
  else
    echo "ПРОПУЩЕН патч (уже есть или не подходит): $(basename "$p")" | tee -a "$W/skipped.txt"
  fi
done

# drvgen.mk: при пустом списке DTB временный файл не создаётся и mv падает
sed -i -E 's/^\trm -f \$@\.tmp[[:space:]]*$/&\n\ttouch $@.tmp/' scripts/drvgen/drvgen.mk
grep -q 'touch \$@\.tmp' scripts/drvgen/drvgen.mk || { echo "drvgen.mk не исправлен:"; sed -n '75,120p' scripts/drvgen/drvgen.mk; exit 1; }
mkdir -p out
cp "$ROOT/suzaku.config" out/.config
NEED="SYSVIPC POSIX_MQUEUE IPC_NS PID_NS UTS_NS NET_NS USER_NS DEVTMPFS CGROUP_DEVICE CGROUP_PIDS"
for o in $NEED CFS_BANDWIDTH OVERLAY_FS VETH BRIDGE MACVLAN IP6_NF_NAT \
         IP6_NF_TARGET_MASQUERADE NETFILTER_XT_MATCH_ADDRTYPE \
         TCP_CONG_ADVANCED TCP_CONG_BBR NET_SCH_FQ; do
  scripts/config --file out/.config -e "$o"
done
# BBR по умолчанию
scripts/config --file out/.config -e DEFAULT_BBR --set-str DEFAULT_TCP_CONG bbr

M=(O=out ARCH=arm64 CC=clang LD=ld.lld AR=llvm-ar NM=llvm-nm
   OBJCOPY=llvm-objcopy OBJDUMP=llvm-objdump STRIP=llvm-strip
   CLANG_TRIPLE=aarch64-linux-gnu- CROSS_COMPILE=aarch64-linux-gnu-
   CROSS_COMPILE_ARM32=arm-linux-gnueabi-)
# Маски ядер MT6785: 6x A55 (0-5) и 2x A76 (6-7); в конфиге V2 этих опций нет
T=$(grep -rhA2 --include='Kconfig*' '^config LITTLE_CPU_MASK' . | grep -owE 'hex|int' | head -1 || true)
if [ "$T" = int ]; then L=63; B=192; else L=0x3f; B=0xc0; fi
scripts/config --file out/.config --set-val LITTLE_CPU_MASK "$L" --set-val BIG_CPU_MASK "$B"
make "${M[@]}" olddefconfig
echo "Оставшиеся новые опции:"; make "${M[@]}" listnewconfig || true
grep -E '^CONFIG_(LITTLE|BIG)_CPU_MASK=' out/.config || true
for o in $NEED; do
  grep -q "^CONFIG_$o=y" out/.config || { echo "Не включилось: $o"; exit 1; }
done
make -j"$(nproc)" "${M[@]}" Image.gz-dtb 2>&1 | tee "$W/build.log"

cp out/arch/arm64/boot/Image.gz-dtb "$W/ak3/"
cat > "$W/ak3/anykernel.sh" <<'AK'
properties() { '
kernel.string=Suzaku Droidspaces (begonia)
do.devicecheck=1
do.cleanup=1
device.name1=begonia
device.name2=begoniain
'; }
BLOCK=/dev/block/by-name/boot;
IS_SLOT_DEVICE=0;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;
. tools/ak3-core.sh;
split_boot;
flash_boot;
AK
cd "$W/ak3"
zip -r9 "$ROOT/Suzaku-Droidspaces-begonia.zip" . -x '.git*' README.md
echo "Готово: $ROOT/Suzaku-Droidspaces-begonia.zip"

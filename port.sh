#!/bin/sh
# T500 One UI 8.5 -> T507 TASLAK port. Alpine container icinde calisir.
set -eu
apk add -q $(apk search -q android-tools | grep -v completion) erofs-utils e2fsprogs e2fsprogs-extra cpio python3 curl unzip lz4 7zip py3-pip diffutils
pip install -q --break-system-packages gdown
mkdir -p /w/rom /w/stock /w/out /work/result
cd /w

fetch() { # url klasor
  gdown "$1" -O "$2/dl"
  cd "$2"
  7z x -y dl >/dev/null && rm dl
  # ic ice arsivleri ac (zip -> AP tar.md5 gibi)
  for f in $(find . -name '*.zip' -o -name '*.7z' -o -name '*.tar' -o -name '*.tar.md5' -o -name '*.xz'); do
    case "$(basename "$f")" in BL_*|CP_*|CSC_*|HOME_CSC_*) continue;; esac
    7z x -y "$f" >/dev/null && rm "$f"
  done
  lz=$(find . -name 'super.img.lz4' | head -n1)
  [ -z "$lz" ] || lz4 -d --rm "$lz" "${lz%.lz4}"
  s=$(find . -name 'super.img' | head -n1)
  [ -n "$s" ] || { echo "HATA: super.img bulunamadi"; find .; exit 1; }
  simg2img "$s" raw.img 2>/dev/null && rm "$s" || mv "$s" raw.img
  lpdump raw.img > lpdump.txt
  mkdir parts && lpunpack raw.img parts && rm raw.img
  cd /w
}

fetch "$ROM_URL" rom
fetch "$STOCK_URL" stock
cp rom/lpdump.txt /work/result/lpdump_rom.txt
cp stock/lpdump.txt /work/result/lpdump_t507.txt

# vendor farklarini raporla (erofs/seccomp yamalarini bulmak icin)
for d in rom stock; do
  mkdir $d/vendor
  fsck.erofs --extract=$d/vendor $d/parts/vendor.img >/dev/null 2>&1 ||
    7z x -y -o$d/vendor $d/parts/vendor.img >/dev/null || echo "UYARI: $d vendor acilamadi"
done
diff -rq stock/vendor rom/vendor > /work/result/vendor_dosyalar.txt 2>&1 || true
diff -ru stock/vendor/etc rom/vendor/etc 2>/dev/null | grep -v '^Binary' > /work/result/vendor_etc.diff || true
rm -rf rom/vendor stock/vendor

# ROM'dan sadece system, system_ext, product al
for p in system system_ext product; do
  [ -f rom/parts/$p.img ] && mv rom/parts/$p.img stock/parts/$p.img
done
rm -rf rom/parts

# --- erofs fstab yamasi ---
curl -fsSL -o m.apk https://github.com/topjohnwu/Magisk/releases/download/v28.1/Magisk-v28.1.apk
unzip -p m.apk lib/x86_64/libmagiskboot.so > /bin/magiskboot; chmod +x /bin/magiskboot
fstab_patch() { # ext4 satirinin onune erofs satiri ekle
  awk '$1!~/^#/ && $3=="ext4" && $2~/^\/(system|system_ext|vendor|product|odm)?$/ {l=$0; $3="erofs"; $4="ro"; print; print l; next} {print}' "$1"
}
V=stock/parts/vendor.img
if dumpe2fs -h $V >/dev/null 2>&1; then
  truncate -s +64M $V
  e2fsck -fy $V >/dev/null || true
  resize2fs $V >/dev/null
  e2fsck -fy -E unshare_blocks $V >/dev/null || true
  mkdir mnt && mount -o loop,rw $V mnt
  for f in mnt/etc/fstab*; do
    [ -f "$f" ] || continue
    fstab_patch "$f" > t && cat t > "$f"   # cat: SELinux etiketi korunur
  done
  umount mnt
  e2fsck -fy $V >/dev/null || true
  resize2fs -M $V >/dev/null
else
  echo "UYARI: vendor ext4 degil, fstab yamasi atlandi" | tee /work/result/UYARI.txt
fi

# --- boot.img: T507 ramdisk/dtb + derlenen kernel ---
get() { f=$(find stock -name "$1.lz4" | head -n1); [ -n "$f" ] && lz4 -dc "$f" > "$1"; }
get boot.img
mkdir b && cd b
magiskboot unpack ../boot.img
cp /work/kernel/Image kernel
if [ -f ramdisk.cpio ]; then
  for p in $(cpio -it < ramdisk.cpio 2>/dev/null | grep 'fstab\.'); do
    magiskboot cpio ramdisk.cpio "extract $p f"
    fstab_patch f > t
    magiskboot cpio ramdisk.cpio "add 0644 $p t"
  done
fi
magiskboot repack ../boot.img ../boot.new
cd ..

# super boyutlarini T507'den oku
SIZE=$(awk '/Block device table/{b=1} b && /Size:/{print $2; exit}' stock/lpdump.txt)
set -- $(awk '/Group table/{g=1} g && /Name:/{n=$2} g && /Maximum size:/ && $3>0{print n, $3; exit}' stock/lpdump.txt)
GROUP=$1; GMAX=$2
ARGS=""
for img in stock/parts/*.img; do
  p=$(basename $img .img); s=$(stat -c %s $img)
  [ "$s" -gt 0 ] || continue
  ARGS="$ARGS --partition $p:readonly:$s:$GROUP --image $p=$img"
done
lpmake --metadata-size 65536 --metadata-slots 2 --device super:$SIZE \
  --group $GROUP:$GMAX $ARGS --sparse --output out/super.img
# --- Odin AP paketi ---
mkdir ap
find stock -maxdepth 1 -name '*.lz4' -exec cp {} ap/ \;
[ -d stock/meta-data ] && cp -r stock/meta-data ap/
pack() { rm -f ap/$2.lz4; lz4 -q -B6 --content-size $1 ap/$2.lz4; }
pack boot.new boot.img
pack out/super.img super.img
avbtool make_vbmeta_image --flags 2 --padding_size 4096 --output vbmeta.new
pack vbmeta.new vbmeta.img
if [ -n "${RECOVERY_URL:-}" ]; then
  gdown "$RECOVERY_URL" -O recovery.new
  pack recovery.new recovery.img
fi
ls ap/recovery.img.lz4   # recovery yoksa dur
cd ap && tar -H ustar -cf /work/result/AP-One_UI_8.tar *

#!/bin/sh
# 特権付き alpine:3.25 コンテナ内で、vm/build-image.sh が作った rootfs / vmlinuz / initramfs から
# インストーラー入りライブ ISO (pomeranian-os.iso) を作る。
#
# ISO の中身:
#   /boot/vmlinuz            カーネル (linux-lts)
#   /boot/initramfs          カスタム initramfs (ライブ: ISO の squashfs を loop mount /
#                            インストール済み: マーカーで squashfs パーティションを探索。どちらも tmpfs overlay)
#   /live/root.squashfs      読み取り専用ルート (zstd)
#   /isolinux/*              BIOS ブート (isolinux + menu.c32)。既定はインストール、live も選べる
set -eu

WORK=/work
ROOT=$WORK/rootfs
KIT=/kit

apk add --no-cache squashfs-tools xorriso cpio gzip >/dev/null 2>&1

if [ ! -d "$ROOT" ] || [ ! -f "$WORK/vmlinuz" ] || [ ! -f "$WORK/initramfs" ]; then
	echo "ERROR: rootfs / vmlinuz / initramfs がありません。先に vm/build-image.sh を実行してください" >&2
	exit 1
fi

echo "==> root.squashfs を作成 (読み取り専用ルート, zstd)"
rm -f "$WORK/root.squashfs"
mksquashfs "$ROOT" "$WORK/root.squashfs" -comp zstd -noappend -quiet

echo "==> ライブ用 initramfs (initramfs-live) を作成"
IR=$WORK/initramfs-live-tree
rm -rf "$IR"
mkdir -p "$IR"
(cd "$IR" && gzip -dc "$WORK/initramfs" | cpio -idmu --quiet)
# mkinitfs の initramfs に入っている busybox の applet を /usr/bin にリンクしておく
for a in mount umount mkdir sleep losetup mknod cat ls blkid switch_root sync; do
	if [ ! -e "$IR/usr/bin/$a" ]; then
		ln -s busybox "$IR/usr/bin/$a"
	fi
done
cp "$KIT/vm/live-init.sh" "$IR/init"
chmod 755 "$IR/init"
(cd "$IR" && find . -print0 | cpio --null -o -H newc --quiet | gzip -9) > "$WORK/initramfs-live"

echo "==> ISO ステージを作成"
STAGE=$WORK/iso-stage
rm -rf "$STAGE"
mkdir -p "$STAGE/boot" "$STAGE/live" "$STAGE/isolinux"
cp "$WORK/vmlinuz" "$STAGE/boot/vmlinuz"
# ライブ起動とインストール済み起動の両方で同じカスタム initramfs を使う
cp "$WORK/initramfs-live" "$STAGE/boot/initramfs"
cp "$WORK/root.squashfs" "$STAGE/live/root.squashfs"

SYS=$ROOT/usr/share/syslinux
if [ ! -f "$SYS/isolinux.bin" ] || [ ! -f "$SYS/isohdpfx.bin" ]; then
	echo "ERROR: syslinux のファイルが見つかりません: $SYS" >&2
	exit 1
fi
for f in isolinux.bin ldlinux.c32 menu.c32 libcom32.c32 libutil.c32; do
	cp "$SYS/$f" "$STAGE/isolinux/$f"
done
cat > "$STAGE/isolinux/isolinux.cfg" <<'EOF'
UI menu.c32
PROMPT 0
TIMEOUT 60
DEFAULT install
MENU TITLE Pomeranian OS

LABEL install
  MENU LABEL Install Pomeranian OS to disk (erases the selected disk)
  KERNEL /boot/vmlinuz
  APPEND initrd=/boot/initramfs pomeranian.live=1 pomeranian.mode=install console=tty0

LABEL live
  MENU LABEL Live boot (try Pomeranian OS without installing)
  KERNEL /boot/vmlinuz
  APPEND initrd=/boot/initramfs pomeranian.live=1 pomeranian.mode=live console=tty0
EOF

echo "==> pomeranian-os.iso を作成 (BIOS/isohybrid)"
rm -f "$WORK/pomeranian-os.iso"
xorriso -as mkisofs \
	-o "$WORK/pomeranian-os.iso" \
	-V "POMERANIAN_LIVE" \
	-isohybrid-mbr "$SYS/isohdpfx.bin" \
	-b isolinux/isolinux.bin -c isolinux/boot.cat \
	-no-emul-boot -boot-load-size 4 -boot-info-table \
	"$STAGE" > "$WORK/xorriso.log" 2>&1 || { tail -20 "$WORK/xorriso.log" >&2; exit 1; }

chmod 644 "$WORK/pomeranian-os.iso" "$WORK/root.squashfs" "$WORK/initramfs-live"
echo "BUILD_ISO_DONE"
ls -lh "$WORK/pomeranian-os.iso" "$WORK/root.squashfs" "$WORK/initramfs-live"

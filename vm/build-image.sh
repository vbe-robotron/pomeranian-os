#!/bin/sh
# 特権付き alpine:3.25 コンテナ内で実行し、ポメラニアンOSの起動可能な ext4 ディスクイメージを作る。
# ループデバイスや mount -o loop を使わず、chroot で構築 → mke2fs -d でイメージ化する。
set -eu

WORK=/work
ROOT=$WORK/rootfs
MOUNTED=0

cleanup() {
	if [ "$MOUNTED" = 1 ]; then
		umount "$ROOT/dev/pts" 2>/dev/null || true
		umount "$ROOT/dev" 2>/dev/null || true
		umount "$ROOT/proc" 2>/dev/null || true
		umount "$ROOT/sys" 2>/dev/null || true
	fi
}
trap cleanup EXIT

apk add --no-cache e2fsprogs >/dev/null 2>&1

echo "==> minirootfs を展開"
rm -rf "$ROOT"
mkdir -p "$ROOT"
tar -xzf "$WORK/alpine-minirootfs-3.25.1-x86_64.tar.gz" -C "$ROOT"

cp /etc/resolv.conf "$ROOT/etc/resolv.conf"
cat > "$ROOT/etc/apk/repositories" <<'EOF'
https://dl-cdn.alpinelinux.org/alpine/v3.25/main
https://dl-cdn.alpinelinux.org/alpine/v3.25/community
EOF

rm -rf "$ROOT/root/pomeranian-os"
cp -a /kit "$ROOT/root/pomeranian-os"
cp /kit/vm/build-in-chroot.sh "$ROOT/root/build-in-chroot.sh"
chmod +x "$ROOT/root/build-in-chroot.sh"

echo "==> chroot でインストール"
mount --bind /dev "$ROOT/dev"
mount --bind /proc "$ROOT/proc"
mount --bind /sys "$ROOT/sys"
mkdir -p "$ROOT/dev/pts"
mount -t devpts devpts "$ROOT/dev/pts" 2>/dev/null || true
MOUNTED=1

chroot "$ROOT" /bin/sh /root/build-in-chroot.sh

umount "$ROOT/dev/pts" 2>/dev/null || true
umount "$ROOT/dev" "$ROOT/proc" "$ROOT/sys"
MOUNTED=0

echo "==> カーネルと initramfs を取り出す (linux-lts)"
rm -f "$WORK/vmlinuz-virt" "$WORK/initramfs-virt" "$WORK/vmlinuz" "$WORK/initramfs"
cp -L "$ROOT/boot/vmlinuz-lts" "$WORK/vmlinuz"
cp -L "$ROOT/boot/initramfs-lts" "$WORK/initramfs"

echo "==> ext4 ディスクイメージを作成 (3G)"
rm -f "$WORK/disk.raw"
mke2fs -q -t ext4 -F -L pomera -d "$ROOT" "$WORK/disk.raw" 3G

echo "==> テスト用 SD カードイメージを作成 (ext4, 64MB, ラベル POMERA_SD)"
rm -f "$WORK/sd-test.img"
mke2fs -q -t ext4 -F -L POMERA_SD "$WORK/sd-test.img" 64M

chmod 644 "$WORK/vmlinuz" "$WORK/initramfs" "$WORK/disk.raw" "$WORK/sd-test.img"
echo "BUILD_IMAGE_DONE"
ls -lh "$WORK/disk.raw" "$WORK/vmlinuz" "$WORK/initramfs" "$WORK/sd-test.img"

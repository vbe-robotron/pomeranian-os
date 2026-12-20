#!/bin/sh
# イメージ内 (chroot) で実行されるインストールスクリプト
set -eu
export PATH=/usr/sbin:/usr/bin:/sbin:/bin

echo "==> alpine-base と linux-virt をインストール"
apk update
apk add alpine-base linux-virt

echo "==> ポメラニアンOS セットアップ (-c -l: chroot 用モード + Leafpad)"
sh /root/pomeranian-os/setup-pomeranian.sh -c -l

echo "==> udev の init スクリプトを登録 (setup-devd udev 相当)"
rc-update del mdev sysinit 2>/dev/null || true
rc-update del hwdrivers sysinit 2>/dev/null || true
for s in udev udev-trigger udev-settle; do
	rc-update add "$s" sysinit
done
rc-update add udev-postmount default

echo "==> 状態確認"
for r in sysinit boot default; do
	printf 'runlevel %s:' "$r"
	for s in /etc/runlevels/"$r"/*; do
		[ -e "$s" ] && printf ' %s' "${s##*/}"
	done
	echo
done
echo "--- /etc/mkinitfs/mkinitfs.conf"
cat /etc/mkinitfs/mkinitfs.conf 2>/dev/null || echo "(none)"
echo "--- /usr/share/kernel"
ls -la /usr/share/kernel/* 2>/dev/null || true
echo "--- /boot"
ls -la /boot
echo "--- modules (drm / virtio)"
uname -r 2>/dev/null || true
find /lib/modules -path '*/drivers/gpu/drm/*' -type f 2>/dev/null | head -30
find /lib/modules -name 'virtio_gpu*' -o -name 'bochs*' -o -name 'virtio_blk*' 2>/dev/null | head
echo "--- /etc/inittab tty1"
grep '^tty1' /etc/inittab

#!/bin/sh
# イメージ内 (chroot) で実行されるインストールスクリプト
set -eu
export PATH=/usr/sbin:/usr/bin:/sbin:/bin

# 実機の標準インストールと同じ linux-lts を使う (内蔵 SD スロット用の mmc/sdhci ドライバを含む)。
# linux-virt には mmc ドライバが無く、USB カードリーダーしか使えない。
# linux-lts は仮想依存 linux-firmware-any を要求するため、先に linux-firmware-none を入れて
# 844MB もある全ファームウェア (linux-firmware) の巻き込みを防ぐ。
echo "==> alpine-base と linux-lts をインストール (ファームウェアは none)"
apk update
apk add alpine-base linux-firmware-none
apk add linux-lts

echo "==> ポメラニアンOS セットアップ (-c -l: chroot 用モード + Leafpad)"
sh /root/pomeranian-os/setup-pomeranian.sh -c -l

# ライブ/インストール済み兼用のカスタム initramfs に必要な機能だけを入れて作り直す。
# (既定の kms・keymap・raid は不要なドライバを大量に含み、extlinux が BIOS で読み込むのに
#  時間がかかるため外す。squashfs は読み取り専用ルート用に追加する)
# chroot 内の uname -r はホストカーネルなので、カーネルバージョンは /lib/modules から取って渡す。
echo "==> mkinitfs の機能を絞って initramfs を再生成 (ata base cdrom ext4 mmc nvme scsi usb virtio squashfs)"
sed -i 's/^features=.*/features="ata base cdrom ext4 mmc nvme scsi usb virtio squashfs"/' /etc/mkinitfs/mkinitfs.conf
KVER=""
for d in /lib/modules/*; do
	[ -d "$d" ] || continue
	KVER=${d##*/}
	break
done
[ -n "$KVER" ] || { echo "ERROR: /lib/modules にカーネルモジュールがありません" >&2; exit 1; }
mkinitfs "$KVER"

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
echo "--- /boot"
ls -la /boot
echo "--- /etc/mkinitfs/mkinitfs.conf (squashfs 追加後)"
cat /etc/mkinitfs/mkinitfs.conf
echo "--- SD / Mozc / インストーラー関連ファイル"
ls -l /usr/local/sbin/pomera-sd-daemon /etc/init.d/pomera-sd \
	/usr/lib/fcitx5/fcitx5-mozc.so /usr/share/fcitx5/inputmethod/mozc.conf \
	/usr/local/sbin/pomeranian-install /usr/local/bin/pomeranian-install \
	/etc/init.d/pomera-data /usr/share/syslinux/isolinux.bin /usr/share/syslinux/mbr.bin 2>&1 || true
echo "--- mmc / sdhci / virtio-blk モジュール"
find /lib/modules -name 'sdhci-pci*' -o -name 'mmc_block*' -o -name 'virtio_blk*' 2>/dev/null | head
echo "--- /etc/inittab tty1"
grep '^tty1' /etc/inittab

#!/bin/sh
# ポメラニアンOS 用 initramfs の /init (ライブ ISO とインストール済みシステム兼用)
#
#  - ライブ起動: ISO 内の /live/root.squashfs を loop マウントして lower にする
#  - インストール済み起動 (pomeranian.root=installed):
#      /.pomeranian-root マーカーのある squashfs パーティションを探索して lower にし、
#      /.pomeranian-data マーカーのある ext4 パーティションを /home にマウントする
# どちらも squashfs を読み取り専用 lower、tmpfs を upper にした overlayfs を / として起動する。
# ルートへの書き込みはすべて RAM (tmpfs) に吸収され、再起動で消える。

PATH=/usr/bin:/usr/sbin:/bin:/sbin
export PATH
BB=/bin/busybox
ISO_DIR=/mnt/iso
LOWER=/media/root-ro
UPPER=/media/root-rw
NEWROOT=/newroot

say() {
	echo "pomeranian-init: $*" > /dev/kmsg 2>/dev/null || true
	echo "pomeranian-init: $*"
}

$BB mkdir -p /proc /sys /dev /run "$ISO_DIR" "$LOWER" "$UPPER" "$NEWROOT"
$BB mount -t proc proc /proc
$BB mount -t sysfs sysfs /sys
$BB mount -t devtmpfs devtmpfs /dev 2>/dev/null || $BB mount -t tmpfs tmpfs /dev
$BB mount -t tmpfs -o mode=0755 tmpfs /run
$BB mkdir -p /dev/pts /dev/shm
$BB mount -t devpts devpts /dev/pts 2>/dev/null || true

CMDLINE=" $(cat /proc/cmdline 2>/dev/null || true) "
MODE=live
case "$CMDLINE" in
	*" pomeranian.root=installed "*) MODE=installed ;;
esac

# udev が動いていないので必要なドライバを明示的に読み込む (CD: ata_piix+sr_mod, ディスク: virtio/ata/usb/nvme)
for m in ata_piix ata_generic sr_mod isofs loop squashfs overlay ext4 sd_mod \
	virtio_pci virtio_blk virtio_scsi nvme usb-storage xhci_pci ehci_pci uhci_hcd; do
	/sbin/modprobe -q "$m" 2>/dev/null || true
done

find_iso() {
	for dev in /dev/sr0 /dev/sr1 /dev/sda /dev/sdb /dev/sdc /dev/vda /dev/vdb /dev/hda /dev/nvme0n1 /dev/nvme1n1; do
		[ -b "$dev" ] || continue
		if $BB mount -t iso9660 -o ro "$dev" "$ISO_DIR" 2>/dev/null; then
			if [ -f "$ISO_DIR/live/root.squashfs" ]; then
				ISO_DEV=$dev
				return 0
			fi
			$BB umount "$ISO_DIR" 2>/dev/null || true
		fi
	done
	return 1
}

find_root_partition() {
	for sys in /sys/class/block/*; do
		[ -e "$sys" ] || continue
		name=${sys##*/}
		case "$name" in
			loop*|ram*|zram*|sr*|fd*|dm-*|md*|nbd*) continue ;;
		esac
		# パーティション (sda2, vda2, nvme0n1p2, mmcblk0p2 など) のみ対象
		[ -f "$sys/partition" ] || continue
		dev=/dev/$name
		[ -b "$dev" ] || continue
		$BB mkdir -p "$LOWER"
		if $BB mount -t squashfs -o ro "$dev" "$LOWER" 2>/dev/null; then
			if [ -f "$LOWER/.pomeranian-root" ]; then
				ROOT_DEV=$dev
				return 0
			fi
			$BB umount "$LOWER" 2>/dev/null || true
		fi
	done
	return 1
}

find_data_partition() {
	$BB mkdir -p /data-try
	for sys in /sys/class/block/*; do
		[ -e "$sys" ] || continue
		name=${sys##*/}
		case "$name" in
			loop*|ram*|zram*|sr*|fd*|dm-*|md*|nbd*) continue ;;
		esac
		[ -f "$sys/partition" ] || continue
		dev=/dev/$name
		[ "$dev" = "$ROOT_DEV" ] && continue
		[ -b "$dev" ] || continue
		if $BB mount -t ext4 -o rw,noatime "$dev" /data-try 2>/dev/null; then
			if [ -f /data-try/.pomeranian-data ]; then
				DATA_DEV=$dev
				return 0
			fi
			$BB umount /data-try 2>/dev/null || true
		fi
	done
	return 1
}

ISO_DEV=""
ROOT_DEV=""
DATA_DEV=""
if [ "$MODE" = installed ]; then
	# デバイスが現れるまで少し待つ
	i=0
	while [ "$i" -lt 15 ]; do
		find_root_partition && break
		$BB sleep 1
		i=$((i + 1))
	done
	if [ -z "$ROOT_DEV" ]; then
		say "installed root partition (squashfs with /.pomeranian-root) not found"
		exec $BB sh
	fi
	say "found installed root on $ROOT_DEV"
	if find_data_partition; then
		say "found data partition on $DATA_DEV"
	else
		say "data partition not found; /home will be on the overlay (RAM)"
	fi
else
	# USB 起動などでデバイスが現れるまで少し待つ
	i=0
	while [ "$i" -lt 15 ]; do
		find_iso && break
		$BB sleep 1
		i=$((i + 1))
	done
	if [ -z "$ISO_DEV" ]; then
		say "live medium (ISO with /live/root.squashfs) not found"
		exec $BB sh
	fi
	say "found live medium on $ISO_DEV"
	# 読み取り専用 squashfs を lower としてマウント
	$BB mkdir -p "$LOWER"
	if ! $BB mount -t squashfs -o ro,loop "$ISO_DIR/live/root.squashfs" "$LOWER" 2>/dev/null; then
		if ! $BB losetup /dev/loop0 "$ISO_DIR/live/root.squashfs" 2>/dev/null \
			|| ! $BB mount -t squashfs -o ro /dev/loop0 "$LOWER" 2>/dev/null; then
			say "failed to mount root.squashfs"
			exec $BB sh
		fi
	fi
fi

# 書き込み先は tmpfs のみ (再起動で消える)
$BB mount -t tmpfs -o mode=0755 tmpfs "$UPPER"
$BB mkdir -p "$UPPER/root" "$UPPER/work"
if ! $BB mount -t overlay -o "lowerdir=$LOWER,upperdir=$UPPER/root,workdir=$UPPER/work" overlayfs "$NEWROOT"; then
	say "failed to mount overlay root"
	exec $BB sh
fi

# lower (squashfs, ro) と upper (tmpfs) を新ルートの /media/root-ro・/media/root-rw に見えるようにする
$BB mkdir -p "$NEWROOT$LOWER" "$NEWROOT$UPPER"
$BB mount -o move "$LOWER" "$NEWROOT$LOWER" || say "failed to move $LOWER"
$BB mount -o move "$UPPER" "$NEWROOT$UPPER" || say "failed to move $UPPER"

if [ "$MODE" = live ]; then
	# ISO を新ルートの /var/live-media に移し、インストーラーが使えるようにする
	$BB mkdir -p "$NEWROOT/var/live-media"
	$BB mount -o move "$ISO_DIR" "$NEWROOT/var/live-media"
	echo "$ISO_DEV" > "$NEWROOT/etc/pomeranian-live-medium"
else
	if [ -n "$DATA_DEV" ]; then
		$BB mkdir -p "$NEWROOT/home"
		if ! $BB mount -o move /data-try "$NEWROOT/home"; then
			say "failed to move data partition to /home"
		fi
	fi
fi

# /dev /proc /sys /run を新ルートへ移動して switch_root
$BB mkdir -p "$NEWROOT/dev" "$NEWROOT/proc" "$NEWROOT/sys" "$NEWROOT/run"
$BB mount -o move /dev "$NEWROOT/dev"
$BB mount -o move /proc "$NEWROOT/proc"
$BB mount -o move /sys "$NEWROOT/sys"
$BB mount -o move /run "$NEWROOT/run"

exec $BB switch_root "$NEWROOT" /sbin/init

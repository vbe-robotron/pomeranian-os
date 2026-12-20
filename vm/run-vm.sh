#!/bin/sh
# リリース済みのポメラニアンOS イメージを QEMU で対話的に起動する。
#
# 同じディレクトリ（または第 1 引数で指定したディレクトリ）に次のファイルがあること:
#   pomeranian-os-*-x86_64.img.zst
#   pomeranian-os-*-x86_64-vmlinuz.gz
#   pomeranian-os-*-x86_64-initramfs.gz
#
# 使い方: ./pomeranian-os-run-vm.sh [ディレクトリ] [QEMU に渡す追加オプション...]
# 初回はディスクイメージを ~/.cache/pomeranian-os/ に展開する (3GB 程度)。
# 変更はそのキャッシュ上のイメージに保存される。
# SD カードを試すときは、FAT/ext4 のイメージを用意して次のように追加できる:
#   qemu-img create -f raw sd.img 64M && mkfs.vfat sd.img
#   ./pomeranian-os-run-vm.sh . -device sdhci-pci,id=sdhci0 \
#     -drive if=none,id=sddrv,file=sd.img,format=raw -device sd-card,drive=sddrv,bus=sd-bus
set -eu

DIR=${1:-.}
[ $# -gt 0 ] && shift
DIR=$(CDPATH='' cd -- "$DIR" && pwd)

pick() {
	for f in "$@"; do
		if [ -f "$f" ]; then
			printf '%s\n' "$f"
			return 0
		fi
	done
	return 1
}

IMG_ZST=$(pick "$DIR"/pomeranian-os-*-x86_64.img.zst) || IMG_ZST=""
KERN_GZ=$(pick "$DIR"/pomeranian-os-*-x86_64-vmlinuz.gz) || KERN_GZ=""
INIT_GZ=$(pick "$DIR"/pomeranian-os-*-x86_64-initramfs.gz) || INIT_GZ=""
if [ -z "$IMG_ZST" ] || [ -z "$KERN_GZ" ] || [ -z "$INIT_GZ" ]; then
	echo "リリース用ファイル (pomeranian-os-*-x86_64-*.gz / *.img.zst) が見つかりません: $DIR" >&2
	exit 1
fi

for cmd in qemu-system-x86_64 zstd gzip; do
	if ! command -v "$cmd" >/dev/null 2>&1; then
		echo "必要なコマンドが見つかりません: $cmd" >&2
		exit 1
	fi
done

CACHE=${XDG_CACHE_HOME:-$HOME/.cache}/pomeranian-os
mkdir -p "$CACHE"

if [ ! -f "$CACHE/pomeranian-os.img" ] || [ "$IMG_ZST" -nt "$CACHE/pomeranian-os.img" ]; then
	echo "ディスクイメージを展開しています (初回のみ): $CACHE/pomeranian-os.img" >&2
	zstd -d -q -f -o "$CACHE/pomeranian-os.img" "$IMG_ZST"
fi
gzip -dc "$KERN_GZ" > "$CACHE/vmlinuz"
gzip -dc "$INIT_GZ" > "$CACHE/initramfs"

if [ -w /dev/kvm ]; then
	# shellcheck disable=SC2086
	ACCEL="-enable-kvm -cpu host"
else
	echo "KVM が使えないため TCG (ソフトウェアエミュレーション) で起動します" >&2
	ACCEL="-accel tcg,thread=multi -cpu max"
fi

# shellcheck disable=SC2086
exec qemu-system-x86_64 $ACCEL \
	-machine pc -smp 2 -m 2048 \
	-kernel "$CACHE/vmlinuz" \
	-initrd "$CACHE/initramfs" \
	-append "root=/dev/vda rw rootfstype=ext4 rootwait console=tty0" \
	-drive "file=$CACHE/pomeranian-os.img,if=virtio,format=raw" \
	-vga std -name pomeranian-os -no-reboot "$@"

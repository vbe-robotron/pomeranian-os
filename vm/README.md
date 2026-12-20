# QEMU (KVM) でのビルドと起動検証

`vm/` のスクリプトは 2 種類の検証を行います。

| スクリプト | 検証内容 |
| --- | --- |
| `vm/vm-test.py` | ディスクイメージ（`disk.raw`）を直接起動し、自動ログイン → Xorg → Leafpad → Mozc 入力 → 保存ダイアログ → SD カード保存 → ACPI 電源 OFF を検証 |
| `vm/iso-test.py` | ライブ ISO から空ディスクへ自動インストールし、インストール済みディスクを BIOS (extlinux) で起動して、読み取り専用ルート（squashfs + tmpfs オーバーレイ）・`/home` データパーティション・SD 自動マウント・再起動後の永続化/揮発性を検証 |

どちらも画像・ログを `workdir/artifacts/` に保存し、すべてのチェックを満たしたときだけ終了コード 0 を返します。GitHub Actions の `qemu-boot-test` ジョブ（`.github/workflows/ci.yml`）はこの手順をそのまま実行します。

## 必要なもの

- Linux ホスト（`/dev/kvm` が使えること。無い場合は `--accel tcg` だが非常に遅い）
- `qemu-system-x86_64`、`debugfs`（e2fsprogs）、`python3`
- Docker（`--privileged` で実行。イメージ・ISO の構築にのみ使用）

## 手順

```sh
WORK=~/VMs/pomeranian-os
KIT=$(pwd)          # このリポジトリのルート
mkdir -p "$WORK" && cd "$WORK"

# 1. Alpine minirootfs を取得
curl -fsSLO https://dl-cdn.alpinelinux.org/alpine/v3.25/releases/x86_64/alpine-minirootfs-3.25.1-x86_64.tar.gz

# 2. ディスクイメージ用の rootfs と起動ファイルを構築
docker run --rm --privileged \
  -v "$WORK":/work -v "$KIT":/kit:ro \
  alpine:3.25 sh /kit/vm/build-image.sh

# 3. インストーラー入り ISO を構築（2 の rootfs / initramfs を利用）
docker run --rm --privileged \
  -v "$WORK":/work -v "$KIT":/kit:ro \
  alpine:3.25 sh /kit/vm/build-iso.sh

# 4. ディスクイメージの起動テスト
python3 "$KIT/vm/vm-test.py" --workdir "$WORK" --accel kvm --vga std

# 5. ISO からの自動インストール + インストール済みシステムの起動テスト
python3 "$KIT/vm/iso-test.py" --workdir "$WORK" --accel kvm --boot-wait 20 --install-timeout 180
```

`/dev/kvm` が無い環境では `--accel tcg` と大きめの待ち時間を使ってください（非常に遅いです）。

```sh
python3 "$KIT/vm/vm-test.py" --workdir "$WORK" --accel tcg --vga std --ready-timeout 900 --key-delay 0.8 --settle 3
python3 "$KIT/vm/iso-test.py" --workdir "$WORK" --accel tcg --boot-wait 90 --install-timeout 1500
```

## 成果物（`workdir` 直下）

| ファイル | 内容 |
| --- | --- |
| `rootfs/` | chroot で構築した Alpine 3.25.1 + ポメラニアンOS のルートツリー |
| `disk.raw` | 3GiB の ext4 ディスクイメージ（`vm-test.py` 用。読み取り専用で起動） |
| `vmlinuz` / `initramfs` | カーネル (linux-lts) と initramfs。`vmlinuz` は ISO・インストール済みシステムでも使う |
| `sd-test.img` | テスト用 SD カードイメージ（64MB, ext4, ラベル `POMERA_SD`） |
| `root.squashfs` | 読み取り専用ルート（zstd, 約 380MB） |
| `initramfs-live` | カスタム init を組み込んだ initramfs（ライブ / インストール済み兼用） |
| `pomeranian-os.iso` | インストーラー入りライブ ISO（BIOS/isohybrid、約 416MB） |

## build-image.sh / build-in-chroot.sh

1. `rootfs/` に minirootfs を展開し、`/dev` `/proc` `/sys` を bind mount して chroot
2. `apk add alpine-base linux-firmware-none` → `apk add linux-lts`
   - `linux-lts` は内蔵 SD スロット用の `sdhci-pci` / `mmc_block` を含む
   - 仮想依存 `linux-firmware-any` を `linux-firmware-none` で満たし、844MB の全ファームウェア導入を避ける
3. `setup-pomeranian.sh -c -l`（chroot 用モード + Leafpad ビルド。Mozc APK 取得、SD 自動マウント、インストーラー、`pomeranian` ホスト名、`/.pomeranian-root` マーカーを含む）
4. `/etc/mkinitfs/mkinitfs.conf` の features を `ata base cdrom ext4 mmc nvme scsi usb virtio squashfs` に絞って `mkinitfs <kernelversion>` を実行（chroot 内の `uname -r` はホストカーネルなので、`/lib/modules` のディレクトリ名を明示的に渡す）
   - `kms` `keymap` `raid` を外すことで initramfs が 35MB → 19MB になり、extlinux (BIOS) の読み込みが速くなる
5. udev の init スクリプトを登録（`udev` `udev-trigger` `udev-settle` を sysinit、`udev-postmount` を default）
6. `/boot/vmlinuz-lts` と `/boot/initramfs-lts` を `vmlinuz` / `initramfs` として取り出す
7. `mke2fs -d rootfs` で 3GiB の `disk.raw`、`mke2fs` で 64MB の `sd-test.img` を作成（ループデバイス不要）

## build-iso.sh / live-init.sh

1. `rootfs/` から `root.squashfs`（`mksquashfs -comp zstd`）を作成
2. `initramfs`（mkinitfs 生成物）を展開し、`/init` を `vm/live-init.sh` に差し替えて `initramfs-live` を作成（busybox の applet シンボリックリンクを追加）
3. ISO ステージに `/boot/vmlinuz`、`/boot/initramfs`（カスタム initramfs）、`/live/root.squashfs`、isolinux（`isolinux.bin` `ldlinux.c32` `menu.c32` など）と `isolinux.cfg` を配置
4. `xorriso -as mkisofs -isohybrid-mbr ... -b isolinux/isolinux.bin ...` で BIOS / isohybrid ISO を作成

### カスタム init（`vm/live-init.sh`）

- カーネルコマンドラインに `pomeranian.root=installed` が無ければ **ライブモード**:
  - `ata_piix` `sr_mod` `isofs` `loop` `squashfs` `overlay` などを modprobe し、ISO（`/live/root.squashfs` を含む iso9660）を探す（`/dev/sr0`, `/dev/sda` など）
  - `/live/root.squashfs` を `/media/root-ro` に loop マウント（読み取り専用）
  - ISO を `/var/live-media` に移動し、`/etc/pomeranian-live-medium` に ISO のデバイス名を書く（インストーラーが起動元を除外するため）
- `pomeranian.root=installed` があれば **インストール済みモード**:
  - `/.pomeranian-root` マーカーのある squashfs パーティションを探して `/media/root-ro` に ro マウント
  - `/.pomeranian-data` マーカーのある ext4 パーティションを探して `/home` としてマウント
- 共通: tmpfs を `/media/root-rw` にマウントし、`overlayfs`（`lowerdir=/media/root-ro,upperdir=/media/root-rw/root,workdir=/media/root-rw/work`）を `/newroot` にマウント。lower/upper を `/media/root-ro`・`/media/root-rw` に移して `/dev` `/proc` `/sys` `/run` を移動し、`switch_root` で `/sbin/init` へ
- ルートへの書き込みはすべて tmpfs 上のオーバーレイに入り、再起動で消える

### ISO のブートメニュー（`isolinux.cfg`）

| ラベル | 内容 |
| --- | --- |
| `install`（既定、5 秒） | `pomeranian.live=1 pomeranian.mode=install` → 自動ログインした writer の `.profile` が `pomeranian-install`（doas 経由で root）を起動 |
| `live` | `pomeranian.live=1 pomeranian.mode=live` → 通常のデスクトップを起動（書き込みは RAM のみ） |

インストーラー（`files/pomeranian-install`）は root で実行され、次を行います。

1. 候補ディスク（1GiB 以上、起動元メディアと loop/ram/sr などを除外）を `dialog` の TUI で選択（`--auto` なら候補が 1 台のとき自動選択）
2. `sfdisk` で MBR 3 パーティションを作成: boot 256MiB / root（`root.squashfs` のサイズ + 8MiB）/ data（残り全部）
3. boot と data を ext4 でフォーマット（ラベル `POMERA_BOOT` / `POMERA_DATA`）、root パーティションへ `root.squashfs` を `dd` で書き込み
4. boot に `vmlinuz` / `initramfs` / `extlinux.conf` を置き、`extlinux --install` と `mbr.bin` の書き込み
5. data に `.pomeranian-data` マーカーと `/home/writer` の雛形をコピー、アンマウントして完了（`--auto` では poweroff）

`extlinux.conf` のカーネルコマンドライン: `pomeranian.root=installed console=tty0 console=ttyS0,115200`

## vm-test.py（ディスクイメージ起動テスト）

QEMU に `-device sdhci-pci` + `sd-card`（`test-sd.img`）を接続して起動します。

| 手順 | 操作 | 確認内容 |
| --- | --- | --- |
| 起動待ち（ポーリング） | PPM の `screendump` | 画面中央が白い Leafpad の本文領域で埋まるまで待つ（最大 `--ready-timeout` 秒、既定 75）。`01-booted.png`: 最大化 Leafpad、tint2、Mozc の「あ」アイコン（`ActiveByDefault=True`） |
| そのまま `nihongo` | 1 文字ずつ `sendkey` | `02-mozc-preedit.png`: 「にほんご」の未確定文字列と候補 |
| `Space` → `Return` → `no` → `Space` → `Return` | `sendkey` | `03-mozc-converting.png` 〜 `05-after-japanese.png`: 「日本語の」 |
| `Ctrl+Alt+Space` → `pomera` | `sendkey ctrl-alt-spc` | `06-after-english.png`: 英数に切り替わり「日本語のpomera」 |
| `Ctrl+S` → `Ctrl+Alt+Space` → `Ctrl+L` → `/media/sd/note.txt` → `Return` | `sendkey` | `07`〜`09`: 保存ダイアログの入力欄を英数に切り替えて保存、タイトルが `note.txt` に |
| 終了 | QMP `system_powerdown` | acpid が poweroff、QEMU が exit 0 |

自動検証（終了コード 0 の条件）:

- PPM ピクセル比較 5 項目: `あ`→`en` の変化（01 vs 06）、未確定文字列の表示（01 vs 02）、候補表示（02 vs 03）、確定（03 vs 05）、`pomera` 追記（05 vs 06）
- 終了後の `test-sd.img` に `/note.txt` があり内容が `日本語のpomera` であること（`debugfs`）
- 終了後の `test-disk.raw` の `/var/log/pomera-sd.log` に `mounted /dev/mmcblk` があること

## iso-test.py（ISO インストール + 読み取り専用ルート起動テスト）

1. 空の 4GiB ディスク（`artifacts/install-disk.raw`）を作成
2. `-kernel vmlinuz -initrd initramfs-live -cdrom pomeranian-os.iso -append "pomeranian.mode=install-auto console=ttyS0,115200"` で起動し、自動インストール完了 → poweroff（exit 0）を待つ。`install-serial.log` に `pomeranian-install: install complete` があり `ERROR` が無いこと
3. インストール済みディスクを `-drive if=ide` + SD カード付きで起動（BIOS / extlinux）。シリアル出力を読み続けながら `login:` を待ち（読まずに放置すると QEMU のシリアルバッファが詰まって起動が止まる）、ログインプロンプトから `--boot-wait` 秒後にスクリーンショットを撮る
4. `writer` / `pomera` でシリアルログインし、次を確認:
   - `/proc/cmdline` に `pomeranian.root=installed`
   - `/proc/mounts`: `/` が `overlay`（`lowerdir=/media/root-ro`、`upperdir=/media/root-rw/root`）、`/media/root-ro` が `squashfs ro`、`/home` が `/dev/... ext4 rw`、`/media/sd` がマウント済み
   - `/var/log/pomera-sd.log` に `mounted /dev/mmcblk`
   - `/tmp` にファイルを作成でき、`/home/writer/persist-test.txt` に書き込める
5. ACPI 電源ボタンで終了（exit 0）→ もう一度起動し、`/home/writer/persist-test.txt` が残っていること、`/tmp` のファイルが消えていること、`pomeranian.root=installed` のままであることを確認して終了

結果: `artifacts/10-installed-boot1.png`、`11-installed-boot2.png`、`install-serial.log`、`installed-serial-1.log`（シリアル出力のトランスクリプト）、`installed-serial-2.log`。

## ブートログや注意点

- インストール済みシステムの extlinux は BIOS 経由で kernel/initramfs を読み込みます。initramfs を小さく抑えているため、KVM 上ではログインプロンプトまで約 3 秒です
- シリアルコンソールは `console=tty0 console=ttyS0,115200` と inittab の `ttyS0` getty で有効にしています（VGA は tty1〜、シリアルは ttyS0）
- 実 ISO を `-cdrom ... -boot d` で起動すると isolinux のメニュー（5 秒で Install）→ インストーラー TUI になります
- TCG では非常に遅くなるため、GitHub Actions では KVM を使います

## リリース版の対話起動

`vm/run-vm.sh` は、Release に添付される `pomeranian-os-*-x86_64.img.zst`・`*-vmlinuz.gz`・`*-initramfs.gz` を同じディレクトリに置いて実行すると、`~/.cache/pomeranian-os/` に展開して QEMU を起動します（KVM が使えなければ TCG、画面は QEMU の既定）。SD カードを接続するときは先頭コメントにあるように `-device sdhci-pci` と `-device sd-card` を追加オプションで渡します。

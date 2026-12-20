# QEMU (KVM) での起動検証

`setup-pomeranian.sh -l` を適用した Alpine Linux 3.25.1 の起動可能な ext4 イメージを作り、QEMU 上で「自動ログイン → Xorg → Openbox → Leafpad → Anthy で日本語入力 → ACPI 電源ボタンで終了」までを自動検証します。

## 必要なもの

- Linux ホスト（`/dev/kvm` が使えること）
- `qemu-system-x86_64`、`qemu-img`（無くても可）
- Docker（`--privileged` で実行。イメージ構築にのみ使用）
- Python 3（`vm-test.py` 用。標準ライブラリのみ）

## 手順

作業ディレクトリ（大きなファイルを置く場所）を決めます。以下では `~/VMs/pomeranian-os` とします。

```sh
WORK=~/VMs/pomeranian-os
KIT=$(pwd)          # このリポジトリのルート
mkdir -p "$WORK" && cd "$WORK"

# 1. Alpine minirootfs を取得
curl -fsSLO https://dl-cdn.alpinelinux.org/alpine/v3.25/releases/x86_64/alpine-minirootfs-3.25.1-x86_64.tar.gz

# 2. 特権付き alpine:3.25 コンテナ内で chroot 構築 → mke2fs -d で disk.raw を作成
docker run --rm --privileged \
  -v "$WORK":/work \
  -v "$KIT":/kit:ro \
  alpine:3.25 sh /kit/vm/build-image.sh

# 3. QEMU (KVM) で起動し、QMP 経由でスクリーンショット撮影とキー入力テスト
python3 "$KIT/vm/vm-test.py" --workdir "$WORK" --accel kvm --vga std --boot-wait 18
```

成功すると `$WORK/artifacts/` に `01-booted.png` 〜 `06-after-english.png`、`serial.log`、`qmp-transcript.log`、`test-disk.raw` ができます。

`/dev/kvm` が無い環境では `--accel tcg` を使います（非常に遅いので `--boot-wait` と `--settle` を大きく取ってください）。

```sh
python3 "$KIT/vm/vm-test.py" --workdir "$WORK" --accel tcg --vga std --boot-wait 300 --key-delay 0.8 --settle 3
```

GitHub Actions の `qemu-boot-test` ジョブ（`.github/workflows/ci.yml`）は、この手順をそのまま実行して結果を Artifact に保存します。

## build-image.sh がやっていること

1. `alpine-minirootfs-3.25.1-x86_64.tar.gz` を `rootfs/` に展開
2. `/dev` `/proc` `/sys` を bind mount して chroot
3. chroot 内 (`build-in-chroot.sh`) で:
   - `apk add alpine-base linux-virt`（カーネル `7.3.10-0-virt`、mkinitfs が initramfs を生成）
   - `setup-pomeranian.sh -c -l`（chroot 用モード + Leafpad ビルド）
   - `setup-devd udev` 相当の `rc-update`（`udev` `udev-trigger` `udev-settle` を sysinit、`udev-postmount` を default へ）
4. `/boot/vmlinuz-virt` と `/boot/initramfs-virt` を取り出す
5. `mke2fs -d rootfs` で 3GB の ext4 ディスクイメージ `disk.raw` を作成
   （ループデバイスや `mount -o loop` は不要）

## vm-test.py がやっていること

QEMU を `-kernel vmlinuz-virt -initrd initramfs-virt -append "root=/dev/vda ... console=ttyS0,115200"` で起動し、QMP (unix socket) で操作します。

| 手順 | QMP / HMP コマンド | 期待する画面 |
| --- | --- | --- |
| 起動待ち (18 秒) | `screendump` | `01-booted.png`: 最大化された Leafpad、tint2、時計、`en` |
| Anthy 有効化 + `nihongo` | `sendkey ctrl-spc` → 1 文字ずつ `sendkey` | `02-anthy-preedit.png`: 「にほんご」の未確定文字列、`AG` |
| 変換 | `sendkey spc` | `03-anthy-converting.png`: 「日本語」が候補表示 |
| 確定 + `no` + 変換 + 確定 | `sendkey ret` → `n` `o` → `spc` → `ret` | `05-after-japanese.png`: 「日本語の」 |
| 英数へ切替 + `pomera` | `sendkey ctrl-spc` → `p` `o` `m` `e` `r` `a` | `06-after-english.png`: 「日本語のpomera」 |
| 終了 | QMP `system_powerdown` | ゲストの acpid が電源ボタンを受け `poweroff`、QEMU が exit 0 |

各スクリーンショットと同時に PPM 形式でも画面を取得し、外部ライブラリなしでピクセル比較を行います。次の 5 項目がすべて満たされなければ `vm-test.py` は終了コード 1 を返します。

1. 通知領域の IME インジケータが `en` → `AG` に変化（01 vs 02、時計の領域は除外）
2. 未確定文字列 → 変換候補で本文領域の表示が変化（02 vs 03）
3. 変換候補 → 確定で本文領域の表示が変化（03 vs 05）
4. 本文に文字が入力された（01 vs 05）
5. 英数に戻して `pomera` が追記された（05 vs 06）

成功時は比較用の `verify-*.ppm` を削除し、失敗時は `artifacts/` に残します。

注意: HMP の `sendkey` では Space キーは `spc` です（`space` は `invalid parameter` になる）。

## リリース版の対話起動

`vm/run-vm.sh` は、Release に添付される `pomeranian-os-*-x86_64.img.zst`・`*-vmlinuz-virt.gz`・`*-initramfs-virt.gz` を同じディレクトリに置いて実行すると、`~/.cache/pomeranian-os/` に展開して QEMU を起動します（KVM が使えなければ TCG、画面は QEMU の既定）。

## 結果の確認

- スクリーンショット: `artifacts/*.png`
- カーネル / OpenRC の起動ログ: `artifacts/serial.log`
- Xorg のログ（ゲスト内）: `artifacts/test-disk.raw` を `debugfs` で読む

```sh
debugfs -R "cat /home/writer/.local/share/xorg/Xorg.0.log" artifacts/test-disk.raw
```

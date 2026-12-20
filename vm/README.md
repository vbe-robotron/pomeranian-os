# QEMU (KVM) での起動検証

`setup-pomeranian.sh -l` を適用した Alpine Linux 3.25.1（`linux-lts`）の起動可能な ext4 イメージを作り、QEMU 上で次を自動検証します。

1. 自動ログイン → Xorg → Openbox → Leafpad（最大化）
2. Fcitx5-Mozc で `Ctrl+Space` → `nihongo` → `Space` → `Return` → `no` → `Space` → `Return` → `Ctrl+Space` → `pomera` と入力し、画面が「日本語のpomera」になること（PPM のピクセル比較 5 項目）
3. SD カード（`-device sdhci-pci` + `sd-card` で `/dev/mmcblk0`）が `/media/sd` に自動マウントされ、Leafpad の `Ctrl+S` → `Ctrl+L` → `/media/sd/note.txt` で保存できること（終了後にホスト側で `debugfs` により SD カードイメージの中身と `pomera-sd` ログを検査）
4. ACPI 電源ボタン（QMP `system_powerdown`）でゲストが poweroff し、QEMU が exit 0 で終了すること

## 必要なもの

- Linux ホスト（`/dev/kvm` が使えること。無い場合は `--accel tcg` だが非常に遅い）
- `qemu-system-x86_64`、`debugfs`（e2fsprogs）、`python3`
- Docker（`--privileged` で実行。イメージ構築にのみ使用）

## 手順

作業ディレクトリ（大きなファイルを置く場所）を決めます。以下では `~/VMs/pomeranian-os` とします。

```sh
WORK=~/VMs/pomeranian-os
KIT=$(pwd)          # このリポジトリのルート
mkdir -p "$WORK" && cd "$WORK"

# 1. Alpine minirootfs を取得
curl -fsSLO https://dl-cdn.alpinelinux.org/alpine/v3.25/releases/x86_64/alpine-minirootfs-3.25.1-x86_64.tar.gz

# 2. 特権付き alpine:3.25 コンテナ内で chroot 構築 → mke2fs -d で disk.raw を作成
#    (linux-lts カーネル、Mozc、SD 自動マウント、テスト用 SD カード sd-test.img もここで作られる)
docker run --rm --privileged \
  -v "$WORK":/work \
  -v "$KIT":/kit:ro \
  alpine:3.25 sh /kit/vm/build-image.sh

# 3. QEMU (KVM) で起動し、QMP 経由でスクリーンショット撮影・キー入力・SD 保存テスト
python3 "$KIT/vm/vm-test.py" --workdir "$WORK" --accel kvm --vga std --boot-wait 25
```

成功すると `$WORK/artifacts/` に次のファイルができます。

- `01-booted.png`, `02-mozc-preedit.png`, `03-mozc-converting.png`, `04-mozc-second.png`, `05-after-japanese.png`, `06-after-english.png`
- `07-save-dialog.png`, `08-save-path.png`, `09-after-save.png`
- `serial.log`, `qmp-transcript.log`, `test-disk.raw`、`test-sd.img`（保存後の SD カードイメージ）

`/dev/kvm` が無い環境では `--accel tcg` を使います（非常に遅いので `--boot-wait` と `--settle` を大きく取ってください）。

```sh
python3 "$KIT/vm/vm-test.py" --workdir "$WORK" --accel tcg --vga std --boot-wait 420 --key-delay 0.8 --settle 3
```

GitHub Actions の `qemu-boot-test` ジョブ（`.github/workflows/ci.yml`）は、この手順をそのまま実行して結果を Artifact に保存します。GitHub の `ubuntu-latest` ランナーでは `/dev/kvm` が使えています。

## build-image.sh がやっていること

1. `alpine-minirootfs-3.25.1-x86_64.tar.gz` を `rootfs/` に展開
2. `/dev` `/proc` `/sys` を bind mount して chroot
3. chroot 内 (`build-in-chroot.sh`) で:
   - `apk add alpine-base linux-firmware-none` → `apk add linux-lts`
     - `linux-lts` は内蔵 SD スロット用の `sdhci-pci` / `mmc_block` を含む。仮想依存 `linux-firmware-any` を `linux-firmware-none` で満たし、844MB の全ファームウェアの導入を避ける
   - `setup-pomeranian.sh -c -l`（chroot 用モード + Leafpad ビルド。Mozc APK の取得、pomera-sd の配置を含む）
   - `setup-devd udev` 相当の `rc-update`（`udev` `udev-trigger` `udev-settle` を sysinit、`udev-postmount` を default へ）
4. `/boot/vmlinuz-lts` と `/boot/initramfs-lts` を `vmlinuz` / `initramfs` として取り出す
5. `mke2fs -d rootfs` で 3GB の ext4 ディスクイメージ `disk.raw` を作成（ループデバイス不要）
6. テスト用 SD カードイメージ `sd-test.img`（64MB、ext4、ラベル `POMERA_SD`）を作成

## vm-test.py がやっていること

QEMU を `-kernel vmlinuz -initrd initramfs -append "root=/dev/vda ... console=ttyS0,115200"` で起動し、QMP (unix socket) で操作します。SD カードは `-device sdhci-pci,id=sdhci0 -drive if=none,id=sddrv,file=test-sd.img,format=raw -device sd-card,drive=sddrv,bus=sd-bus` で接続します。

| 手順 | QMP / HMP コマンド | 確認内容 |
| --- | --- | --- |
| 起動待ち (25 秒) | `screendump` | `01-booted.png`: 最大化された Leafpad、tint2、時計、`en` |
| Mozc 有効化 + `nihongo` | `sendkey ctrl-spc` → 1 文字ずつ `sendkey` | `02-mozc-preedit.png`: 「にほんご」の未確定文字列と候補、tint2 に Mozc の「あ」 |
| 変換 | `sendkey spc` | `03-mozc-converting.png`: 「日本語」が候補選択 |
| 確定 + `no` + 変換 + 確定 | `sendkey ret` → `n` `o` → `spc` → `ret` | `05-after-japanese.png`: 「日本語の」 |
| 英数へ切替 + `pomera` | `sendkey ctrl-spc` → `p` `o` `m` `e` `r` `a` | `06-after-english.png`: 「日本語のpomera」 |
| 保存ダイアログ | `sendkey ctrl-s` → `ctrl-l` → `/media/sd/note.txt` → `ret` | `07`〜`09`: 保存後タイトルが `note.txt` に |
| 終了 | QMP `system_powerdown` | ゲストの acpid が電源ボタンを受け `poweroff`、QEMU が exit 0 |

### 自動検証（終了コード）

次のすべてが満たされたときだけ終了コード 0 になります。

- スクリーンショットの PPM ピクセル比較 5 項目（各画面を PPM でも取得し、外部ライブラリなしで比較）
  1. 通知領域の IME インジケータが `en` → Mozc「あ」に変化（01 vs 02、時計の領域は除外）
  2. 未確定文字列 → 変換候補で本文領域の表示が変化（02 vs 03）
  3. 変換候補 → 確定で本文領域の表示が変化（03 vs 05）
  4. 本文に文字が入力された（01 vs 05）
  5. 英数に戻して `pomera` が追記された（05 vs 06）
- 終了後に `debugfs -R "cat /note.txt" artifacts/test-sd.img` が `日本語のpomera` を返すこと
- 終了後に `debugfs -R "cat /var/log/pomera-sd.log" artifacts/test-disk.raw` に `mounted /dev/mmcblk` が含まれること

成功時は比較用の `verify-*.ppm` を削除し、失敗時は `artifacts/` に残します。

注意: HMP の `sendkey` では Space キーは `spc`、`/` は `slash` です（`space` は `invalid parameter` になる）。

## vfat の SD カードで試す

CI のテストは ext4 ですが、手元では vfat のイメージに差し替えて確認できます。

```sh
cd "$WORK"
mv sd-test.img sd-test-ext4.img
qemu-img create -f raw sd-test.img 64M && mkfs.vfat -F 32 -n POMERASD sd-test.img
python3 "$KIT/vm/vm-test.py" --workdir "$WORK" --accel kvm --boot-wait 25
# 自動検証の debugfs チェックは ext4 前提なので NG になるが、pomera-sd ログの
# "mounted /dev/mmcblk0 (vfat, label=POMERASD) on /media/sd" と 09-after-save.png を確認できる
mv -f sd-test-ext4.img sd-test.img
```

## リリース版の対話起動

`vm/run-vm.sh` は、Release に添付される `pomeranian-os-*-x86_64.img.zst`・`*-vmlinuz.gz`・`*-initramfs.gz` を同じディレクトリに置いて実行すると、`~/.cache/pomeranian-os/` に展開して QEMU を起動します（KVM が使えなければ TCG、画面は QEMU の既定）。SD カードを接続するときは `vm/run-vm.sh` の先頭コメントにあるように `-device sdhci-pci` と `-device sd-card` を追加オプションで渡します。

# ポメラニアンOS（Alpine Linux 3.25 ベース）

[![CI](https://github.com/vbe-robotron/pomeranian-os/actions/workflows/ci.yml/badge.svg)](https://github.com/vbe-robotron/pomeranian-os/actions/workflows/ci.yml)

「電源を入れると最大化されたエディタが開き、そのまま日本語で書き始められ、SD カードに保存でき、電源ボタンで終われる」執筆専用環境です。Alpine Linux 3.25 をベースに、Xorg + Openbox + tint2 + Leafpad + **Fcitx5/Mozc** + 外部 SD カード自動マウントで構成しています。

- **インストーラー入り ISO を配布**: 起動メニューから Install を選ぶだけで、ディスクにインストールできます。
- **インストール後のルートは読み取り専用（squashfs + tmpfs オーバーレイ）**: OS 領域への書き込みはすべて RAM 上のオーバーレイに吸収され、再起動で消えます。ファイルが残るのは **`/home`（専用データパーティション）と SD カードだけ**。突然の電源断でも OS 領域が壊れません。
- **QEMU でも日本語入力がそのまま可能**: Mozc を起動直後から有効（`ActiveByDefault=True`）にし、`Ctrl+Alt+Space` の予備トグルも用意しました（後述）。

## ダウンロード

[GitHub Releases](https://github.com/vbe-robotron/pomeranian-os/releases) から取得できます（最新: `v0.3.0`）。

| ファイル | 内容 |
| --- | --- |
| `pomeranian-os-v0.3.0-x86_64.iso` | **インストーラー入りライブ ISO**（BIOS / isohybrid、約 416MB）。CD や USB から起動してインストール、または Live boot で試用 |
| `pomeranian-os-v0.3.0-x86_64.img.zst` | インストール不要ですぐ QEMU で動かせるディスクイメージ（従来の配布物） |
| `pomeranian-os-v0.3.0-x86_64-vmlinuz.gz` / `...-initramfs.gz` | 上記イメージ用のカーネルと initramfs |
| `pomeranian-os-run-vm.sh` | ディスクイメージを QEMU で対話起動するヘルパー |
| `fcitx5-mozc-3.35.6354.102.20261214-r0.apk` | `setup-pomeranian.sh` が使う Mozc APK のミラー（SHA-256 固定） |
| `SHA256SUMS` / `README.md` | チェックサムとこの文書 |

### ISO を QEMU で起動してインストールする

```sh
# インストール先の空ディスクを用意 (例: 8GiB)
qemu-img create -f raw disk.raw 8G
qemu-system-x86_64 -enable-kvm -cpu host -m 2048 -smp 2 \
  -cdrom pomeranian-os-v0.3.0-x86_64.iso \
  -drive file=disk.raw,if=ide,format=raw \
  -vga std
```

1. ブートメニュー（isolinux）で **Install Pomeranian OS to disk** を選択（5 秒で自動選択）
2. インストーラー（テキスト TUI）でインストール先ディスクを選び、確認に答えると自動でインストール
3. 完了後に再起動（ISO を抜く）。以降はディスクから直接起動します

実機の USB メモリに書く場合（isohybrid なので `dd` で可）:

```sh
sudo dd if=pomeranian-os-v0.3.0-x86_64.iso of=/dev/sdX bs=4M status=progress conv=fsync
```

![ブートメニュー](docs/screenshots/iso-boot-menu.png)

*ISO のブートメニュー（isolinux。5 秒で Install を自動選択）*

![インストーラー TUI](docs/screenshots/iso-installer-tui.png)

*Install 選択後のインストーラー画面（テキストコンソールに日本語フォントが無いため TUI は英語 ASCII 表記）*

> **注意**: ISO は現在 **BIOS (legacy) ブートのみ対応**（isolinux + extlinux）で、UEFI ブートには未対応です。またインストーラーは選択したディスク全体を消去します（MBR / 3 パーティション、デュアルブート不可）。

### ISO の Live boot（インストールせず試用）

ブートメニューで **Live boot** を選ぶと、ISO 上の読み取り専用 squashfs を tmpfs オーバーレイで起動します（書き込みは RAM のみ）。通常のデスクトップ（Leafpad + Mozc + SD 自動マウント）が立ち上がります。インストールしたい場合は `Ctrl+Alt+F2` でコンソールに出て `pomeranian-install` を実行してください。

### インストール後のディスク構成と読み取り専用ルート

| パーティション | 内容 |
| --- | --- |
| 1. boot（256MiB, ext4） | extlinux、`/vmlinuz`、`/initramfs` |
| 2. root（squashfs をそのまま書き込み） | **読み取り専用**の OS 本体 |
| 3. data（ext4, LABEL=POMERA_DATA） | `/home` としてマウント。書き込んだファイルはここに残る |

起動のたびに initramfs（`/init`）が次を行います。

1. `/.pomeranian-root` マーカーのある squashfs パーティションを探して **`/media/root-ro` に読み取り専用でマウント**
2. tmpfs を **`/media/root-rw`** にマウントし、`overlayfs`（`lowerdir=/media/root-ro, upperdir=/media/root-rw/root`）を `/` として起動
3. `/.pomeranian-data` マーカーのある ext4 パーティションを `/home` にマウント（無い場合はオーバーレイ上の一時 `/home`）

そのため:

- OS 領域（`/etc` `/usr` `/var` など）への変更や `apk add` は **RAM 上だけ**に入り、再起動で元に戻ります
- `/home/writer` と `/media/sd`（SD カード）だけが永続化されます
- シリアルコンソール（ttyS0）にもログイン画面を出しています

## QEMU で日本語入力ができなかった問題の修正

以前の版は「`Ctrl+Space` で Mozc を有効化してから入力する」設定でしたが、QEMU のウィンドウでは **`Ctrl+Space` がホスト側の IME などに奪われてゲストに届かない**ことがあり、また保存ダイアログなどの新しいウィンドウは別の入力コンテキストになるため再度有効化が必要でした。

そこで `~/.config/fcitx5/config` を次のように設定しました。

```ini
[Behavior]
ActiveByDefault=True

[Hotkey/TriggerKeys]
0=Control+space
1=Zenkaku_Hankaku
2=Control+Alt+space
```

- **起動直後から Mozc が有効**です（tint2 右下に Mozc の「あ」アイコン）。ローマ字をそのまま打つと未確定文字列と候補が出て、`Space` で変換、`Tab` で候補選択、`Return` で確定します
- 半角英数に戻すときは **`Ctrl+Alt+Space`**（ホスト IME と競合しにくい予備キー）または `Ctrl+Space` / 全角半角キー。tint2 の表示が `en` に変わります
- 保存ダイアログ（`Ctrl+S`）のファイル名入力欄も Mozc 有効で開きます。半角のファイル名・パスを入れたいときは、ダイアログを開いてから `Ctrl+Alt+Space` で英数に切り替えてください（日本語のファイル名ならそのまま入力できます）

![Mozc 変換中](docs/screenshots/qemu-03-mozc-converting.png)

*QEMU 上で Mozc 変換中の画面（Leafpad 最大化、tint2 に Mozc の「あ」）*

## 手動セットアップ（既存の Alpine 3.25 上に構築する）

Alpine Linux 3.25 を `setup-alpine` でディスク（sys モード）にインストールした環境で、root で実行します。

```sh
# 1) Mousepad 構成
sh setup-pomeranian.sh

# 2) Leafpad 構成（ソースからビルド。ビルドに数分かかります）
sh setup-pomeranian.sh -l

# ユーザー名・パスワード・タイムゾーンを変える場合
sh setup-pomeranian.sh -u pomera -p '好きなパスワード' -t Asia/Tokyo
```

| オプション | 説明 |
| --- | --- |
| `-u USER` | 執筆用ユーザー名（既定: `writer`） |
| `-p PASSWORD` | そのユーザーのパスワード（既定: `pomera`） |
| `-t TIMEZONE` | タイムゾーン（既定: `Asia/Tokyo`） |
| `-l` | Leafpad 0.8.18.1 をソースからビルドして既定エディタにする |
| `-c` | コンテナ / イメージ構築用: `setup-xorg-base` とサービスの起動をスキップ |

このスクリプトは次を行います。

- `setup-xorg-base`（Xorg, xf86-input-libinput, xinit, eudev, mesa-dri-gallium）と community リポジトリ有効化
- `openbox` `tint2` `pcmanfm` `mousepad` `xsetroot`、`font-ipaex` `font-dejavu`、`fcitx5` `fcitx5-anthy` `fcitx5-gtk3`、`dbus-x11` `agetty` `acpid` `tzdata` `blkid`、インストーラー用の `e2fsprogs` `syslinux` `sfdisk` `lsblk` `dialog` `doas`
- **`fcitx5-mozc`**: Alpine 3.25 の公式リポジトリには無く `edge/testing` にのみあるため、ビルド済み APK（`3.35.6354.102.20261214-r0`、SHA-256 `05849b06…2236f`）を取得・検証して `apk add --allow-untrusted` で導入。GitHub Release v0.2.0 にミラーした APK を優先し、無ければ `edge/testing` から取得します
- **`pomera-sd`**（SD カード自動マウント）と **`pomera-data`**（LABEL=POMERA_DATA を `/home` にマウント）の OpenRC サービス
- **`pomeranian-install`**（`/usr/local/sbin`、および writer が `doas` で呼ぶ `/usr/local/bin` ラッパー）と `/.pomeranian-root` マーカー
- tty1 自動ログイン（agetty）、ttyS0 シリアル getty、`.profile`（ライブ ISO のインストールモード分岐つき）、`.xinitrc`、fcitx5 プロファイル・設定、Openbox の最大化ルール、GTK の SD カードブックマーク、`~/SDカード` シンボリックリンク

### SD カード自動マウント（pomera-sd）の仕組み

- OpenRC サービス `pomera-sd` が `/usr/local/sbin/pomera-sd-daemon` を常駐起動します
- 起動時に既に挿さっているカードを走査し、以降は `udevadm monitor --udev --property --subsystem-match=block` で追加・取り外しを監視します
- 対象は **`mmcblk*`（SD カード）** と **`/sys/block/<disk>/removable` が 1 のディスク（USB カードリーダー・USB メモリ）**。`vfat` / `exfat` は `uid=writer,gid=writer,umask=0002,iocharset=utf8`（exfat は `flush` なし）で、`ext2/3/4` は `rw` で `/media/sd` にマウントします
- 保存ダイアログの Places に「sd」、ホームに `~/SDカード` を用意。抜くとアンマウント。ログは `/var/log/pomera-sd.log`
- 内蔵 SD スロット（`/dev/mmcblk*`）には mmc/sdhci ドライバのある `linux-lts` が必要です（標準の `setup-alpine` は `linux-lts` を入れます。`linux-virt` は USB カードリーダーのみ）

## 検証済みのこと（2026-12-20）

### 1. QEMU (KVM) での ISO インストールテスト — `vm/iso-test.py`

- ライブ ISO のカーネル + `initramfs-live` で `pomeranian.mode=install-auto` 起動 → 4GiB の空ディスクへ自動インストール → 完了して poweroff（exit 0）
- インストール済みディスクを **BIOS（extlinux）から起動**し、シリアルコンソールでログインして確認:
  - カーネルコマンドラインに `pomeranian.root=installed`
  - ルートが `overlayfs`（`lowerdir=/media/root-ro, upperdir=/media/root-rw/root`）で、`/media/root-ro` は **squashfs の読み取り専用マウント**
  - `/home` は `/dev/sda3` の ext4（rw）、SD カードは `/media/sd` に自動マウント（`pomera-sd` ログに `mounted /dev/mmcblk0`）
  - `/tmp` に書いたファイル（オーバーレイ = RAM）は再起動後に消え、`/home/writer` に書いたファイルは再起動後も残る
  - デスクトップのスクリーンショットで Leafpad 最大化 + tint2 + Mozc の「あ」アイコンを確認
  - ACPI 電源ボタン（`system_powerdown`）で 2 回とも正常終了（exit 0）
- 実際の ISO を `-cdrom ... -boot d` で **isolinux BIOS ブート**し、インストーラー TUI が表示されることも確認（`docs/screenshots/iso-installer-tui.png`）

![インストール済みシステムの起動](docs/screenshots/iso-installed-boot1.png)

*インストール済みディスクから起動した画面（読み取り専用 squashfs + tmpfs オーバーレイのルート、`/home` はデータパーティション、Mozc が既定で有効）*

### 2. QEMU (KVM) でのディスクイメージテスト — `vm/vm-test.py`

Linux 7.3.10-0-lts + Leafpad 構成のディスクイメージを QEMU（`-device sdhci-pci` + 64MB のテスト用 SD カード）で起動して自動検証します。

- 起動直後から Mozc が有効（tint2 の表示が「あ」）で、`nihongo` → 未確定「にほんご」+ 候補 → `Space` → 「日本語」→ `Return` で確定 → `no` → 「の」→ 画面は「日本語の」
- `Ctrl+Alt+Space` で `en` に切り替わり、`pomera` と入力して「日本語のpomera」
- `Ctrl+S` の保存ダイアログで `Ctrl+Alt+Space` により英数へ切り替え、`Ctrl+L` → `/media/sd/note.txt` → 保存。終了後にホスト側で SD カードイメージを `debugfs` で検査し、内容が `日本語のpomera` であることを確認
- ACPI 電源ボタンで正常終了（exit 0）
- PPM のピクセル比較 5 項目と SD カードの検査をすべて満たしたときだけ終了コード 0
- **vfat の SD カード**でも自動マウントと保存（`note.txt`、内容 `日本語のpomera`）を追加確認

### 3. その他

- `fcitx5-mozc` の edge/testing APK が Alpine 3.25 の `fcitx5` / Qt6 で動き、非 root ユーザーで `Loaded addon mozc` まで起動すること
- QEMU 標準 VGA では glamor が llvmpipe を拒否してソフトウェア描画にフォールバックしますが動作に問題ありません（`fbdev`/`vesa` の EE は modesetting への自動プローブに伴う無害なもの）
- GitHub Actions の CI（下記）がすべて成功すること

### 再現方法

`vm/README.md` に、イメージ構築・ISO 構築・QEMU テストのコマンドをまとめています。ローカルの作業ディレクトリは `~/VMs/pomeranian-os/` です。

## 未検証・注意点

- **UEFI ブート未対応**です。ISO は BIOS/isohybrid（isolinux）のみ、インストール後のブートローダーも extlinux（BIOS）のみです。UEFI のみの実機では起動できません
- **実機（物理 PC）での起動・インストールは未検証**です。QEMU/KVM 上での確認のみです。実機の GPU ドライバ（Intel / AMD / NVIDIA）、Wi-Fi、サスペンド、USB からの ISO 起動は別途確認が必要です。古い Intel 機では `apk add xf86-video-intel` を検討してください
- **インストーラーは対話 TUI が英語 ASCII のみ**です（テキストコンソールに日本語フォントが無いため）。また対象ディスク全体を MBR / 3 パーティションで消去します（デュアルブート不可、2TB 超のディスクには未対応）
- **読み取り専用ルートの制約**: インストール後は OS 領域への書き込みが RAM 上のみになり、再起動で消えます。`apk add` などで恒久的に追加したい場合は ISO / イメージを再構築するか、`/home` 側に置いてください。永続するのは `/home`（POMERA_DATA）と SD カードだけです
- **SD カードの取り外し（remove イベント）は QEMU では未検証**です（テストは起動時接続のみ）。カードを抜く前に保存が終わっていることを確認してください。**exfat / ext2 / ext3 での実マウントも未検証**です（ext4 と vfat で確認）
- `fcitx5-mozc` は Alpine `edge/testing` のビルド済み APK（バージョン・SHA-256 固定）を使っています。Alpine 3.25 の `fcitx5` 5.1.23 / Qt6 で動作確認しましたが、公式の v3.25 リポジトリには含まれません。将来の soname 変更で動かなくなる可能性はあります
- Mozc は非 root ユーザー（`writer`）で起動する必要があります（root では拒否されます）。自動ログインが `writer` なので問題ありません
- インストール済みシステム用 initramfs は `linux-lts` の `ata` `base` `cdrom` `ext4` `mmc` `nvme` `scsi` `usb` `virtio` `squashfs` 機能のみで構築しています（`kms` 等を外して小型化）。USB や NVMe、内蔵 SD スロットからの起動もドライバとしては含まれますが、テストは IDE ディスクのみです
- キーボード配列は `us` 前提です。JIS 配列なら `~/.xinitrc` に `setxkbmap jp` を追加し、`~/.config/fcitx5/profile` の `Default Layout` も `jp` にしてください
- 電源ボタン: `acpid` の既定ハンドラ（`/etc/acpi/handler.sh`）は、ノート PC（lid あり）ではサスペンド、それ以外では電源 OFF です
- 既定パスワードは `pomera` です。自動ログインなので通常は使いませんが、変更してください

## CI/CD（GitHub Actions）

| ワークフロー | トリガー | 内容 |
| --- | --- | --- |
| `.github/workflows/ci.yml` | `main` への push / Pull Request / 手動実行 / Release からの呼び出し | `lint` ジョブ（`sh -n`・ShellCheck・`py_compile`）と `qemu-boot-test` ジョブ（イメージ構築 → ISO 構築 → ディスクイメージ起動テスト → ISO インストールテスト → Artifact 保存） |
| `.github/workflows/release.yml` | `v*` タグの push | CI（`ci.yml`）を実行して成功したら、Mozc APK を取得・検証し、ディスクイメージと ISO をビルドして GitHub Release を作成 |

`qemu-boot-test` ジョブの流れ:

1. `vm/build-image.sh` で Alpine 3.25.1 + `linux-lts` + `setup-pomeranian.sh -c -l` の rootfs / `disk.raw` / `vmlinuz` / `initramfs` / `sd-test.img` を構築
2. `vm/build-iso.sh` で `root.squashfs`・カスタム initramfs・`pomeranian-os.iso` を構築
3. `vm/vm-test.py` でディスクイメージを起動し、Mozc 入力・SD 保存・ACPI 終了を検証
4. 大きな中間ファイルを削除してから `vm/iso-test.py` で ISO からの自動インストール・読み取り専用ルートでの起動・永続化を検証
5. 成否にかかわらずスクリーンショット（`*.png`）、シリアルログ、QEMU ログ、ビルドログを Artifact `qemu-boot-artifacts` として保存（14 日保持）

`ubuntu-latest` ランナーでは `/dev/kvm` が使えており、KVM で実行されます（無い場合は TCG にフォールバックしますが非常に遅いです）。

### リリースの切り方

```sh
git tag v0.3.0
git push origin v0.3.0
```

Release ワークフローが成功すると、GitHub Releases に次のファイルが添付されます（`v0.3.0` の例）。

- `pomeranian-os-v0.3.0-x86_64.iso` — インストーラー入りライブ ISO（約 416MB）
- `pomeranian-os-v0.3.0-x86_64.img.zst` — ディスクイメージ（zstd）
- `pomeranian-os-v0.3.0-x86_64-vmlinuz.gz` / `pomeranian-os-v0.3.0-x86_64-initramfs.gz` — カーネルと initramfs
- `fcitx5-mozc-3.35.6354.102.20261214-r0.apk` — Mozc APK ミラー（SHA-256 検証済み）
- `pomeranian-os-run-vm.sh` — ディスクイメージを QEMU で対話起動するヘルパー
- `README.md`、`SHA256SUMS`

### ディスクイメージを QEMU で手軽に起動する

```sh
# ダウンロードした .img.zst / -vmlinuz.gz / -initramfs.gz と pomeranian-os-run-vm.sh を同じディレクトリに置いて
chmod +x pomeranian-os-run-vm.sh
./pomeranian-os-run-vm.sh .
# 初回は ~/.cache/pomeranian-os/ に展開して QEMU を起動する（KVM が無ければ TCG）

# SD カードを試す場合
qemu-img create -f raw sd.img 64M && mkfs.vfat sd.img
./pomeranian-os-run-vm.sh . -device sdhci-pci,id=sdhci0 \
  -drive if=none,id=sddrv,file=sd.img,format=raw -device sd-card,drive=sddrv,bus=sd-bus
```

## ファイル構成

```
pomeranian-os/
├── README.md
├── setup-pomeranian.sh         メインのセットアップスクリプト（Alpine 3.25 上で root 実行）
├── install-leafpad.sh          Leafpad 0.8.18.1 のソースビルド（-l から呼ばれる）
├── files/
│   ├── pomera-sd-daemon        SD カード自動マウントデーモン (POSIX sh)
│   ├── pomera-sd.init          OpenRC サービス pomera-sd
│   ├── pomera-data.init        OpenRC サービス pomera-data（POMERA_DATA を /home にマウント）
│   └── pomeranian-install      インストーラー本体 (TUI + --auto、root 実行)
├── .github/workflows/
│   ├── ci.yml                  lint + イメージ/ISO 構築 + QEMU テスト 2 種
│   └── release.yml             タグ push でテスト → 配布物をビルド → GitHub Release
├── vm/
│   ├── README.md               QEMU 検証の手順
│   ├── build-image.sh          rootfs / disk.raw / vmlinuz / initramfs / sd-test.img を作る
│   ├── build-in-chroot.sh      イメージ内 (chroot) でのインストール処理
│   ├── build-iso.sh            root.squashfs・カスタム initramfs・pomeranian-os.iso を作る
│   ├── live-init.sh            カスタム initramfs の /init（ライブ / インストール済み兼用）
│   ├── vm-test.py              ディスクイメージ起動テスト (Mozc / SD 保存 / ACPI)
│   ├── iso-test.py             ISO 自動インストール + 読み取り専用ルート起動テスト
│   └── run-vm.sh               リリース版ディスクイメージを QEMU で対話起動するヘルパー
└── docs/screenshots/           QEMU 上での動作確認スクリーンショット
```

大きなファイル（`rootfs/`、`disk.raw`、`vmlinuz`、`initramfs`、`root.squashfs`、`pomeranian-os.iso`、`sd-test.img`、`artifacts/`）は `~/VMs/pomeranian-os/` にあります。

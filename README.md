# ポメラニアンOS セットアップキット（Alpine Linux 3.25）

[![CI](https://github.com/vbe-robotron/pomeranian-os/actions/workflows/ci.yml/badge.svg)](https://github.com/vbe-robotron/pomeranian-os/actions/workflows/ci.yml)

Xorg + Openbox + tint2 + Leafpad + **Fcitx5/Mozc** で「電源を入れると最大化されたエディタが開き、Ctrl+Space ですぐ日本語が打てて、SD カードに保存できる」環境を作るためのセットアップキットです。

もともと検討されていた手順書（検索AIの回答）を **Alpine Linux 3.25.1 で実際に検証したところ、Step 2 の `apk add` で失敗しました**。本キットはその原因を修正し、動く構成に置き換えたうえで、Mozc と外部 SD カード保存を追加したものです。

QEMU (KVM) 上で実際に起動し、**自動ログイン → Xorg → Openbox → Leafpad（最大化）→ Ctrl+Space で Mozc 有効化 → 「日本語の」入力 → Ctrl+S で SD カード（/media/sd）に保存 → ACPI 電源ボタンで終了**まで自動検証しています（詳細は [検証済みのこと](#検証済みのこと2026-12-20) と [vm/README.md](vm/README.md)）。

![QEMU 上で Mozc 変換中のところ](docs/screenshots/qemu-03-mozc-converting.png)

*vm-test.py が QEMU の画面を QMP の screendump で保存したもの（1280x800、Leafpad 最大化、Mozc 有効時は tint2 に Mozc の「あ」アイコン）*

![SD カードに保存したあと](docs/screenshots/qemu-09-after-save.png)

*`Ctrl+S` → `Ctrl+L` で `/media/sd/note.txt` を指定して保存したところ（タイトルが `note.txt` になる）*

## 元の手順書の問題点（Alpine 3.25.1 で確認）

| 元の記述 | 実際 |
| --- | --- |
| `apk add lxde-base leafpad ...` | `lxde-base` も `leafpad` も Alpine 3.25 の main / community に **存在しません**（`no such package` で失敗）。`lxpanel` / `lxde-common` / `startlxde` もありません。LXDE 関連で公式リポジトリにあるのは `lxsession` / `lxterminal` / `lxdm` / `pcmanfm` 程度です。Leafpad は v3.14 が最後のパッケージです。 |
| `@lxpanel --profile LXDE` / `exec startlxde` | パッケージが無いので動きません。`~/.config/lxsession/LXDE/autostart` も `lxde-common` 前提の構成です。 |
| `fcitx5-gtk` を入れれば GTK アプリで使える | `fcitx5-gtk` 単体には IM モジュールが入っていません（GTK クライアントライブラリと probing ツールのみ）。GTK3 用は `fcitx5-gtk3`、GTK4 用は `fcitx5-gtk4` です。さらに Alpine の `fcitx5-gtk` は `-DENABLE_GTK2_IM_MODULE=OFF` でビルドされており、**GTK2 アプリ（Leafpad）用の IM モジュールは存在しません**。→ Leafpad は XIM 経由（`GTK_IM_MODULE=xim` + `XMODIFIERS=@im=fcitx`）で fcitx5 につなぎます。 |
| `fcitx5-anthy` を入れるだけ | プロファイルに IM が登録されている保証がないため、本キットでは `~/.config/fcitx5/profile` を明示的に生成します（現在の既定は Mozc、Anthy は予備）。 |
| `apk add agetty` | v3.25 では `agetty` パッケージが main にあり `/sbin/agetty` が入ります（この記述自体は正しい）。 |
| `font-noto-cjk` | 存在しますが 88.8MB あります。日本語だけなら `font-ipaex`（13.3MB、IPAexゴシック/明朝）で十分です。 |
| `fcitx5-configtool` | 動きますが Qt6 を引き込み大きくなります。本キットでは任意にしています。 |

## 修正後の構成

| 役割 | 元の案 | 本キット |
| --- | --- | --- |
| ディスプレイ | Xorg | Xorg（`setup-xorg-base`） |
| ウィンドウマネージャ | LXDE (Openbox) | `openbox` |
| パネル | lxpanel | `tint2`（タスクバー・時計・IME 表示） |
| ファイルマネージャ | pcmanfm | `pcmanfm`（インストールのみ。自動起動しない） |
| エディタ | Leafpad | `mousepad`、または `-l` で **Leafpad 0.8.18.1 をソースからビルド**して使用 |
| IME | Fcitx5 + Anthy | `fcitx5` + **`fcitx5-mozc`（既定）** + `fcitx5-anthy`（予備）+ `fcitx5-gtk3`（+ GTK2 は XIM 経由） |
| フォント | font-noto-cjk | `font-ipaex` + `font-dejavu` |
| 自動ログイン | agetty + `.profile` | 同じ（`/sbin/agetty --autologin writer --noclear tty1 linux`） |
| 外部 SD カード | （無し） | **`pomera-sd` デーモンが `/media/sd` に自動マウント**、保存ダイアログの Places に「sd」、`~/SDカード` シンボリックリンク |

## 使い方

Alpine Linux 3.25（standard / extended など）を `setup-alpine` でディスク（sys モード）にインストールし、再起動後に root でログインしてから実行します。

```sh
# リポジトリの community が有効になっている必要はありません（setup-xorg-base が有効化します）

# 1) Mousepad 構成（速い）
sh setup-pomeranian.sh

# 2) Leafpad 構成（ソースからビルド。ビルドに数分かかります）
sh setup-pomeranian.sh -l

# ユーザー名・パスワード・タイムゾーンを変える場合
sh setup-pomeranian.sh -u pomera -p '好きなパスワード' -t Asia/Tokyo
```

実行後に `reboot` すると、tty1 に自動ログインして Xorg + Openbox + tint2 + エディタが起動します。

- **日本語入力（Mozc）**: `Ctrl+Space` で Mozc の ON/OFF。ON の間は tint2 の通知領域に Mozc の「あ」アイコンが表示されます（OFF は `en`）。
  - ローマ字で打つと未確定文字列と候補が表示され、`Space` で変換、`Tab` で候補選択、`Return` で確定します（例: `nihongo` → `Space` → `Return` で「日本語」）。
  - 予備として Anthy もプロファイルに登録されています（切り替えは `fcitx5-configtool` を入れるか `~/.config/fcitx5/profile` を編集）。
- **外部 SD カード保存**: SD カード（または USB カードリーダー・USB メモリ）を挿すと `/media/sd` に自動マウントされます。
  - Leafpad の `Ctrl+S` の保存ダイアログで、左の Places に表示される **「sd」** を選ぶか、`~/SDカード` を開いて保存します。`Ctrl+L` で `/media/sd/note.txt` のように直接パスを入力しても保存できます。
  - 対応ファイルシステム: **vfat / exfat / ext2 / ext3 / ext4**（vfat/exfat は `writer` 所有・UTF-8 ファイル名でマウント）。
  - カードを抜くと自動でアンマウントします。動作ログは `/var/log/pomera-sd.log`。
  - 内蔵 SD スロット（`/dev/mmcblk*`）を使うには mmc/sdhci ドライバのあるカーネル（`linux-lts`）が必要です。`linux-virt` には mmc ドライバが無いため、その場合は USB カードリーダーを使ってください（標準の `setup-alpine` は `linux-lts` を入れるので通常は問題ありません）。
- **緊急時のコンソール**: `Ctrl+Alt+F2`（tty2 以降は通常のログイン画面のまま残しています）。
- **X を終了した場合**: `exec startx` しているためログアウト扱いになり、init が tty1 の agetty を再起動して X が再び立ち上がります。
- `setup-pomeranian.sh` は何度実行しても設定を上書きして再適用できます。

### オプション

```
-u USER       執筆用ユーザー名 (既定: writer)
-p PASSWORD   そのユーザーのパスワード (既定: pomera)
-t TIMEZONE   タイムゾーン (既定: Asia/Tokyo)
-l            Leafpad 0.8.18.1 をソースからビルドして既定エディタにする
-c            コンテナ/イメージ構築用: setup-xorg-base とサービスの起動をスキップする
```

## インストールされるもの

`setup-xorg-base` が次を入れて community リポジトリを有効化し、udev をセットアップします。

- `xorg-server` `xf86-input-libinput` `xinit` `eudev` `mesa-dri-gallium`

続けて次を追加します。

- `openbox` `tint2` `pcmanfm` `mousepad` `xsetroot`
- `font-ipaex` `font-dejavu`
- `fcitx5` `fcitx5-anthy` `fcitx5-gtk3`
- `dbus-x11` `agetty` `acpid` `tzdata` `blkid`

さらに:

- **`fcitx5-mozc`** — Alpine 3.25 の公式リポジトリには無く、`edge/testing` にのみあります。本キットではビルド済み APK（`fcitx5-mozc-3.35.6354.102.20261214-r0.apk`、SHA-256 `05849b06…2236f`）を取得して SHA-256 を検証してから `apk add --allow-untrusted` で導入します。依存する `fcitx5` と Qt6 は Alpine 3.25 のパッケージで解決できます。APK は GitHub Release v0.2.0 にもミラー添付しており、スクリプトは Release → edge/testing の順に取得を試みます（`POMERANIAN_MOZC_APK_URL` で上書き可）。edge は更新が速いため、バージョンとハッシュを固定しています。
- **`pomera-sd`** — `files/pomera-sd-daemon` を `/usr/local/sbin/pomera-sd-daemon` に、`files/pomera-sd.init` を `/etc/init.d/pomera-sd` に配置し、OpenRC の `default` ランレベルに登録します。
- `-l` を付けた場合のみ、`install-leafpad.sh` が一時的に `build-base` `gtk+2.0-dev` `intltool` を入れて Leafpad 0.8.18.1 をビルドし、ビルド依存だけを削除します（`gtk+2.0` ランタイムは残します）。

目安サイズ: Alpine 3.25.1 + `linux-lts` + Xorg + 本キット + Mozc で、`apk` の表示で展開後 **約 765 MiB**（315 パッケージ、Leafpad のビルド依存削除後。initramfs などの生成物は別）。QEMU テスト用の ext4 ディスクイメージは実使用約 0.9GB です。

## 外部 SD カード自動マウント（pomera-sd）の仕組み

- OpenRC サービス `pomera-sd` が `/usr/local/sbin/pomera-sd-daemon` を常駐起動します。
- 起動時に `/sys/class/block/*` を走査して、すでに挿さっているカードをマウントします。
- 起動後は `udevadm monitor --udev --property --subsystem-match=block` のイベントを監視し、追加されたパーティション（またはファイルシステム直書きのディスク）を `/media/sd` にマウント、取り外しイベントでアンマウントします。
- 対象は **`mmcblk*`（SD カード）** と、**`/sys/block/<disk>/removable` が 1 のディスク（USB カードリーダー・USB メモリ）** です。`loop` や `sr`（CD）などは無視します。
- ファイルシステムは `blkid` で判定し、`vfat`/`exfat` は `uid=writer,gid=writer,umask=0002,iocharset=utf8,flush`（exfat は `flush` なし）でマウント、`ext2/3/4` は `rw` でマウント後にマウントポイントの所有者を `writer` にします。
- 保存先への導線として、`~/.gtk-bookmarks`（GTK2/Leafpad）と `~/.config/gtk-3.0/bookmarks`（GTK3/Mousepad）に `file:///media/sd SDカード` を登録し、`~/SDカード` → `/media/sd` のシンボリックリンクも作ります（Leafpad の保存ダイアログでは Places に「sd」と表示されます）。
- ログ: `/var/log/pomera-sd.log`。手動確認は `cat /var/log/pomera-sd.log` や `mount | grep media`。

## 起動の流れ

```
busybox init (/etc/inittab)
  ├─ sysinit/boot: udev, udev-trigger, udev-settle ...
  ├─ default: acpid, dbus, udev-postmount, pomera-sd (SD カード自動マウント)
  └─ tty1: /sbin/agetty --autologin writer --noclear tty1 linux
       └─ /bin/sh (login shell)
            └─ ~/.profile: tty1 かつ DISPLAY 未設定なら exec startx
                 └─ ~/.xinitrc
                      └─ dbus-run-session 内で fcitx5 -d → D-Bus 名 org.fcitx.Fcitx5 の出現を待つ → openbox-session
                           └─ ~/.config/openbox/autostart
                                ├─ tint2 &
                                ├─ xsetroot -solid "#f3ecdc" &   (生成りの背景)
                                └─ mousepad &  または  GTK_IM_MODULE=xim leafpad &
```

- `.xinitrc` は `fcitx5 -d` の直後に `dbus-send` で `org.fcitx.Fcitx5` の D-Bus 名が現れるまで待ってから（最大 20 秒）Openbox とエディタを起動します。低速なマシンで fcitx5 の準備前に打ち始めてしまうのを防ぐためです。
- `~/.config/openbox/rc.xml` は Alpine 既定のものをコピーし、Leafpad（class `Leafpad`）と Mousepad（class `Org.xfce.mousepad`）を起動時から最大化するルールを追記しています。
- `~/.config/fcitx5/profile` に `keyboard-us`、`mozc`、`anthy` を登録し、`DefaultIM=mozc` にしています。
- `writer` は `video` `input` `audio` グループに追加します（Alpine で Xorg を一般ユーザーで起動するために必要）。

## 検証済みのこと（2026-12-20）

### 1. QEMU (KVM) での実起動テスト

`vm/build-image.sh` で Alpine 3.25.1 + **Linux 7.3.10-0-lts** + `setup-pomeranian.sh -c -l`（Leafpad 構成）の起動可能な ext4 イメージを作り、`vm/vm-test.py` で QEMU 11.1.4（`-machine pc -cpu host -enable-kvm -vga std`、`-device sdhci-pci` + 64MB のテスト用 SD カードイメージを接続）を起動して確認しました。**すべて成功しています。**

- **ブート**: OpenRC が `udev` `udev-trigger` `udev-settle` `udev-postmount` `acpid` `dbus` `pomera-sd` をすべて `[ ok ]` で起動（`serial.log`）
- **自動ログイン → X 起動**: tty1 の `agetty --autologin writer` → `.profile` の `exec startx` → `.xinitrc` → `dbus-run-session` → fcitx5 → openbox-session。ログイン操作なしで 25 秒以内に画面が出る
- **Xorg**: X.Org 1.21.26 が `/dev/dri/card0` に対して **modesetting ドライバ**で起動、1280x800、キーボードとマウスは **libinput** で認識（`/home/writer/.local/share/xorg/Xorg.0.log`）
- **デスクトップ**: Openbox が Leafpad を最大化、tint2 が画面下部に常駐、Leafpad がフォーカスを持つ
- **日本語入力（Fcitx5-Mozc）**（QMP/HMP `sendkey` で PS/2 キーボード入力を送信）:
  - `Ctrl+Space` → tint2 の表示が `en` から Mozc の「あ」アイコンに変わり Mozc が有効化
  - `nihongo` → 未確定「にほんご」と候補（日本語・日本語と英語・日本語教育）を表示、`Space` → 候補「日本語」、`Return` → 確定
  - `no` → `Space` → `Return` で「の」→ 画面は「日本語の」
  - `Ctrl+Space` で英数に戻して `pomera` → 画面は「日本語のpomera」
  - スクリーンショット: `docs/screenshots/qemu-02-mozc-preedit.png` 〜 `qemu-06-after-english.png`
- **SD カード自動マウントと保存**:
  - 起動時に `/dev/mmcblk0`（ext4、ラベル `POMERA_SD`）が `/media/sd` に自動マウント（`/var/log/pomera-sd.log` に `mounted /dev/mmcblk0 (ext4, label=POMERA_SD) on /media/sd`）
  - Leafpad で `Ctrl+S` → 保存ダイアログ（Places に「sd」が表示される）→ `Ctrl+L` → `/media/sd/note.txt` → `Return` で保存（タイトルが `note.txt` に変化）
  - 終了後にホスト側で SD カードイメージを `debugfs` で検査し、`/note.txt` の内容が **`日本語のpomera`** であること、`pomera-sd` のログに自動マウントの記録があることを確認
  - **vfat でも追加確認**: 64MB の vfat (FAT32, ラベル `POMERASD`) イメージに差し替えて同じ操作を行い、`mounted /dev/mmcblk0 (vfat, label=POMERASD) on /media/sd` と、保存された `note.txt`（内容 `日本語のpomera`）を mtools で確認
  - スクリーンショット: `docs/screenshots/qemu-07-save-dialog.png` 〜 `qemu-09-after-save.png`
- **ACPI 電源ボタン**: QMP `system_powerdown` を送ると、acpid の既定ハンドラが `poweroff` を実行し、QEMU が exit 0 で終了（`serial.log` 末尾に `reboot: Power down`）

vm-test.py は上記のうち、ACPI 電源 OFF、スクリーンショットの PPM ピクセル比較 5 項目（IME 表示 `en`→「あ」、未確定→変換候補、確定、本文への入力、`pomera` の追記）、SD カードの `/note.txt` の内容、`pomera-sd` の自動マウントログを自動判定し、1 つでも失敗すると終了コード 1 を返します。

### 2. Docker コンテナ (`alpine:3.25`) での確認

- 元の `apk add lxde-base leafpad ...` が `leafpad` と `lxde-base` の `no such package` で失敗すること
- 本キットのパッケージ集合が依存解決・実インストールできること
- Leafpad 0.8.18.1 が Alpine 3.25 でビルド・インストールでき、`ldd /usr/bin/leafpad` の未解決ライブラリが無く、ビルド依存（gcc など）が削除されること
- `fcitx5-mozc` の edge/testing APK が Alpine 3.25 の `fcitx5` / Qt6 で依存解決でき、非 root ユーザーで `Loaded addon mozc` まで起動すること

### 再現方法

`vm/README.md` に、イメージ構築から QEMU テストまでのコマンドをまとめています。大きなファイル（`disk.raw`、`vmlinuz`、`initramfs`、`sd-test.img`、`artifacts/`）は `~/VMs/pomeranian-os/` に置いてあります。

## 未検証・注意点

- **実機（物理 PC）での動作は未検証**です。QEMU/KVM 上では Xorg (modesetting + libinput)・agetty 自動ログイン・udev・acpid・Mozc・SD カード自動マウント（mmcblk / ext4・vfat）まで確認しましたが、実機の GPU ドライバ（Intel / AMD / NVIDIA）や Wi-Fi、サスペンドは別途確認が必要です。古い Intel 機では `apk add xf86-video-intel` を検討してください。
- **SD カードの取り外し（remove イベント）は QEMU では未検証**です（sdhci-pci のテストカードは起動時接続のみ）。`udevadm monitor` の remove イベントでアンマウントする実装ですが、実機でカードを抜く前に保存が終わっていることを確認してください。書き込み中に抜くとデータが壊れる可能性があります。
- **exfat / ext2 / ext3 での実マウントは未検証**です（QEMU テストは ext4 と vfat で実施）。カーネルモジュール（exfat など）は `linux-lts` に含まれています。
- `fcitx5-mozc` は Alpine `edge/testing` のビルド済み APK（バージョン・SHA-256 固定）を使っています。Alpine 3.25 の `fcitx5` 5.1.23 と Qt6 で動作確認しましたが、公式の v3.25 リポジトリには入っていません。APK は Release v0.2.0 にミラーしています。expat 等の将来の soname 変更で動かなくなる可能性はあります。
- Mozc は非 root ユーザー（`writer`）で起動する必要があります（root では `Do not execute Mozc server as high authority` で拒否されます）。本キットは自動ログインを `writer` で行うため問題ありません。
- `linux-virt` には mmc/sdhci ドライバが含まれず、内蔵 SD スロットは使えません（USB カードリーダーは可）。本キットの QEMU イメージと標準の `setup-alpine` は `linux-lts` を使います。イメージ構築では 844MB の全ファームウェアを避けるため `linux-firmware-none` を先にインストールしています（実機インストーラーは標準どおりファームウェアを入れてください）。
- 実機用の通常モード（`setup-pomeranian.sh -l`、`-c` なし）は `setup-xorg-base` を呼びます。このスクリプトの内容は Alpine 公式 `alpine-conf 3.23.0-r0` で確認済みで、`-c` モードは同じパッケージ（`xorg-server` `xf86-input-libinput` `xinit` `eudev` `mesa-dri-gallium`）と同等の設定（udev の `rc-update`）を QEMU イメージ構築時に検証しています。
- QEMU の標準 VGA では GPU 支援が無いため、Xorg ログに glamor が llvmpipe を拒否してソフトウェア描画にフォールバックする旨が出ます（動作に問題はありません）。`fbdev` / `vesa` モジュール読み込み失敗の EE は modesetting への自動プローブに伴う無害なものです。
- 配布用 ISO イメージ（`mkimage.sh` など）はまだ作っていません。QEMU 検証は `-kernel` / `-initrd` 直接起動です。
- キーボード配列は `us` 前提です。JIS 配列なら `~/.xinitrc` に `setxkbmap jp` を追加し、`~/.config/fcitx5/profile` の `Default Layout` も `jp` にしてください。
- 電源ボタン: `acpid` の既定ハンドラ（`/etc/acpi/handler.sh`）は、ノート PC（lid あり）ではサスペンド、それ以外では電源 OFF です（QEMU では lid が無いため電源 OFF になりました）。
- fcitx5 はログに `XDG_RUNTIME_DIR` や Wayland 接続のエラーを出しますが、X11 では無害です。
- 既定パスワードは `pomera` です。自動ログインなので通常は使いませんが、変更してください。

## カスタマイズのヒント

```sh
# 入力方式を GUI で設定したい場合（Qt6 を引き込み大きめ）
apk add fcitx5-configtool

# ファイルマネージャをパネルから使いたい場合は tint2 の設定か openbox のメニューから pcmanfm を起動
# ターミナルが欲しい場合
apk add lxterminal
```

## CI/CD（GitHub Actions）

| ワークフロー | トリガー | 内容 |
| --- | --- | --- |
| `.github/workflows/ci.yml` | `main` への push / Pull Request / 手動実行 / Release からの呼び出し | `lint` ジョブ（`sh -n`・ShellCheck・`py_compile`）と `qemu-boot-test` ジョブ（イメージ構築 → QEMU 起動テスト → Artifact 保存） |
| `.github/workflows/release.yml` | `v*` タグの push | CI（`ci.yml`）を実行して成功したら、Mozc APK を取得・検証し、配布用イメージをビルドして GitHub Release を作成 |

### `qemu-boot-test` ジョブの中身

- `ubuntu-latest` ランナーで `/dev/kvm` が使えれば KVM、無ければ TCG（ソフトウェアエミュレーション）に自動フォールバックします（GitHub のランナーでは KVM が使えています）。
- `vm/build-image.sh` で Alpine 3.25.1 + `linux-lts` + `setup-pomeranian.sh -c -l` + テスト用 SD カード（`sd-test.img`）を構築します。
- `vm/vm-test.py` で QEMU を起動し、QMP で `Ctrl+Space` → `nihongo` → `Space` → `Return` → `no` → `Space` → `Return` → `Ctrl+Space` → `pomera` → `Ctrl+S` → `Ctrl+L` → `/media/sd/note.txt` → `Return` を送信します。
- 次のすべてが満たされたときだけ終了コード 0 になります。
  - ACPI 電源ボタンでゲストが poweroff し、QEMU が exit 0 で終了すること
  - スクリーンショットの PPM ピクセル比較 5 項目（`en`→Mozc「あ」の変化、「にほんご」→「日本語」の候補表示、確定、本文への入力、`pomera` の追記）
  - SD カードイメージの `/note.txt` が `日本語のpomera` であること、`pomera-sd` のログに `/dev/mmcblk` の自動マウントがあること
- 成否にかかわらずスクリーンショット（`01-booted.png`〜`09-after-save.png`）、`serial.log`、`qmp-transcript.log`、`build-image.log` を Artifact `qemu-boot-artifacts` として保存します（14 日保持）。

### リリースの切り方

```sh
git tag v0.2.0
git push origin v0.2.0
```

Release ワークフローが成功すると、GitHub Releases に次のファイルが添付されます（`v0.2.0` の例）。

- `pomeranian-os-v0.2.0-x86_64.img.zst` — 起動可能な ext4 ディスクイメージ（zstd 圧縮）
- `pomeranian-os-v0.2.0-x86_64-vmlinuz.gz` / `pomeranian-os-v0.2.0-x86_64-initramfs.gz` — カーネル（linux-lts）と initramfs
- `fcitx5-mozc-3.35.6354.102.20261214-r0.apk` — `setup-pomeranian.sh` が使う Mozc APK のミラー（SHA-256 検証済み）
- `pomeranian-os-run-vm.sh` — これらを QEMU で対話的に起動するヘルパー（`vm/run-vm.sh`）
- `README.md`、`SHA256SUMS`

リリース版の起動:

```sh
# ダウンロードしたイメージ・カーネル・initramfs と pomeranian-os-run-vm.sh を同じディレクトリに置いて
chmod +x pomeranian-os-run-vm.sh
./pomeranian-os-run-vm.sh .
# 初回は ~/.cache/pomeranian-os/ にディスクイメージを展開して QEMU を起動する
# (KVM が使えなければ自動で TCG になる。追加の QEMU オプションはスクリプトの後ろに渡す)

# SD カードを試す場合（FAT のイメージを 1 つ作って SD カードとして接続）
qemu-img create -f raw sd.img 64M && mkfs.vfat sd.img
./pomeranian-os-run-vm.sh . -device sdhci-pci,id=sdhci0 \
  -drive if=none,id=sddrv,file=sd.img,format=raw -device sd-card,drive=sddrv,bus=sd-bus
```

## ファイル構成

```
pomeranian-os/
├── README.md
├── setup-pomeranian.sh      メインのセットアップスクリプト（Alpine 3.25 上で root 実行）
├── install-leafpad.sh       Leafpad 0.8.18.1 のソースビルド（setup-pomeranian.sh -l から呼ばれる）
├── files/
│   ├── pomera-sd-daemon     SD カード自動マウントデーモン (POSIX sh)
│   └── pomera-sd.init       OpenRC サービス pomera-sd
├── .github/workflows/
│   ├── ci.yml               lint + QEMU 起動テスト
│   └── release.yml          タグ push でテスト → 配布物をビルド → GitHub Release
├── vm/
│   ├── README.md            QEMU 検証の手順
│   ├── build-image.sh       特権付き alpine:3.25 コンテナで起動可能な ext4 イメージを作る
│   ├── build-in-chroot.sh   イメージ内 (chroot) で alpine-base / linux-lts / 本キットを適用
│   ├── vm-test.py           QEMU (KVM/TCG) を QMP で操作し、Mozc 入力・SD カード保存まで検証
│   └── run-vm.sh            リリース版イメージを QEMU で対話起動するヘルパー
└── docs/screenshots/        QEMU 上での動作確認スクリーンショット
```

大きなファイル（`disk.raw`、`vmlinuz`、`initramfs`、`sd-test.img`、テスト結果の `artifacts/`）は `~/VMs/pomeranian-os/` にあります。

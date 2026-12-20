# ポメラニアンOS セットアップキット（Alpine Linux 3.25）

[![CI](https://github.com/vbe-robotron/pomeranian-os/actions/workflows/ci.yml/badge.svg)](https://github.com/vbe-robotron/pomeranian-os/actions/workflows/ci.yml)

Xorg + Openbox + tint2 + エディタ + Fcitx5/Anthy で「電源を入れると最大化されたエディタが開き、Ctrl+Space ですぐ日本語が打てる」環境を作るためのセットアップスクリプトです。

これまで検討されていた手順書（検索AIの回答）を **Alpine Linux 3.25.1 で実際に検証したところ、Step 2 の `apk add` で失敗しました**。本キットはその原因を修正し、動く構成に置き換えたものです。

QEMU (KVM) 上で実際に起動し、**自動ログイン → Xorg → Openbox → Leafpad（最大化）→ Ctrl+Space で Anthy 有効化 → 「日本語の」入力 → ACPI 電源ボタンで終了**まで動作確認済みです（詳細は [検証済みのこと](#検証済みのこと2026-12-20) と [vm/README.md](vm/README.md)）。

![QEMU 上で Anthy 入力したところ（日本語のpomera）](docs/screenshots/qemu-06-after-english.png)

*vm-test.py が QEMU の画面を QMP の screendump で保存したもの（1280x800、Leafpad 最大化、tint2 パネル、Anthy 有効時は `AG` 表示）*

## 元の手順書の問題点（Alpine 3.25.1 で確認）

| 元の記述 | 実際 |
| --- | --- |
| `apk add lxde-base leafpad ...` | `lxde-base` も `leafpad` も Alpine 3.25 の main / community に **存在しません**（`no such package` で失敗）。`lxpanel` / `lxde-common` / `startlxde` もありません。LXDE 関連で公式リポジトリにあるのは `lxsession` / `lxterminal` / `lxdm` / `pcmanfm` 程度です。Leafpad は v3.14 が最後のパッケージです。 |
| `@lxpanel --profile LXDE` / `exec startlxde` | パッケージが無いので動きません。`~/.config/lxsession/LXDE/autostart` も `lxde-common` 前提の構成です。 |
| `fcitx5-gtk` を入れれば GTK アプリで使える | `fcitx5-gtk` 単体には IM モジュールが入っていません（GTK クライアントライブラリと probing ツールのみ）。GTK3 用は `fcitx5-gtk3`、GTK4 用は `fcitx5-gtk4` です。さらに Alpine の `fcitx5-gtk` は `-DENABLE_GTK2_IM_MODULE=OFF` でビルドされており、**GTK2 アプリ（Leafpad）用の IM モジュールは存在しません**。→ Leafpad は XIM 経由（`GTK_IM_MODULE=xim` + `XMODIFIERS=@im=fcitx`）で fcitx5 につなぎます。 |
| `fcitx5-anthy` を入れるだけ | プロファイルに Anthy が登録されている保証がないため、本キットでは `~/.config/fcitx5/profile` を明示的に生成します。 |
| `apk add agetty` | v3.25 では `agetty` パッケージが main にあり `/sbin/agetty` が入ります（この記述自体は正しい）。 |
| `font-noto-cjk` | 存在しますが 88.8MB あります。日本語だけなら `font-ipaex`（13.3MB、IPAexゴシック/明朝）で十分です。 |
| `fcitx5-configtool` | 動きますが Qt6 を引き込み、構成によっては展開後サイズが約 280MB 増えます。本キットでは任意にしています。 |

## 修正後の構成

| 役割 | 元の案 | 本キット（公式リポジトリのみ） |
| --- | --- | --- |
| ディスプレイ | Xorg | Xorg（`setup-xorg-base`） |
| ウィンドウマネージャ | LXDE (Openbox) | `openbox` |
| パネル | lxpanel | `tint2`（タスクバー・時計・キーボード/IME 表示） |
| ファイルマネージャ | pcmanfm | `pcmanfm`（インストールのみ。自動起動しない） |
| エディタ | Leafpad | `mousepad`、または `-l` で **Leafpad 0.8.18.1 をソースからビルド**して使用 |
| IME | Fcitx5 + Anthy | `fcitx5` + `fcitx5-anthy` + `fcitx5-gtk3`（+ GTK2 は XIM 経由） |
| フォント | font-noto-cjk | `font-ipaex` + `font-dejavu` |
| 自動ログイン | agetty + `.profile` | 同じ（`/sbin/agetty --autologin writer --noclear tty1 linux`） |

## 使い方

Alpine Linux 3.25（standard / extended など）を `setup-alpine` でディスク（sys モード）にインストールし、再起動後に root でログインしてから実行します。

```sh
# リポジトリの community が有効になっている必要はありません（setup-xorg-base が有効化します）

# 1) Mousepad 構成（公式パッケージのみ・速い）
sh setup-pomeranian.sh

# 2) Leafpad 構成（ソースからビルド。ビルドに数分かかります）
sh setup-pomeranian.sh -l

# ユーザー名・パスワード・タイムゾーンを変える場合
sh setup-pomeranian.sh -u pomera -p '好きなパスワード' -t Asia/Tokyo
```

実行後に `reboot` すると、tty1 に自動ログインして Xorg + Openbox + tint2 + エディタが起動します。

- **日本語入力**: `Ctrl+Space` で Anthy の ON/OFF。Anthy が有効な間は tint2 の通知領域に `AG` と表示されます（`en` は US 配列のとき）。
- **緊急時のコンソール**: `Ctrl+Alt+F2`（tty2 以降は通常のログイン画面のまま残しています）。
- **X を終了した場合**: `exec startx` しているためログアウト扱いになり、init が tty1 の agetty を再起動して X が再び立ち上がります。
- `setup-pomeranian.sh` は何度実行しても設定を上書きして再適用できます。

### オプション

```
-u USER       執筆用ユーザー名 (既定: writer)
-p PASSWORD   そのユーザーのパスワード (既定: pomera)
-t TIMEZONE   タイムゾーン (既定: Asia/Tokyo)
-l            Leafpad 0.8.18.1 をソースからビルドして既定エディタにする
-c            コンテナ検証用: setup-xorg-base とサービスの起動をスキップする
```

## インストールされるもの

`setup-xorg-base` が次を入れて community リポジトリを有効化し、udev をセットアップします。

- `xorg-server` `xf86-input-libinput` `xinit` `eudev` `mesa-dri-gallium`

続けて次を追加します。

- `openbox` `tint2` `pcmanfm` `mousepad` `xsetroot`
- `font-ipaex` `font-dejavu`
- `fcitx5` `fcitx5-anthy` `fcitx5-gtk3`
- `dbus-x11` `agetty` `acpid` `tzdata`

`-l` を付けた場合のみ、`install-leafpad.sh` が一時的に `build-base` `gtk+2.0-dev` `intltool` を入れて Leafpad 0.8.18.1 をビルドし、ビルド依存だけを削除します（`gtk+2.0` ランタイムは残します）。

目安サイズ（`alpine:3.25` コンテナのベース込み、`apk add --simulate` の表示値）:

| 構成 | 展開後サイズ | パッケージ数 |
| --- | --- | --- |
| 本キットの既定構成 | 約 535 MiB | 273 |
| 既定構成 + `lxterminal` `lxsession` `fcitx5-configtool` `feh` | 約 815 MiB | 363 |

## 起動の流れ

```
busybox init (/etc/inittab)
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
- `~/.config/fcitx5/profile` に `keyboard-us` と `anthy` を登録し、`DefaultIM=anthy` にしています。
- `writer` は `video` `input` `audio` グループに追加します（Alpine で Xorg を一般ユーザーで起動するために必要）。

## 検証済みのこと（2026-12-20）

### 1. QEMU (KVM) での実起動テスト

`vm/build-image.sh` で Alpine 3.25.1 + Linux 7.3.10-0-virt + `setup-pomeranian.sh -c -l`（Leafpad 構成）の起動可能な ext4 イメージを作り、`vm/vm-test.py` で QEMU 11.1.4（`-machine pc -cpu host -enable-kvm -vga std`、カーネルと initramfs を直接渡して `root=/dev/vda`）を起動して確認しました。**すべて成功しています。**

- **ブート**: OpenRC が `udev` `udev-trigger` `udev-settle` `udev-postmount` `acpid` `dbus` をすべて `[ ok ]` で起動（`serial.log`）
- **自動ログイン → X 起動**: tty1 の `agetty --autologin writer` → `.profile` の `exec startx` → `.xinitrc` → `dbus-run-session` → fcitx5 → openbox-session。ログイン操作なしで 18 秒以内に画面が出る
- **Xorg**: X.Org 1.21.1.26 が `/dev/dri/card0` に対して **modesetting ドライバ**で起動、`Virtual-1` 1280x800、キーボードとマウスは **libinput** で認識（`/home/writer/.local/share/xorg/Xorg.0.log`）
- **デスクトップ**: Openbox が Leafpad を最大化、tint2 が画面下部に常駐、`xsetroot` で背景色を設定、Leafpad がフォーカスを持つ
- **日本語入力**（QMP/HMP `sendkey` で PS/2 キーボード入力を送信）:
  - `Ctrl+Space` → tint2 の表示が `en` から `AG` に変わり Anthy が有効化
  - `nihongo` → 未確定文字列「にほんご」、`Space` → 候補「日本語」、`Return` → 確定
  - `no` → `Space` → `Return` で「の」→ 画面は「日本語の」
  - `Ctrl+Space` で英数に戻して `pomera` → 画面は「日本語のpomera」
  - スクリーンショット: `docs/screenshots/qemu-01-booted.png` 〜 `qemu-06-after-english.png`
- **ACPI 電源ボタン**: QMP `system_powerdown` を送ると、acpid の既定ハンドラが `poweroff` を実行し、QEMU が exit 0 で終了（`serial.log` 末尾に `reboot: Power down`）

![変換候補](docs/screenshots/qemu-03-anthy-converting.png)

*vm-test.py が保存した変換中の画面（「日本語」が候補表示、tint2 に `AG`）*

### 2. Docker コンテナ (`alpine:3.25`) での確認

- 元の `apk add lxde-base leafpad ...` が `leafpad` と `lxde-base` の `no such package` で失敗すること
- 本キットのパッケージ集合が依存解決・実インストールできること
- `setup-pomeranian.sh -c`（Mousepad 構成）と `setup-pomeranian.sh -c -l`（Leafpad 構成）がどちらも最後まで完了すること
- Leafpad 0.8.18.1 が Alpine 3.25 でビルド・インストールでき、`ldd /usr/bin/leafpad` の未解決ライブラリが無く、ビルド依存（gcc など）が削除されること
- Xvfb 上で `writer` として `.xinitrc` を起動し、Mousepad（`fcitx5-gtk3` 経由）でも `Ctrl+Space` → `nihongo` → `Space` → `Return` → 「日本語の」が入力できること（`docs/screenshots/leafpad-anthy-1024x768.png` は Xvfb 上での Leafpad の様子）

### 再現方法

`vm/README.md` に、イメージ構築から QEMU テストまでのコマンドをまとめています。大きなファイル（`disk.raw` など）は `~/VMs/pomeranian-os/` に置いてあります。

## 未検証・注意点

- **実機（物理 PC）での動作は未検証**です。QEMU/KVM 上では Xorg (modesetting + libinput)・agetty 自動ログイン・udev・acpid まで確認しましたが、実機の GPU ドライバ（Intel / AMD / NVIDIA）や Wi-Fi、サスペンドは別途確認が必要です。古い Intel 機では `apk add xf86-video-intel` を検討してください。
- 実機用の通常モード（`setup-pomeranian.sh -l`、`-c` なし）は `setup-xorg-base` を呼びます。このスクリプトの内容は Alpine 公式 `alpine-conf 3.23.0-r0` で確認済みで、`-c` モードは同じパッケージ（`xorg-server` `xf86-input-libinput` `xinit` `eudev` `mesa-dri-gallium`）と同等の設定（udev の `rc-update`）を QEMU イメージ構築時に検証しています。
- QEMU の標準 VGA では GPU 支援が無いため、Xorg ログに glamor が llvmpipe を拒否してソフトウェア描画にフォールバックする旨が出ます（動作に問題はありません）。`fbdev` / `vesa` モジュール読み込み失敗の EE は modesetting への自動プローブに伴う無害なものです。
- 配布用 ISO イメージ（`mkimage.sh` など）はまだ作っていません。今回の QEMU 検証は `-kernel` / `-initrd` 直接起動です。
- キーボード配列は `us` 前提です。JIS 配列なら `~/.xinitrc` に `setxkbmap jp` を追加し、`~/.config/fcitx5/profile` の `Default Layout` も `jp` にしてください。
- 電源ボタン: `acpid` の既定ハンドラ（`/etc/acpi/handler.sh`）は、ノート PC（lid あり）ではサスペンド、それ以外では電源 OFF です（QEMU では lid が無いため電源 OFF になりました）。
- fcitx5 はログに `XDG_RUNTIME_DIR` や Wayland 接続のエラーを出しますが、X11 では無害です。
- 既定パスワードは `pomera` です。自動ログインなので通常は使いませんが、変更してください。

## カスタマイズのヒント

```sh
# 入力方式を GUI で設定したい場合（Qt6 を引き込むため大きめ）
apk add fcitx5-configtool

# ファイルマネージャをパネルから使いたい場合は tint2 の設定か openbox のメニューから pcmanfm を起動
# ターミナルが欲しい場合
apk add lxterminal
```

## CI/CD（GitHub Actions）

| ワークフロー | トリガー | 内容 |
| --- | --- | --- |
| `.github/workflows/ci.yml` | `main` への push / Pull Request / 手動実行 / Release からの呼び出し | `lint` ジョブ（`sh -n`・ShellCheck・`py_compile`）と `qemu-boot-test` ジョブ（イメージ構築 → QEMU 起動テスト → Artifact 保存） |
| `.github/workflows/release.yml` | `v*` タグの push | CI（`ci.yml`）を実行して成功したら、配布用イメージをビルドして GitHub Release を作成 |

### `qemu-boot-test` ジョブの中身

- `ubuntu-latest` ランナーで `/dev/kvm` が使えれば KVM、無ければ TCG（ソフトウェアエミュレーション）に自動フォールバックします。
- `vm/build-image.sh` で Alpine 3.25.1 + `setup-pomeranian.sh -c -l` の起動可能な ext4 ディスクイメージを構築します。
- `vm/vm-test.py` で QEMU を起動し、QMP で `Ctrl+Space` → `nihongo` → `Space` → `Return` → `no` → `Space` → `Return` → `Ctrl+Space` → `pomera` を送信します。
- 次のすべてが満たされたときだけ終了コード 0 になります。
  - ACPI 電源ボタンでゲストが poweroff し、QEMU が exit 0 で終了すること
  - スクリーンショットの PPM ピクセル比較 5 項目（`en`→`AG` の変化、「にほんご」→「日本語」の候補表示、確定、本文への入力、`pomera` の追記）
- 成否にかかわらず `01-booted.png` 〜 `06-after-english.png`、`serial.log`、`qmp-transcript.log`、`build-image.log` を Artifact `qemu-boot-artifacts` として保存します（14 日保持）。

### リリースの切り方

```sh
git tag v0.1.0
git push origin v0.1.0
```

Release ワークフローが成功すると、GitHub Releases に次のファイルが添付されます。

- `pomeranian-os-v0.1.0-x86_64.img.zst` — 起動可能な ext4 ディスクイメージ（zstd 圧縮）
- `pomeranian-os-v0.1.0-x86_64-vmlinuz-virt.gz` / `pomeranian-os-v0.1.0-x86_64-initramfs-virt.gz` — カーネルと initramfs
- `pomeranian-os-run-vm.sh` — これらを QEMU で対話的に起動するヘルパー（`vm/run-vm.sh`）
- `README.md`、`SHA256SUMS`

リリース版の起動:

```sh
# ダウンロードした 3 つのファイルと pomeranian-os-run-vm.sh を同じディレクトリに置いて
chmod +x pomeranian-os-run-vm.sh
./pomeranian-os-run-vm.sh .
# 初回は ~/.cache/pomeranian-os/ にディスクイメージを展開して QEMU を起動する
# (KVM が使えなければ自動で TCG になる。追加の QEMU オプションはスクリプトの後ろに渡す)
```

## ファイル構成

```
pomeranian-os/
├── README.md
├── setup-pomeranian.sh      メインのセットアップスクリプト（Alpine 3.25 上で root 実行）
├── install-leafpad.sh       Leafpad 0.8.18.1 のソースビルド（setup-pomeranian.sh -l から呼ばれる）
├── .github/workflows/
│   ├── ci.yml               lint + QEMU 起動テスト
│   └── release.yml          タグ push でテスト → 配布物をビルド → GitHub Release
├── vm/
│   ├── README.md            QEMU 検証の手順
│   ├── build-image.sh       特権付き alpine:3.25 コンテナで起動可能な ext4 イメージを作る
│   ├── build-in-chroot.sh   イメージ内 (chroot) で alpine-base / linux-virt / 本キットを適用
│   ├── vm-test.py           QEMU (KVM/TCG) を QMP で操作し、スクリーンショットとキー入力で検証
│   └── run-vm.sh            リリース版イメージを QEMU で対話起動するヘルパー
└── docs/screenshots/        Xvfb および QEMU 上での動作確認スクリーンショット
```

大きなファイル（`disk.raw`、`vmlinuz-virt`、`initramfs-virt`、テスト結果の `artifacts/`）は `~/VMs/pomeranian-os/` にあります。

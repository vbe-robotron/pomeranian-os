#!/bin/sh
# Pomeranian OS setup script
# Target: Alpine Linux 3.25 (x86_64), sys-mode install, run as root.
#
# 元の手順書からの主な修正点:
#  - Alpine 公式リポジトリには lxde-base / lxpanel / lxde-common / leafpad が無い
#    → Openbox + tint2 + PCManFM (LXDE のうち公式にあるもの) + Mousepad で構成
#  - fcitx5-gtk 単体では IM モジュールが入らない (fcitx5-gtk3 が必要)
#  - Alpine の fcitx5-gtk は GTK2 モジュールを無効にしてビルドされているため、
#    Leafpad (GTK2) は XIM 経由で fcitx5 につなぐ
#  - fcitx5-mozc は Alpine 3.25 の公式リポジトリに無いため、edge/testing のビルド済み APK を
#    SHA-256 固定で導入する (同じ APK を GitHub Release v0.2.0 にも添付)
#  - 外部 SD カードは pomera-sd デーモン (OpenRC サービス) が /media/sd に自動マウントする
set -eu

WRITER_USER="${WRITER_USER:-writer}"
WRITER_PASSWORD="${WRITER_PASSWORD:-pomera}"
TIMEZONE="${TIMEZONE:-Asia/Tokyo}"
WITH_LEAFPAD=0
CONTAINER_TEST=0
SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)

# fcitx5-mozc (Alpine edge/testing, x86_64)。依存する fcitx5 / Qt6 は Alpine 3.25 のものが使える。
MOZC_APK_VER="3.35.6354.102.20261214-r0"
MOZC_APK_FILE="fcitx5-mozc-${MOZC_APK_VER}.apk"
MOZC_APK_SHA256="05849b06fc77441fde8d6fead924a9b8a6fac3022fa9c8f234914bea38f2236f"
MOZC_APK_URL="${POMERANIAN_MOZC_APK_URL:-https://github.com/vbe-robotron/pomeranian-os/releases/download/v0.2.0/${MOZC_APK_FILE}}"
MOZC_APK_FALLBACK_URL="${POMERANIAN_MOZC_APK_FALLBACK_URL:-https://dl-cdn.alpinelinux.org/alpine/edge/testing/x86_64/${MOZC_APK_FILE}}"

usage() {
	cat <<'EOF'
usage: setup-pomeranian.sh [-u USER] [-p PASSWORD] [-t TIMEZONE] [-l] [-c]

  -u USER       執筆用ユーザー名 (既定: writer)
  -p PASSWORD   そのユーザーのパスワード (既定: pomera。自動ログインするので通常は入力しない)
  -t TIMEZONE   タイムゾーン (既定: Asia/Tokyo)
  -l            Leafpad 0.8.18.1 をソースからビルドして既定エディタにする
                (指定しない場合はリポジトリにある Mousepad を使う)
  -c            コンテナ検証用: setup-xorg-base とサービスの起動をスキップする
EOF
}

die() { echo "ERROR: $*" >&2; exit 1; }
log() { echo "==> $*"; }

fetch_file() {
	# fetch_file URL DEST
	if command -v curl >/dev/null 2>&1; then
		curl -fsSL --connect-timeout 20 --max-time 600 --retry 2 "$1" -o "$2"
	else
		wget -T 30 -q -O "$2" "$1"
	fi
}

install_mozc() {
	log "Fcitx5-Mozc をインストール (ビルド済み APK を SHA-256 検証して導入)"
	tmp=$(mktemp -d /tmp/pomera-mozc.XXXXXX)
	ok=0
	for url in "$MOZC_APK_URL" "$MOZC_APK_FALLBACK_URL"; do
		if fetch_file "$url" "$tmp/$MOZC_APK_FILE" 2>/dev/null \
			&& echo "$MOZC_APK_SHA256  $tmp/$MOZC_APK_FILE" | sha256sum -c - >/dev/null 2>&1; then
			ok=1
			break
		fi
		echo "WARNING: Mozc APK を取得できないかハッシュ不一致のため次の URL を試します: $url" >&2
		rm -f "$tmp/$MOZC_APK_FILE"
	done
	if [ "$ok" != 1 ]; then
		rm -rf "$tmp"
		die "fcitx5-mozc の APK を取得できませんでした ($MOZC_APK_URL / $MOZC_APK_FALLBACK_URL)"
	fi
	# Alpine 3.25 の鍵で署名されていない edge の APK なので --allow-untrusted を使う (上で SHA-256 を検証済み)
	apk add --allow-untrusted "$tmp/$MOZC_APK_FILE"
	rm -rf "$tmp"
}

while getopts "u:p:t:lch" opt; do
	case "$opt" in
		u) WRITER_USER=$OPTARG ;;
		p) WRITER_PASSWORD=$OPTARG ;;
		t) TIMEZONE=$OPTARG ;;
		l) WITH_LEAFPAD=1 ;;
		c) CONTAINER_TEST=1 ;;
		h) usage; exit 0 ;;
		*) usage >&2; exit 1 ;;
	esac
done

[ "$(id -u)" -eq 0 ] || die "root で実行してください (su - してから sh setup-pomeranian.sh)"
[ -f /etc/alpine-release ] || die "Alpine Linux 上で実行してください"
case "$(cat /etc/alpine-release)" in
	3.25.*) ;;
	*) echo "WARNING: このスクリプトは Alpine 3.25.x で検証しています (現在: $(cat /etc/alpine-release))" >&2 ;;
esac
echo "$WRITER_USER" | grep -qE '^[a-z_][a-z0-9_-]*$' || die "不正なユーザー名: $WRITER_USER"
[ "$WRITER_USER" != root ] || die "root 以外のユーザー名を指定してください"

# ---------------------------------------------------------------- packages
log "パッケージをインストール"
apk update
if [ "$CONTAINER_TEST" = 1 ]; then
	# setup-xorg-base は udev サービスを起動しようとするので、コンテナでは同じパッケージを直接入れる
	apk add openrc xorg-server xf86-input-libinput xinit eudev mesa-dri-gallium \
		udev-init-scripts udev-init-scripts-openrc
else
	# xorg-server xf86-input-libinput xinit eudev mesa-dri-gallium を入れて community を有効化し、
	# udev をセットアップする (Alpine 公式のスクリプト)
	setup-xorg-base
fi
apk add \
	openbox tint2 pcmanfm mousepad xsetroot \
	font-ipaex font-dejavu \
	fcitx5 fcitx5-anthy fcitx5-gtk3 \
	dbus-x11 agetty \
	acpid tzdata blkid \
	e2fsprogs syslinux sfdisk lsblk dialog doas
install_mozc

# ---------------------------------------------------------------- user
log "ユーザー $WRITER_USER を準備"
if ! id "$WRITER_USER" >/dev/null 2>&1; then
	adduser -D -s /bin/sh "$WRITER_USER"
fi
# Xorg を一般ユーザーで起動するには video と input が必須 (Alpine wiki の Openbox ページより)
for g in video input audio; do
	if grep -q "^$g:" /etc/group; then
		addgroup "$WRITER_USER" "$g" >/dev/null 2>&1 || true
	fi
done
echo "$WRITER_USER:$WRITER_PASSWORD" | chpasswd
HOME_DIR=$(awk -F: -v u="$WRITER_USER" '$1 == u { print $6 }' /etc/passwd)
[ -n "$HOME_DIR" ] && [ -d "$HOME_DIR" ] || die "$WRITER_USER のホームディレクトリが見つかりません"

# ---------------------------------------------------------------- timezone
if [ -f "/usr/share/zoneinfo/$TIMEZONE" ]; then
	cp "/usr/share/zoneinfo/$TIMEZONE" /etc/localtime
	echo "$TIMEZONE" > /etc/timezone
else
	echo "WARNING: タイムゾーン $TIMEZONE が見つかりません。UTC のままにします" >&2
fi

# ---------------------------------------------------------------- SD card automount
log "SD カード自動マウント (pomera-sd) をインストール"
mkdir -p /usr/local/sbin /media/sd
cp "$SCRIPT_DIR/files/pomera-sd-daemon" /usr/local/sbin/pomera-sd-daemon
chmod 755 /usr/local/sbin/pomera-sd-daemon
cp "$SCRIPT_DIR/files/pomera-sd.init" /etc/init.d/pomera-sd
chmod 755 /etc/init.d/pomera-sd
chown "$WRITER_USER:$WRITER_USER" /media/sd
chmod 775 /media/sd

# ---------------------------------------------------------------- installer / persistent home
log "インストーラーと永続データ用サービス (pomera-data) をインストール"
mkdir -p /usr/local/bin /usr/local/sbin
cp "$SCRIPT_DIR/files/pomeranian-install" /usr/local/sbin/pomeranian-install
chmod 755 /usr/local/sbin/pomeranian-install
# writer が doas 経由でインストーラーを起動できるようにする (ライブ ISO のインストールモードで使う)
cat > /usr/local/bin/pomeranian-install <<'EOF'
#!/bin/sh
if [ "$(id -u)" -eq 0 ]; then
	exec /usr/local/sbin/pomeranian-install "$@"
fi
exec doas /usr/local/sbin/pomeranian-install "$@"
EOF
chmod 755 /usr/local/bin/pomeranian-install
cat > /etc/doas.conf <<EOF
permit nopass $WRITER_USER as root cmd /usr/local/sbin/pomeranian-install
EOF
chmod 644 /etc/doas.conf
cp "$SCRIPT_DIR/files/pomera-data.init" /etc/init.d/pomera-data
chmod 755 /etc/init.d/pomera-data
# インストール済みシステム用 initramfs がルートパーティションを見つけるためのマーカー
printf 'pomeranian-root\n' > /.pomeranian-root
chmod 644 /.pomeranian-root

# ---------------------------------------------------------------- leafpad (optional)
if [ "$WITH_LEAFPAD" = 1 ]; then
	log "Leafpad をビルドしてインストール"
	sh "$SCRIPT_DIR/install-leafpad.sh"
fi

# ---------------------------------------------------------------- services
log "サービスを登録 (hostname / dbus / acpid / pomera-sd / pomera-data)"
# ホスト名を設定しておく (未設定の "(none)" だと startx 内の xauth が固まることがある)
printf 'pomeranian\n' > /etc/hostname
rc-update add hostname boot >/dev/null 2>&1 || true
rc-update add dbus default >/dev/null 2>&1 || true
rc-update add acpid default >/dev/null 2>&1 || true
rc-update add pomera-sd default >/dev/null 2>&1 || true
rc-update add pomera-data default >/dev/null 2>&1 || true
if [ "$CONTAINER_TEST" = 0 ]; then
	rc-service dbus start >/dev/null 2>&1 || true
	rc-service acpid start >/dev/null 2>&1 || true
	rc-service pomera-sd start >/dev/null 2>&1 || true
	rc-service pomera-data start >/dev/null 2>&1 || true
fi

# ---------------------------------------------------------------- tty1 autologin
log "tty1 の自動ログインを設定 (agetty)"
INITTAB_LINE="tty1::respawn:/sbin/agetty --autologin $WRITER_USER --noclear tty1 linux"
if grep -qF "$INITTAB_LINE" /etc/inittab; then
	:
elif grep -q '^tty1::respawn:/sbin/getty' /etc/inittab; then
	sed -i "s|^tty1::respawn:/sbin/getty.*|$INITTAB_LINE|" /etc/inittab
else
	echo "$INITTAB_LINE" >> /etc/inittab
fi
grep -qF "$INITTAB_LINE" /etc/inittab || die "/etc/inittab の更新に失敗しました"
# シリアルコンソール (ttyS0) にもログイン画面を出す (ヘッドレス機や検証用)
if ! grep -q '^ttyS0::respawn:' /etc/inittab; then
	echo 'ttyS0::respawn:/sbin/getty -L 115200 ttyS0 vt100' >> /etc/inittab
fi

# ---------------------------------------------------------------- user configs
log "$HOME_DIR に設定を書き込む"
mkdir -p "$HOME_DIR/.config/openbox" "$HOME_DIR/.config/fcitx5"

# X セッション: fcitx5 と openbox を同じ D-Bus セッションバス内で起動する
cat > "$HOME_DIR/.xinitrc" <<'EOF'
#!/bin/sh
# Pomeranian OS X session
# GTK3 (Mousepad など) / Qt / XIM のどれからでも fcitx5 を使えるようにする
export GTK_IM_MODULE=fcitx
export QT_IM_MODULE=fcitx
export XMODIFIERS=@im=fcitx

exec dbus-run-session -- sh -c '
	fcitx5 -d &
	# エディタを起動する前に fcitx5 の D-Bus 名が出るまで待つ (最大 20 秒)。
	# 低速なマシンで fcitx5 の準備ができる前に打ち始めてしまうのを防ぐ。
	i=0
	while [ "$i" -lt 100 ]; do
		if dbus-send --session --dest=org.freedesktop.DBus --type=method_call --print-reply \
			/org/freedesktop/DBus org.freedesktop.DBus.NameHasOwner \
			string:org.fcitx.Fcitx5 2>/dev/null | grep -q "boolean true"; then
			break
		fi
		sleep 0.2
		i=$((i + 1))
	done
	sleep 1
	exec openbox-session
'
EOF
chmod 755 "$HOME_DIR/.xinitrc"

# 自動ログイン後のシェルから startx を起動 (X が終了したらログアウトし、init が再起動する)
# ライブ ISO のインストールメニューで起動した場合は startx の代わりにインストーラーを起動する
cat > "$HOME_DIR/.profile" <<'EOF'
# Pomeranian OS: ライブ ISO のインストーラーモード (カーネルコマンドラインで指定)
CMDLINE=" $(cat /proc/cmdline 2>/dev/null || true) "
case "$CMDLINE" in
	*" pomeranian.mode=install-auto "*) exec /usr/local/bin/pomeranian-install --auto ;;
	*" pomeranian.mode=install "*) exec /usr/local/bin/pomeranian-install ;;
esac

# Pomeranian OS: tty1 に自動ログインしたら X を起動する
if [ -z "$DISPLAY" ] && [ "$(tty)" = "/dev/tty1" ]; then
	exec startx
fi
EOF

# fcitx5: Mozc (既定) と Anthy (予備) を登録したプロファイルを明示的に用意する
cat > "$HOME_DIR/.config/fcitx5/profile" <<'EOF'
[Groups/0]
Name=Default
Default Layout=us
DefaultIM=mozc

[Groups/0/Items/0]
Name=keyboard-us
Layout=

[Groups/0/Items/1]
Name=mozc
Layout=

[Groups/0/Items/2]
Name=anthy
Layout=

[GroupOrder]
0=Default
EOF

# fcitx5: 起動直後から Mozc を有効にしておく。QEMU のウィンドウなどで Ctrl+Space が
# ホスト側の IME に奪われる環境でも、ローマ字を打てばそのまま日本語変換できる。
# 半角英数に戻すときは Ctrl+Space / Ctrl+Alt+Space / 全角半角キーで切り替える。
cat > "$HOME_DIR/.config/fcitx5/config" <<'EOF'
[Behavior]
ActiveByDefault=True

[Hotkey/TriggerKeys]
0=Control+space
1=Zenkaku_Hankaku
2=Control+Alt+space
EOF

# SD カードをファイルダイアログのサイドバーに「SDカード」として表示し、ホームからも辿れるようにする
mkdir -p "$HOME_DIR/.config/gtk-3.0"
printf 'file:///media/sd SDカード\n' > "$HOME_DIR/.gtk-bookmarks"
printf 'file:///media/sd SDカード\n' > "$HOME_DIR/.config/gtk-3.0/bookmarks"
ln -sfn /media/sd "$HOME_DIR/SDカード"

# openbox の自動起動: 執筆に必要なものだけ
{
	echo '#!/bin/sh'
	echo '# Pomeranian OS: 執筆に必要なものだけ起動する'
	echo 'tint2 &'
	echo '# 目に優しい生成りの単色背景 (デスクトップアイコンは置かない)'
	echo 'xsetroot -solid "#f3ecdc" &'
	if [ "$WITH_LEAFPAD" = 1 ]; then
		echo '# Leafpad は GTK2。Alpine の fcitx5-gtk には GTK2 モジュールが無いので XIM 経由で接続する'
		echo 'GTK_IM_MODULE=xim leafpad &'
	else
		echo 'mousepad &'
	fi
} > "$HOME_DIR/.config/openbox/autostart"
chmod 755 "$HOME_DIR/.config/openbox/autostart"

# openbox: エディタのウィンドウを起動時から最大化する
# (Alpine 既定の rc.xml をコピーし、</applications> の直前にルールを挿入する)
if [ -f /etc/xdg/openbox/rc.xml ]; then
	awk '
		/<\/applications>/ {
			print "    <application class=\"Leafpad\" name=\"*\">"
			print "      <maximized>yes</maximized>"
			print "    </application>"
			print "    <application class=\"Org.xfce.mousepad\" name=\"*\">"
			print "      <maximized>yes</maximized>"
			print "    </application>"
		}
		{ print }
	' /etc/xdg/openbox/rc.xml > "$HOME_DIR/.config/openbox/rc.xml"
fi

chown -R "$WRITER_USER:$WRITER_USER" "$HOME_DIR"

# ---------------------------------------------------------------- done
EDITOR_NAME=mousepad
[ "$WITH_LEAFPAD" = 1 ] && EDITOR_NAME="leafpad (XIM 経由)"
cat <<EOF

完了しました。再起動すると tty1 に $WRITER_USER で自動ログインし、
Xorg + Openbox + tint2 + $EDITOR_NAME が起動します。
(PCManFM はインストール済みですが自動起動しません。必要なときだけ起動してください)

  - 日本語入力: Ctrl+Space で Mozc の ON/OFF (Space で変換、Return で確定。Anthy も予備として登録済み)
  - SD カード: 挿すと /media/sd に自動マウント。エディタの保存ダイアログの「SDカード」または ~/SDカード から保存
  - 緊急時のコンソール: Ctrl+Alt+F2 (tty2 以降は通常のログイン画面のまま)
  - 入力方式を GUI で設定したい場合: apk add fcitx5-configtool
  - 再起動: reboot
EOF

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
set -eu

WRITER_USER="${WRITER_USER:-writer}"
WRITER_PASSWORD="${WRITER_PASSWORD:-pomera}"
TIMEZONE="${TIMEZONE:-Asia/Tokyo}"
WITH_LEAFPAD=0
CONTAINER_TEST=0
SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)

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
	acpid tzdata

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

# ---------------------------------------------------------------- leafpad (optional)
if [ "$WITH_LEAFPAD" = 1 ]; then
	log "Leafpad をビルドしてインストール"
	sh "$SCRIPT_DIR/install-leafpad.sh"
fi

# ---------------------------------------------------------------- services
log "サービスを登録 (dbus / acpid)"
rc-update add dbus default >/dev/null 2>&1 || true
rc-update add acpid default >/dev/null 2>&1 || true
if [ "$CONTAINER_TEST" = 0 ]; then
	rc-service dbus start >/dev/null 2>&1 || true
	rc-service acpid start >/dev/null 2>&1 || true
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
cat > "$HOME_DIR/.profile" <<'EOF'
# Pomeranian OS: tty1 に自動ログインしたら X を起動する
if [ -z "$DISPLAY" ] && [ "$(tty)" = "/dev/tty1" ]; then
	exec startx
fi
EOF

# fcitx5: Anthy を登録したプロファイルを明示的に用意する
cat > "$HOME_DIR/.config/fcitx5/profile" <<'EOF'
[Groups/0]
Name=Default
Default Layout=us
DefaultIM=anthy

[Groups/0/Items/0]
Name=keyboard-us
Layout=

[Groups/0/Items/1]
Name=anthy
Layout=

[GroupOrder]
0=Default
EOF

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

  - 日本語入力: Ctrl+Space で Anthy の ON/OFF
  - 緊急時のコンソール: Ctrl+Alt+F2 (tty2 以降は通常のログイン画面のまま)
  - 入力方式を GUI で設定したい場合: apk add fcitx5-configtool  (Qt6 を引き込むため大きい)
  - 再起動: reboot
EOF

#!/bin/sh
# Leafpad 0.8.18.1 を Alpine Linux 3.25 上でソースからビルドし、/usr にインストールする。
# Leafpad は Alpine 3.14 を最後に公式リポジトリから消えているため、旧 APKBUILD と同じ手順でビルドする。
set -eu

VERSION=0.8.18.1
TARBALL="leafpad-${VERSION}.tar.gz"
URL="https://download.savannah.gnu.org/releases/leafpad/${TARBALL}"
SHA512="1caad712967f634f585ab32e406534b5ce2c5621008c1eb5b2b48f17ca0f48cd834ea2ea1c67eda4053fa84e8727ff0e708e99d3b5dad838dcf0701389788257"

log() { echo "==> $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "root で実行してください"

if [ -x /usr/bin/leafpad ] && [ "${FORCE:-0}" != 1 ]; then
	log "Leafpad は既に /usr/bin/leafpad にあります (再ビルドするなら FORCE=1)"
	exit 0
fi

# gtk+2.0 は実行時に必要なので明示的に world へ入れておく
# (これをしないと、下のビルド依存削除で gtk+2.0 も一緒に消えて leafpad が起動しなくなる)
log "GTK2 ランタイムをインストール"
apk add gtk+2.0
log "ビルド依存を一時インストール (build-base gtk+2.0-dev intltool)"
apk add --virtual .leafpad-build-deps build-base gtk+2.0-dev intltool

TMPDIR=$(mktemp -d /tmp/leafpad-build.XXXXXX)
cleanup() {
	rm -rf "$TMPDIR"
	apk del .leafpad-build-deps >/dev/null 2>&1 || true
}
trap cleanup EXIT INT TERM

log "ソースを取得: $URL"
downloaded=0
for attempt in 1 2 3; do
	if command -v curl >/dev/null 2>&1; then
		curl -fsSL --connect-timeout 20 --max-time 300 --retry 2 "$URL" -o "$TMPDIR/$TARBALL" && downloaded=1 && break
	else
		wget -T 30 -q -O "$TMPDIR/$TARBALL" "$URL" && downloaded=1 && break
	fi
	echo "ダウンロードに失敗しました。再試行します ($attempt/3)" >&2
	sleep 2
done
[ "$downloaded" = 1 ] || die "Leafpad のソースを取得できませんでした: $URL"
echo "$SHA512  $TMPDIR/$TARBALL" | sha512sum -c - >/dev/null || die "sha512 が一致しません"

tar -xzf "$TMPDIR/$TARBALL" -C "$TMPDIR"
cd "$TMPDIR/leafpad-$VERSION"
log "configure"
./configure --prefix=/usr --enable-chooser >"$TMPDIR/build.log" 2>&1 || { tail -30 "$TMPDIR/build.log" >&2; die "configure に失敗しました"; }
log "make (非推奨警告が大量に出るためログは隠しています)"
make -j"$(nproc 2>/dev/null || echo 2)" >>"$TMPDIR/build.log" 2>&1 || { tail -40 "$TMPDIR/build.log" >&2; die "make に失敗しました"; }
chmod +x ./install-sh   # 配布 tarball の install-sh に実行ビットが付いていないため
make install >>"$TMPDIR/build.log" 2>&1 || { tail -30 "$TMPDIR/build.log" >&2; die "make install に失敗しました"; }

log "Leafpad を /usr/bin/leafpad にインストールしました"

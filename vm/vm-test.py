#!/usr/bin/env python3
"""ポメラニアンOS イメージを QEMU (KVM) で起動し、自動ログイン〜Xorg〜Leafpad〜Mozc 入力〜SD カード保存までを検証する。

使い方:
    python3 vm/vm-test.py [--workdir ~/VMs/pomeranian-os] [--accel kvm|tcg] [--vga std|virtio]
起動待ちは固定時間ではなく、最大化された Leafpad の画面を PPM で検出するまでポーリングする。
KVM が無い環境では --accel tcg --ready-timeout 900 --key-delay 0.8 --settle 3 のように指定する。
結果 (workdir/artifacts/ 以下):
    01-booted.png, 02-mozc-preedit.png, 03-mozc-converting.png, 04-mozc-second.png,
    05-after-japanese.png, 06-after-english.png, 07-save-dialog.png, 08-save-path.png,
    09-after-save.png, serial.log, qmp-transcript.log, test-disk.raw, test-sd.img
終了コード: 0 = 全チェック成功 (ACPI 電源 OFF + 画面のピクセル比較 5 項目 +
             SD カードの自動マウント + Leafpad からの /media/sd/note.txt 保存)
"""
import argparse
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import time

DEFAULT_WORKDIR = os.environ.get("POMERA_VM_WORKDIR", os.path.expanduser("~/VMs/pomeranian-os"))


class QMP:
    def __init__(self, path, art, timeout=15):
        self.art = art
        self.log = []
        deadline = time.time() + timeout
        self.sock = None
        while time.time() < deadline:
            if os.path.exists(path):
                try:
                    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                    s.connect(path)
                    self.sock = s
                    break
                except (FileNotFoundError, ConnectionRefusedError):
                    pass
            time.sleep(0.1)
        if self.sock is None:
            raise RuntimeError("QMP socket に接続できません: " + path)
        self.f = self.sock.makefile("rwb")
        greeting = json.loads(self.f.readline())
        self._record("recv", greeting)
        self.cmd("qmp_capabilities")

    def _record(self, direction, obj):
        self.log.append((direction, obj))

    def cmd(self, name, args=None):
        msg = {"execute": name}
        if args:
            msg["arguments"] = args
        self.f.write((json.dumps(msg) + "\n").encode())
        self.f.flush()
        self._record("send", msg)
        while True:
            line = self.f.readline()
            if not line:
                raise EOFError("QMP 接続が閉じられました")
            obj = json.loads(line)
            if "return" in obj or "error" in obj:
                self._record("recv", obj)
                return obj
            self._record("recv(event)", obj)

    def hmp(self, command_line):
        r = self.cmd("human-monitor-command", {"command-line": command_line})
        if "error" in r:
            raise RuntimeError("HMP error: %r" % r)
        out = r.get("return", "")
        # HMP はコマンド失敗時も QMP の error ではなく文字列で返すことがある
        if isinstance(out, str) and out.startswith("invalid"):
            raise RuntimeError("HMP %r failed: %r" % (command_line, out))
        return out

    def shot(self, name):
        path = os.path.join(self.art, name)
        if os.path.exists(path):
            os.remove(path)
        r = self.cmd("screendump", {"filename": path, "format": "png"})
        if "error" in r:
            raise RuntimeError("screendump failed: %r" % r)
        print("  screenshot: %s" % name)
        return path

    def close(self):
        try:
            self.f.close()
        except Exception:
            pass
        try:
            self.sock.close()
        except Exception:
            pass


def type_text(q, text, delay):
    # HMP sendkey のキー名: 空白は "spc"、Enter は "ret"、/ は "slash" など
    names = {" ": "spc", "\n": "ret", ".": "dot", "-": "minus", "/": "slash", "_": "shift-minus"}
    for ch in text:
        q.hmp("sendkey " + names.get(ch, ch))
        time.sleep(delay)


def read_ppm(path):
    """PPM (P6) を読み、(幅, 高さ, RGB バイト列) を返す。"""
    with open(path, "rb") as f:
        data = f.read()
    m = re.match(rb"P6\s+(\d+)\s+(\d+)\s+255\s", data)
    if not m:
        raise RuntimeError("予期しない PPM ヘッダ: " + path)
    w, h = int(m.group(1)), int(m.group(2))
    pixels = data[m.end():]
    if len(pixels) < w * h * 3:
        raise RuntimeError("PPM のピクセルデータが不足: " + path)
    return w, h, pixels


def grab_ppm(q, name):
    """スクリーンショットを PPM で取得し、(幅, 高さ, RGB バイト列) を返す。外部ライブラリ不要の自動検証用。"""
    path = os.path.join(q.art, name)
    if os.path.exists(path):
        os.remove(path)
    r = q.cmd("screendump", {"filename": path, "format": "ppm"})
    if "error" in r:
        raise RuntimeError("screendump(ppm) failed: %r" % r)
    return read_ppm(path)


def desktop_ready(img):
    """最大化された Leafpad の白い本文領域が画面中央に広がっているか (起動完了の判定)。"""
    w, h, px = img
    x0, x1 = int(w * 0.30), int(w * 0.70)
    y0, y1 = int(h * 0.25), int(h * 0.60)
    stride = w * 3
    total = 0
    white = 0
    for y in range(y0, y1, 4):
        row = y * stride
        for x in range(x0, x1, 4):
            i = row + x * 3
            if px[i] >= 248 and px[i + 1] >= 248 and px[i + 2] >= 248:
                white += 1
            total += 1
    return total > 0 and white >= total * 0.97


def wait_for_desktop(q, art, timeout):
    """スクリーンショットをポーリングし、Leafpad が最大化表示されるまで待つ。"""
    probe = os.path.join(art, "probe.ppm")
    start = time.time()
    deadline = start + timeout
    while time.time() < deadline:
        r = q.cmd("screendump", {"filename": probe, "format": "ppm"})
        if "error" in r:
            raise RuntimeError("screendump(ppm) failed: %r" % r)
        if desktop_ready(read_ppm(probe)):
            if os.path.exists(probe):
                os.remove(probe)
            print("   デスクトップ表示を確認 (%.1f 秒)" % (time.time() - start))
            return True
        time.sleep(1.0)
    if os.path.exists(probe):
        os.remove(probe)
    raise TimeoutError("デスクトップが %.0f 秒以内に表示されませんでした" % timeout)


def region_changed(a, b, box, threshold=40):
    """2 枚の画像の box=(x0,y0,x1,y1) 内で、閾値以上の色差があるピクセル数を返す。解像度が違う場合は None。"""
    wa, ha, pa = a
    wb, hb, pb = b
    if (wa, ha) != (wb, hb):
        return None
    stride = wa * 3
    x0, y0, x1, y1 = box
    x0, y0 = max(0, int(x0)), max(0, int(y0))
    x1, y1 = min(wa, int(x1)), min(ha, int(y1))
    changed = 0
    for y in range(y0, y1):
        ra = pa[y * stride + x0 * 3:y * stride + x1 * 3]
        rb = pb[y * stride + x0 * 3:y * stride + x1 * 3]
        for i in range(0, len(ra), 3):
            if abs(ra[i] - rb[i]) + abs(ra[i + 1] - rb[i + 1]) + abs(ra[i + 2] - rb[i + 2]) > threshold:
                changed += 1
    return changed


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--workdir", default=DEFAULT_WORKDIR, help="disk.raw / vmlinuz / initramfs / sd-test.img があるディレクトリ")
    ap.add_argument("--vga", default="std", help="QEMU の -vga (std または virtio)")
    ap.add_argument("--accel", choices=["kvm", "tcg"], default="kvm", help="KVM が使えない環境では tcg を指定")
    ap.add_argument("--ready-timeout", type=float, default=75.0, help="Leafpad が表示されるまでの最大待ち秒数")
    ap.add_argument("--key-delay", type=float, default=0.25, help="sendkey の間隔秒数")
    ap.add_argument("--settle", type=float, default=1.0, help="キー送信後の待ち秒数の倍率 (TCG では 2〜3 を推奨)")
    args = ap.parse_args()

    def pause(seconds):
        time.sleep(seconds * args.settle)

    work = os.path.abspath(os.path.expanduser(args.workdir))
    art = os.path.join(work, "artifacts")
    os.makedirs(art, exist_ok=True)
    test_disk = os.path.join(art, "test-disk.raw")
    test_sd = os.path.join(art, "test-sd.img")
    serial = os.path.join(art, "serial.log")
    qmp_sock = os.path.join(art, "qmp.sock")
    qemu_log = os.path.join(art, "qemu.log")

    print("==> テスト用ディスクと SD カードイメージをコピー")
    for src, dst in ((os.path.join(work, "disk.raw"), test_disk), (os.path.join(work, "sd-test.img"), test_sd)):
        if os.path.exists(dst):
            os.remove(dst)
        subprocess.run(["cp", "--sparse=always", src, dst], check=True)
    for p in (serial, qmp_sock):
        if os.path.exists(p):
            os.remove(p)

    if args.accel == "kvm":
        accel = ["-enable-kvm", "-cpu", "host"]
    else:
        accel = ["-accel", "tcg,thread=multi", "-cpu", "max"]
    cmd = [
        "qemu-system-x86_64",
        *accel, "-machine", "pc", "-smp", "2", "-m", "2048",
        "-kernel", os.path.join(work, "vmlinuz"),
        "-initrd", os.path.join(work, "initramfs"),
        "-append", "root=/dev/vda rw rootfstype=ext4 rootwait console=ttyS0,115200",
        "-drive", "file=%s,if=virtio,format=raw" % test_disk,
        # テスト用 SD カード (sdhci-pci + sd-card で /dev/mmcblk0 として見える)
        "-device", "sdhci-pci,id=sdhci0",
        "-drive", "if=none,id=sddrv,file=%s,format=raw" % test_sd,
        "-device", "sd-card,drive=sddrv,bus=sd-bus",
        "-vga", args.vga,
        "-display", "none",
        "-serial", "file:%s" % serial,
        "-qmp", "unix:%s,server=on,wait=off" % qmp_sock,
        "-name", "pomeranian-os-test",
        "-no-reboot",
    ]
    print("==> QEMU 起動")
    qlog = open(qemu_log, "wb")
    proc = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=qlog, stderr=subprocess.STDOUT)
    q = None
    ok = True
    verify_ok = False
    ppm = {}
    try:
        q = QMP(qmp_sock, art)
        print("==> ブート + 自動ログイン + Xorg 起動を待機 (最大 %s 秒)" % args.ready_timeout)
        wait_for_desktop(q, art, args.ready_timeout)
        time.sleep(1.5)
        q.shot("01-booted.png")
        ppm["01"] = grab_ppm(q, "verify-01.ppm")

        # ActiveByDefault=True なので、起動直後から Mozc が有効 (トリガーキー不要)
        print("==> そのまま 'nihongo' と入力 (Mozc が既定で有効)")
        type_text(q, "nihongo", args.key_delay)
        pause(1.0)
        q.shot("02-mozc-preedit.png")
        ppm["02"] = grab_ppm(q, "verify-02.ppm")

        print("==> Space で変換")
        q.hmp("sendkey spc")
        pause(1.0)
        q.shot("03-mozc-converting.png")
        ppm["03"] = grab_ppm(q, "verify-03.ppm")

        print("==> Return で確定 → 'no' → Space → Return")
        q.hmp("sendkey ret")
        pause(0.6)
        type_text(q, "no", args.key_delay)
        pause(0.6)
        q.hmp("sendkey spc")
        pause(1.0)
        q.shot("04-mozc-second.png")
        q.hmp("sendkey ret")
        pause(0.6)
        q.shot("05-after-japanese.png")
        ppm["05"] = grab_ppm(q, "verify-05.ppm")

        print("==> Ctrl+Alt+Space で英数に戻して 'pomera' と入力")
        q.hmp("sendkey ctrl-alt-spc")
        pause(1.0)
        type_text(q, "pomera", args.key_delay)
        pause(1.0)
        q.shot("06-after-english.png")
        ppm["06"] = grab_ppm(q, "verify-06.ppm")

        print("==> スクリーンショットの自動検証 (PPM のピクセル比較)")
        w, h, _ = ppm["01"]
        tray_box = (int(w * 0.86), int(h * 0.965), int(w * 0.915), h)   # IME インジケータ (Mozc の「あ」→ en)。時計は含めない
        text_box = (0, int(h * 0.05), int(w * 0.4), int(h * 0.12))      # エディタ上部の本文領域
        checks = [
            ("IME 切替 (Ctrl+Alt+Space) で Mozc (あ) → en に変化 (01 vs 06)", "01", "06", tray_box),
            ("ローマ字入力で未確定文字列が表示された (01 vs 02)", "01", "02", text_box),
            ("未確定文字列 → 変換候補で表示が変化 (02 vs 03)", "02", "03", text_box),
            ("変換候補 → 確定で表示が変化 (03 vs 05)", "03", "05", text_box),
            ("英数に戻して pomera が追記された (05 vs 06)", "05", "06", text_box),
        ]
        verify_ok = True
        for label, a, b, box in checks:
            changed = region_changed(ppm[a], ppm[b], box)
            passed = (changed is None) or (changed >= 5)
            if not passed:
                verify_ok = False
            print("  [%s] %s (changed_pixels=%s, region=%s)" % ("OK" if passed else "NG", label, changed, box))
        if not verify_ok:
            ok = False
            print("!! 画面検証に失敗しました。artifacts/verify-*.ppm を確認してください")

        print("==> Ctrl+S で保存ダイアログを開き、SD カード (/media/sd/note.txt) に保存")
        q.hmp("sendkey ctrl-s")
        pause(1.5)
        q.shot("07-save-dialog.png")
        # 新しいダイアログの入力欄は ActiveByDefault で Mozc が有効なので、半角パスを打つ前に英数へ切り替える
        q.hmp("sendkey ctrl-alt-spc")
        pause(0.8)
        q.hmp("sendkey ctrl-l")
        pause(0.8)
        type_text(q, "/media/sd/note.txt", args.key_delay)
        pause(0.6)
        q.shot("08-save-path.png")
        q.hmp("sendkey ret")
        pause(1.5)
        q.shot("09-after-save.png")

        print("==> ACPI 電源ボタン (system_powerdown) でシャットダウン")
        r = q.cmd("system_powerdown")
        print("   system_powerdown ->", r)
        try:
            rc = proc.wait(timeout=25)
            print("==> QEMU が終了しました (exit=%s)" % rc)
        except subprocess.TimeoutExpired:
            print("!! 25 秒以内に終了しないため monitor quit を送ります")
            ok = False
            try:
                q.cmd("quit")
            except Exception:
                pass
            proc.wait(timeout=10)
    except Exception as e:
        ok = False
        print("!! テスト中に例外:", repr(e))
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=10)
            except subprocess.TimeoutExpired:
                proc.kill()
    finally:
        if q is not None:
            with open(os.path.join(art, "qmp-transcript.log"), "w") as f:
                for direction, obj in q.log:
                    f.write("%s %s\n" % (direction, json.dumps(obj, ensure_ascii=False)))
            q.close()
        qlog.close()

    if verify_ok:
        for key in ("01", "02", "03", "05", "06"):
            p = os.path.join(art, "verify-%s.ppm" % key)
            if os.path.exists(p):
                os.remove(p)

    if ok and os.path.exists(test_sd) and os.path.exists(test_disk):
        print("==> SD カード自動マウントと保存の検証 (終了後のディスクイメージを debugfs で確認)")
        sd_ok = False
        if shutil.which("debugfs"):
            r = subprocess.run(["debugfs", "-R", "cat /note.txt", test_sd], capture_output=True)
            saved = r.stdout.decode("utf-8", "replace").strip()
            expect = "日本語のpomera"
            sd_ok = (saved == expect)
            print("  [%s] SD カードの /note.txt = %r (期待値 %r)" % ("OK" if sd_ok else "NG", saved, expect))
            r2 = subprocess.run(["debugfs", "-R", "cat /var/log/pomera-sd.log", test_disk], capture_output=True)
            logtxt = r2.stdout.decode("utf-8", "replace")
            mounted = "mounted /dev/mmcblk" in logtxt
            print("  [%s] pomera-sd が SD カードを /media/sd に自動マウント" % ("OK" if mounted else "NG"))
            for line in logtxt.splitlines()[-6:]:
                print("   | " + line)
            if not (sd_ok and mounted):
                ok = False
        else:
            print("  [NG] debugfs が見つからないため SD カードを検証できません")
            ok = False

    print("==> serial.log の末尾:")
    if os.path.exists(serial):
        with open(serial, "rb") as f:
            data = f.read().decode("utf-8", "replace").replace("\r", "")
        for line in data.splitlines()[-12:]:
            print("   | " + line)
    print("RESULT:", "OK" if ok else "FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())

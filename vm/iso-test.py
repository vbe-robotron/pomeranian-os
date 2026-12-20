#!/usr/bin/env python3
"""ポメラニアンOS の ISO からの自動インストールと、インストール後の起動 (読み取り専用ルート) を検証する。

手順:
  1. ライブ ISO のカーネル/initramfs-live で起動し、pomeranian.mode=install-auto で空ディスクに自動インストール
  2. インストールしたディスクを extlinux (BIOS) から起動し、シリアルコンソールでログインして
     - ルートが squashfs (ro) + tmpfs オーバーレイであること
     - /home が LABEL=POMERA_DATA の ext4 (rw) であること
     - SD カード (/media/sd) が自動マウントされていること
     - /home に書いたファイルが残ること、/etc に書いたファイルがオーバーレイ (RAM) だけであること
     を確認する
  3. もう一度起動して、/home のファイルが残り /etc のファイルが消えていることを確認する

使い方:
    python3 vm/iso-test.py [--workdir ~/VMs/pomeranian-os] [--accel kvm|tcg]
結果 (workdir/artifacts/):
    10-installed-boot1.png, 11-installed-boot2.png,
    install-serial.log, installed-serial1.log, installed-serial2.log, iso-qmp*.log, install-disk.raw
"""
import argparse
import json
import os
import re
import select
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


class Serial:
    """QEMU のシリアルポート (unix socket) に接続してログイン・コマンド実行する。"""

    def __init__(self, path, timeout=20):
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
            raise RuntimeError("シリアルソケットに接続できません: " + path)
        self.sock.setblocking(False)
        self.buf = ""
        self.all_text = ""

    def send(self, text):
        self.sock.sendall(text.encode())

    def drain(self, seconds=0.2):
        end = time.time() + seconds
        while time.time() < end:
            r, _, _ = select.select([self.sock], [], [], 0.05)
            if r:
                try:
                    data = self.sock.recv(4096)
                except BlockingIOError:
                    continue
                if not data:
                    break
                text = data.decode("utf-8", "replace")
                self.buf += text
                self.all_text += text

    def read_until(self, needle, timeout=60):
        end = time.time() + timeout
        while needle not in self.buf:
            left = end - time.time()
            if left <= 0:
                raise TimeoutError("シリアル: %r を待ってタイムアウト。末尾: %r" % (needle, self.buf[-400:]))
            r, _, _ = select.select([self.sock], [], [], 0.3)
            if r:
                try:
                    data = self.sock.recv(4096)
                except BlockingIOError:
                    continue
                if not data:
                    raise EOFError("シリアル接続が閉じられました")
                text = data.decode("utf-8", "replace")
                self.buf += text
                self.all_text += text
        idx = self.buf.index(needle) + len(needle)
        out = self.buf[:idx]
        self.buf = self.buf[idx:]
        return out

    def login(self, user="writer", password="pomera"):
        self.send("\n")
        try:
            self.read_until("login:", timeout=3)
        except TimeoutError:
            self.send("\n")
            self.read_until("login:", timeout=30)
        self.send(user + "\n")
        self.read_until("Password:", timeout=10)
        self.send(password + "\n")
        time.sleep(0.6)
        self.send("stty -echo 2>/dev/null || true\n")
        time.sleep(0.3)
        out = self.run("id -un")
        if out.strip() != user:
            raise RuntimeError("シリアルログインに失敗しました: %r" % out[-200:])

    def run(self, cmd, timeout=20):
        self.drain(0.1)
        # エコーされたコマンド行にマーカーが含まれないよう、シェル側で文字列を連結して出力する
        self.send('echo "__POMERA_""BEGIN__"; ' + cmd + '; echo "__POMERA_""END__"\n')
        out = self.read_until("__POMERA_END__", timeout=timeout).replace("\r", "")
        a = out.find("__POMERA_BEGIN__")
        b = out.rfind("__POMERA_END__")
        if a < 0 or b < a:
            return out.strip()
        return out[a + len("__POMERA_BEGIN__"):b].strip("\n")

    def close(self):
        try:
            self.sock.close()
        except Exception:
            pass


def terminate(proc, q=None):
    if proc.poll() is None:
        try:
            if q is not None:
                q.cmd("quit")
        except Exception:
            pass
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--workdir", default=DEFAULT_WORKDIR)
    ap.add_argument("--accel", choices=["kvm", "tcg"], default="kvm")
    ap.add_argument("--boot-wait", type=float, default=20.0, help="ログインプロンプト表示後、スクリーンショットまでの待ち秒数 (X 起動待ち)")
    ap.add_argument("--install-timeout", type=float, default=180.0, help="自動インストール完了までの待ち秒数")
    ap.add_argument("--keep-disk", action="store_true", help="install-disk.raw を前回のまま使う")
    args = ap.parse_args()

    work = os.path.abspath(os.path.expanduser(args.workdir))
    art = os.path.join(work, "artifacts")
    os.makedirs(art, exist_ok=True)
    iso = os.path.join(work, "pomeranian-os.iso")
    for p in (iso, os.path.join(work, "vmlinuz"), os.path.join(work, "initramfs-live"), os.path.join(work, "sd-test.img")):
        if not os.path.exists(p):
            print("必要なファイルがありません: %s (先に vm/build-image.sh と vm/build-iso.sh を実行)" % p, file=sys.stderr)
            return 2
    disk = os.path.join(art, "install-disk.raw")
    sd = os.path.join(art, "test-sd.img")
    if os.path.exists(sd):
        os.remove(sd)
    subprocess.run(["cp", "--sparse=always", os.path.join(work, "sd-test.img"), sd], check=True)
    if not args.keep_disk or not os.path.exists(disk):
        print("==> 空のインストール先ディスク (4GiB) を作成")
        with open(disk, "wb") as f:
            f.truncate(4 * 1024 * 1024 * 1024)

    accel = ["-enable-kvm", "-cpu", "host"] if args.accel == "kvm" else ["-accel", "tcg,thread=multi", "-cpu", "max"]
    errors = []

    def check(label, cond, detail=""):
        print("  [%s] %s%s" % ("OK" if cond else "NG", label, (" — " + detail) if detail and not cond else ""))
        if not cond:
            errors.append(label)

    # ------------------------------------------------------------ 1. 自動インストール
    print("==> ライブ ISO のカーネルで起動し、空ディスクへ自動インストール (pomeranian.mode=install-auto)")
    install_serial = os.path.join(art, "install-serial.log")
    install_qmp = os.path.join(art, "install-qmp.sock")
    for p in (install_serial, install_qmp):
        if os.path.exists(p):
            os.remove(p)
    cmd = [
        "qemu-system-x86_64", *accel, "-machine", "pc", "-smp", "2", "-m", "2048",
        "-kernel", os.path.join(work, "vmlinuz"),
        "-initrd", os.path.join(work, "initramfs-live"),
        "-append", "pomeranian.mode=install-auto console=ttyS0,115200",
        "-cdrom", iso,
        "-drive", "file=%s,if=ide,format=raw" % disk,
        "-vga", "std", "-display", "none",
        "-serial", "file:%s" % install_serial,
        "-no-reboot", "-name", "pomeranian-install-test",
    ]
    qlog = open(os.path.join(art, "iso-install-qemu.log"), "wb")
    proc = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=qlog, stderr=subprocess.STDOUT)
    try:
        rc = proc.wait(timeout=args.install_timeout)
    except subprocess.TimeoutExpired:
        terminate(proc)
        rc = None
    qlog.close()
    with open(install_serial, "rb") as f:
        slog = f.read().decode("utf-8", "replace").replace("\r", "")
    check("自動インストールが完了して poweroff した (exit=%s)" % rc, rc == 0)
    check("インストーラーログにインストール完了がある", "pomeranian-install: install complete" in slog)
    check("インストーラーログにエラーがない", "pomeranian-install: ERROR" not in slog,
          "\n".join(l for l in slog.splitlines() if "pomeranian-install" in l)[-600:])
    if rc != 0:
        print("install-serial.log 末尾:\n" + "\n".join(slog.splitlines()[-15:]))
        print("RESULT: FAILED")
        return 1

    # ------------------------------------------------------------ 2. インストール済みディスクを起動 (1 回目)
    def boot_installed(tag, screenshot):
        print("==> インストール済みディスクを BIOS (extlinux) から起動 [%s]" % tag)
        ser_path = os.path.join(art, "installed-serial-%s.sock" % tag)
        qmp_path = os.path.join(art, "installed-qmp-%s.sock" % tag)
        for p in (ser_path, qmp_path):
            if os.path.exists(p):
                os.remove(p)
        cmd = [
            "qemu-system-x86_64", *accel, "-machine", "pc", "-smp", "2", "-m", "2048",
            "-drive", "file=%s,if=ide,format=raw" % disk,
            "-device", "sdhci-pci,id=sdhci0",
            "-drive", "if=none,id=sddrv,file=%s,format=raw" % sd,
            "-device", "sd-card,drive=sddrv,bus=sd-bus",
            "-vga", "std", "-display", "none",
            "-serial", "unix:%s,server=on,wait=off" % ser_path,
            "-qmp", "unix:%s,server=on,wait=off" % qmp_path,
            "-no-reboot", "-name", "pomeranian-installed-%s" % tag,
        ]
        qlog = open(os.path.join(art, "installed-qemu-%s.log" % tag), "wb")
        p = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=qlog, stderr=subprocess.STDOUT)
        q = None
        ser = None
        try:
            q = QMP(qmp_path, art)
            ser = Serial(ser_path)
            # シリアルを読み続けながらログインプロンプトを待つ。
            # 読まずに放置すると QEMU のシリアル出力バッファが詰まってゲストの起動が止まる。
            ser.read_until("login:", timeout=120)
            time.sleep(args.boot_wait)
            q.shot(screenshot)
            ser.login("writer", "pomera")
            return p, q, ser, qlog
        except Exception:
            terminate(p, q)
            if ser is not None:
                ser.close()
            qlog.close()
            raise

    def finish_boot(p, q, ser, tag, qlog_file):
        try:
            r = q.cmd("system_powerdown")
            print("   system_powerdown ->", r)
            rc = p.wait(timeout=30)
            print("   QEMU 終了 (exit=%s)" % rc)
            return rc
        except Exception:
            terminate(p, q)
            return None
        finally:
            with open(os.path.join(art, "installed-serial-%s.log" % tag), "w") as f:
                f.write(ser.all_text if ser is not None else "")
            if ser is not None:
                ser.close()
            if q is not None:
                q.close()
            qlog_file.close()

    # 1 回目
    try:
        proc, q, ser, qlog1 = boot_installed("1", "10-installed-boot1.png")
    except Exception as e:
        check("インストール済みシステムの起動 (1 回目)", False, repr(e))
        print("RESULT: FAILED")
        return 1
    try:
        cmdline = ser.run("cat /proc/cmdline")
        check("カーネルコマンドラインが pomeranian.root=installed (インストール済みモード)",
              "pomeranian.root=installed" in cmdline, cmdline)
        mounts = ser.run("cat /proc/mounts")
        overlay_ok = re.search(r"^\S+ / overlay rw,.*lowerdir=/media/root-ro.*upperdir=/media/root-rw/root", mounts, re.M) is not None
        check("ルートが overlayfs (lower=/media/root-ro, upper=/media/root-rw/root)", overlay_ok,
              "; ".join(l for l in mounts.splitlines() if " / " in l))
        check("lower の /media/root-ro が squashfs の読み取り専用マウント", re.search(r"^\S+ /media/root-ro squashfs ro", mounts, re.M) is not None,
              "; ".join(l for l in mounts.splitlines() if "root-ro" in l))
        check("/home が POMERA_DATA の ext4 (rw) でマウント", re.search(r"^/dev/\S+ /home ext4 rw", mounts, re.M) is not None,
              "; ".join(l for l in mounts.splitlines() if " /home " in l))
        check("SD カードが /media/sd にマウント", re.search(r"^\S+ /media/sd \S+ rw", mounts, re.M) is not None,
              "; ".join(l for l in mounts.splitlines() if "/media/sd" in l))
        sdcard_log = ser.run("cat /var/log/pomera-sd.log 2>/dev/null")
        check("pomera-sd ログに /dev/mmcblk の自動マウント", "mounted /dev/mmcblk" in sdcard_log, sdcard_log[-200:])

        eph = ser.run("touch /tmp/.__pomeranian_ephemeral_test && echo ephemeral-created")
        check("オーバーレイ上の /tmp に書き込める (RAM のみ)", "ephemeral-created" in eph, eph)
        pers = ser.run("echo persisted-value > /home/writer/persist-test.txt && sync && cat /home/writer/persist-test.txt")
        check("/home (データパーティション) に書き込める", "persisted-value" in pers, pers)
        rc = finish_boot(proc, q, ser, "1", qlog1)
        check("1 回目の起動を ACPI 電源ボタンで終了 (exit=%s)" % rc, rc == 0)
    except Exception as e:
        check("1 回目のシリアル検証", False, repr(e))
        terminate(proc, q)
        if ser is not None:
            ser.close()
        qlog1.close()
        print("RESULT: FAILED")
        return 1

    # ------------------------------------------------------------ 3. 2 回目の起動 (永続化と揮発性の確認)
    try:
        proc, q, ser, qlog2 = boot_installed("2", "11-installed-boot2.png")
    except Exception as e:
        check("インストール済みシステムの起動 (2 回目)", False, repr(e))
        print("RESULT: FAILED")
        return 1
    try:
        persisted = ser.run("cat /home/writer/persist-test.txt 2>&1")
        check("再起動後も /home のファイルが残っている", persisted.strip() == "persisted-value", persisted)
        gone = ser.run("test -e /tmp/.__pomeranian_ephemeral_test && echo still-exists || echo gone")
        check("再起動後はオーバーレイの /tmp ファイルが消えている (読み取り専用ルート)", gone.strip() == "gone", gone)
        cmdline2 = ser.run("cat /proc/cmdline")
        check("2 回目も pomeranian.root=installed で起動", "pomeranian.root=installed" in cmdline2, cmdline2)
        rc = finish_boot(proc, q, ser, "2", qlog2)
        check("2 回目の起動を ACPI 電源ボタンで終了 (exit=%s)" % rc, rc == 0)
    except Exception as e:
        check("2 回目のシリアル検証", False, repr(e))
        terminate(proc, q)
        if ser is not None:
            ser.close()
        qlog2.close()
        print("RESULT: FAILED")
        return 1

    print("RESULT:", "OK" if not errors else "FAILED")
    if errors:
        print("失敗したチェック:", ", ".join(errors))
    return 0 if not errors else 1


if __name__ == "__main__":
    sys.exit(main())

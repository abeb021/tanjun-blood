#!/usr/bin/env python3
"""Find the local processes listening on a TCP port, using /proc."""
import json
import os
import sys


def emit(obj):
    sys.stdout.write(json.dumps(obj, separators=(",", ":")) + "\n")
    sys.stdout.flush()


def listen_inodes(port):
    found = set()
    for name in ("/proc/net/tcp", "/proc/net/tcp6"):
        try:
            with open(name, "r", encoding="utf-8", errors="replace") as f:
                lines = f.read().splitlines()[1:]
        except OSError:
            continue
        for line in lines:
            parts = line.split()
            if len(parts) < 10:
                continue
            state = parts[3]
            if state != "0A":  # TCP_LISTEN
                continue
            local = parts[1]
            _, sep, hex_port = local.rpartition(":")
            if not sep or not hex_port:
                continue
            try:
                if int(hex_port, 16) != port:
                    continue
            except ValueError:
                continue
            found.add(parts[9])
    return found


def find_processes(inodes):
    out = []
    if not inodes:
        return out
    try:
        entries = os.listdir("/proc")
    except OSError:
        return out
    for entry in entries:
        if not entry.isdigit():
            continue
        fd_dir = "/proc/" + entry + "/fd"
        try:
            fds = os.listdir(fd_dir)
        except OSError:
            continue
        matched = False
        for fd in fds:
            try:
                target = os.readlink(os.path.join(fd_dir, fd))
            except OSError:
                continue
            if target.startswith("socket:[") and target[8:-1] in inodes:
                matched = True
                break
        if not matched:
            continue
        try:
            with open("/proc/" + entry + "/comm", "r", encoding="utf-8", errors="replace") as f:
                proc_name = f.read().strip()
        except OSError:
            proc_name = "?"
        try:
            with open("/proc/" + entry + "/cmdline", "rb") as f:
                raw = f.read()
            args = [a.decode("utf-8", "replace") for a in raw.split(b"\0") if a]
            cmdline = " ".join(args)
        except OSError:
            cmdline = ""
        if not cmdline:
            cmdline = proc_name
        try:
            cwd = os.readlink("/proc/" + entry + "/cwd")
        except OSError:
            cwd = ""
        out.append({"pid": int(entry), "name": proc_name, "cmdline": cmdline, "cwd": cwd})
    out.sort(key=lambda p: p["pid"])
    return out


def main(argv):
    if len(argv) < 2:
        emit({"ok": False, "error": "usage: tanjun-port.py <port>"})
        return 2
    try:
        port = int(argv[1])
    except ValueError:
        emit({"ok": False, "error": "invalid port"})
        return 2
    if port < 1 or port > 65535:
        emit({"ok": False, "error": "invalid port"})
        return 2
    inodes = listen_inodes(port)
    procs = find_processes(inodes)
    emit({"ok": True, "port": port, "procs": procs})
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))

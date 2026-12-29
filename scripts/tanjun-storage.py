#!/usr/bin/env python3
"""Folder sizes and FreeDesktop trash for the Tanjun storage view.

`scan <path>` walks the folder once and writes JSON lines: progress updates while
it runs, then one `done` object with the direct children and their children for
the two-ring chart. `trash <path>` moves one item to the user's trash.
"""
import datetime
import errno
import json
import os
import shutil
import stat
import sys
import time
import urllib.parse

sys.setrecursionlimit(10000)

MAX_CHILDREN = 500
MAX_GRANDCHILDREN = 32
PROGRESS_STEP = 0.15


def emit(obj):
    sys.stdout.write(json.dumps(obj, separators=(",", ":")) + "\n")
    sys.stdout.flush()


def disk_bytes(st):
    blocks = getattr(st, "st_blocks", None)
    if blocks is not None and blocks > 0:
        return blocks * 512
    return getattr(st, "st_size", 0)


class Progress:
    def __init__(self):
        self.count = 0
        self.last = time.monotonic()
        self.dirty = False

    def tick(self, path):
        self.count += 1
        self.dirty = True
        now = time.monotonic()
        if now - self.last >= PROGRESS_STEP:
            self.last = now
            self.dirty = False
            emit({"type": "progress", "items": self.count, "path": path})

    def flush(self, path):
        if self.dirty:
            self.dirty = False
            emit({"type": "progress", "items": self.count, "path": path})


def scan(root, dev, child_depth, progress, seen_inodes):
    total = 0
    items = 0
    children = []
    try:
        with os.scandir(root) as it:
            for entry in it:
                try:
                    st = entry.stat(follow_symlinks=False)
                except OSError:
                    continue
                items += 1
                is_dir = stat.S_ISDIR(st.st_mode)
                size = disk_bytes(st)
                if not is_dir and st.st_nlink > 1:
                    key = (st.st_dev, st.st_ino)
                    if key in seen_inodes:
                        size = 0
                    else:
                        seen_inodes.add(key)

                sub_items = 0
                sub_children = []
                if is_dir and st.st_dev == dev:
                    sub_size, sub_items, sub_children = scan(
                        entry.path,
                        dev,
                        max(0, child_depth - 1),
                        progress,
                        seen_inodes,
                    )
                    size += sub_size

                total += size
                if is_dir:
                    items += sub_items
                progress.tick(entry.path)

                if child_depth >= 1:
                    row = {
                        "name": entry.name,
                        "path": entry.path,
                        "size": int(size),
                        "items": int(sub_items + 1),
                        "is_dir": bool(is_dir),
                    }
                    if child_depth >= 2 and sub_children:
                        row["children"] = sub_children
                    children.append(row)
    except OSError:
        pass

    if child_depth >= 1 and children:
        children.sort(key=lambda c: c["size"], reverse=True)
        limit = MAX_CHILDREN if child_depth >= 2 else MAX_GRANDCHILDREN
        if len(children) > limit:
            children = children[:limit]
    return total, items, children


def cmd_scan(path):
    root = os.path.abspath(os.path.expanduser(path))
    if not os.path.isdir(root):
        emit({"type": "done", "ok": False, "error": "Not a folder: " + root})
        return 1
    try:
        st = os.stat(root)
    except OSError as e:
        emit({"type": "done", "ok": False, "error": str(e)})
        return 1

    progress = Progress()
    seen = set()
    total, items, children = scan(root, st.st_dev, 2, progress, seen)
    progress.flush(root)

    try:
        usage = shutil.disk_usage(root)
        free, disk_total = int(usage.free), int(usage.total)
    except OSError:
        free, disk_total = 0, 0

    home = os.path.abspath(os.path.expanduser("~"))
    name = "Home" if root == home else (os.path.basename(root.rstrip("/")) or root)
    emit(
        {
            "type": "done",
            "ok": True,
            "path": root,
            "name": name,
            "total": int(total),
            "items": int(items),
            "free": free,
            "disk_total": disk_total,
            "children": children,
        }
    )
    return 0


def unique_name(files_dir, info_dir, base):
    name = base
    i = 1
    while os.path.lexists(os.path.join(files_dir, name)) or os.path.exists(
        os.path.join(info_dir, name + ".trashinfo")
    ):
        name = base + "." + str(i)
        i += 1
    return name


def cmd_trash(path):
    target = os.path.abspath(os.path.expanduser(path))
    home = os.path.abspath(os.path.expanduser("~"))
    if target == "/" or target == home:
        emit({"type": "done", "ok": False, "error": "Refusing to trash " + target})
        return 1
    try:
        os.lstat(target)
    except OSError as e:
        emit({"type": "done", "ok": False, "error": str(e)})
        return 1

    data_home = os.environ.get("XDG_DATA_HOME") or os.path.join(home, ".local", "share")
    trash_root = os.path.join(data_home, "Trash")
    files_dir = os.path.join(trash_root, "files")
    info_dir = os.path.join(trash_root, "info")
    try:
        os.makedirs(files_dir, mode=0o700, exist_ok=True)
        os.makedirs(info_dir, mode=0o700, exist_ok=True)
    except OSError as e:
        emit({"type": "done", "ok": False, "error": str(e)})
        return 1

    base = os.path.basename(target.rstrip("/")) or "item"
    name = unique_name(files_dir, info_dir, base)
    dest = os.path.join(files_dir, name)
    info_path = os.path.join(info_dir, name + ".trashinfo")
    encoded = urllib.parse.quote(target, safe="/")
    deleted = datetime.datetime.now().strftime("%Y-%m-%dT%H:%M:%S")
    info_text = "[Trash Info]\nPath={}\nDeletionDate={}\n".format(encoded, deleted)

    try:
        fd = os.open(info_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        try:
            os.write(fd, info_text.encode("utf-8", "surrogateescape"))
        finally:
            os.close(fd)
        try:
            os.rename(target, dest)
        except OSError as e:
            if e.errno == errno.EXDEV:
                shutil.move(target, dest)
            else:
                raise
    except Exception as e:
        try:
            os.unlink(info_path)
        except OSError:
            pass
        emit({"type": "done", "ok": False, "error": str(e)})
        return 1

    emit({"type": "done", "ok": True, "path": target, "trash": dest, "name": name})
    return 0


def main(argv):
    if len(argv) < 3:
        emit({"type": "done", "ok": False, "error": "usage: tanjun-storage.py scan|trash <path>"})
        return 2
    cmd, path = argv[1], argv[2]
    if cmd == "scan":
        return cmd_scan(path)
    if cmd == "trash":
        return cmd_trash(path)
    emit({"type": "done", "ok": False, "error": "unknown command: " + cmd})
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))

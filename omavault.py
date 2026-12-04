#!/usr/bin/env python3
"""Local eCryptfs helper for OmaVault. Requests are JSON on stdin; secrets never enter argv/env/logs."""
import json
import os
import pathlib
import pwd
import re
import shutil
import subprocess
import sys

HOME = pathlib.Path.home()
BASE = HOME / ".config/omavault"
DB = BASE / "vaults.json"
SETTINGS = BASE / "settings.json"
MAX_INPUT = 65536


def run(argv, input_text=None, timeout=45):
    return subprocess.run(argv, input=input_text, text=True, capture_output=True,
                          timeout=timeout, check=False, env={**os.environ, "LC_ALL": "C"})


def read_db():
    try:
        data = json.loads(DB.read_text())
        if not isinstance(data, list) or len(data) > 100: raise ValueError()
        return data
    except FileNotFoundError:
        return []


def save_db(items):
    BASE.mkdir(mode=0o700, parents=True, exist_ok=True)
    tmp = BASE / ".vaults.json.tmp"
    tmp.write_text(json.dumps(items, indent=2) + "\n")
    os.chmod(tmp, 0o600)
    tmp.replace(DB)


def read_settings():
    defaults = {"encryptedRoot": str(HOME / ".local/share/omavault"), "mountRoot": str(HOME / "Vaults"), "keepassDatabase": ""}
    try:
        saved = json.loads(SETTINGS.read_text())
        if isinstance(saved, dict):
            for key in defaults:
                if isinstance(saved.get(key), str) and len(saved[key]) <= 2048: defaults[key] = saved[key]
    except (FileNotFoundError, ValueError): pass
    return defaults


def path(value):
    if not isinstance(value, str) or not value or len(value) > 2048 or "\x00" in value:
        raise ValueError("Invalid path")
    p = pathlib.Path(value).expanduser()
    if not p.is_absolute(): raise ValueError("Paths must be absolute or start with ~")
    return p


def mounted(p):
    try:
        return any(line.split(" ")[1].replace("\\040", " ") == str(p) for line in pathlib.Path("/proc/mounts").read_text().splitlines())
    except OSError: return False


def status(items):
    for item in items:
        mountpoint = path(item["mountPoint"])
        item["mounted"] = mounted(mountpoint)
        if item["mounted"]:
            total = 0; seen = 0; seen_dirs = 0
            for root, dirs, files in os.walk(mountpoint, followlinks=False):
                dirs[:] = dirs[:max(0, 1000 - seen_dirs)]
                seen_dirs += len(dirs)
                for name in files:
                    try: total += (pathlib.Path(root) / name).stat(follow_symlinks=False).st_size
                    except OSError: pass
                    seen += 1
                    if seen >= 5000: break
                if seen >= 5000 or seen_dirs >= 1000: break
            item["usageApprox"] = total
        else: item["usageApprox"] = None
    return items


def key_signatures(secret):
    p = run(["ecryptfs-add-passphrase", "--fnek"], secret + "\n")
    if p.returncode: raise RuntimeError(p.stderr.strip() or "Could not add key to the kernel keyring")
    sigs = re.findall(r"Inserted auth tok with sig \[(\w{16})\]", p.stdout)
    if len(sigs) < 2: raise RuntimeError("eCryptfs did not return both key signatures")
    return sigs[0], sigs[1]


def mount_vault(item, secret):
    src, dst = path(item["source"]), path(item["mountPoint"])
    if mounted(dst): return
    if not src.is_dir(): raise RuntimeError("Encrypted source directory does not exist")
    dst.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(dst, 0o700)
    sig, fnek = key_signatures(secret)
    opts = f"ecryptfs_sig={sig},ecryptfs_fnek_sig={fnek},ecryptfs_cipher=aes,ecryptfs_key_bytes=16,ecryptfs_passthrough=no,ecryptfs_enable_filename_crypto=yes"
    p = run(["mount", "-t", "ecryptfs", str(src), str(dst), "-o", opts])
    if p.returncode: raise RuntimeError(p.stderr.strip() or "Mount failed")


def action(req):
    items = read_db(); act = req.get("action")
    if act == "list": return {"ok": True, "vaults": status(items), "dependencies": dependencies(), "settings": read_settings()}
    if act == "save_settings":
        current = read_settings()
        for key in ("encryptedRoot", "mountRoot"):
            current[key] = str(path(req.get(key, current[key])))
        current["keepassDatabase"] = str(req.get("keepassDatabase", current["keepassDatabase"])).strip()[:2048]
        BASE.mkdir(mode=0o700, parents=True, exist_ok=True)
        SETTINGS.write_text(json.dumps(current, indent=2) + "\n"); os.chmod(SETTINGS, 0o600)
        return {"ok": True, "message": "Defaults saved", "settings": current}
    if act == "create":
        name = str(req.get("name", "")).strip()
        if not re.fullmatch(r"[\w .-]{1,48}", name, flags=re.UNICODE): raise ValueError("Name may contain letters, numbers, spaces, dots, hyphens and underscores")
        src, dst = path(req.get("source")), path(req.get("mountPoint"))
        if any(x.get("name", "").casefold() == name.casefold() or x.get("mountPoint") == str(dst) for x in items): raise ValueError("A vault with this name or mount point already exists")
        src.mkdir(mode=0o700, parents=True, exist_ok=True); dst.mkdir(mode=0o700, parents=True, exist_ok=True)
        os.chmod(src, 0o700); os.chmod(dst, 0o700)
        secret = str(req.get("secret", ""))
        if not secret: raise ValueError("A passphrase is required to initialize an encrypted folder")
        item = {"id": os.urandom(8).hex(), "name": name, "source": str(src), "mountPoint": str(dst), "options": "aes, 16-byte key, filename encryption", "keepassEntry": str(req.get("keepassEntry", "")).strip(), "autoUnmount": False}
        items.append(item); save_db(items)
        try:
            mount_vault(item, secret)
        except Exception:
            items.pop(); save_db(items)
            raise
        return {"ok": True, "message": "Encrypted folder created and mounted"}
    if act in ("mount", "unmount", "remove", "edit"):
        idx = next((i for i, x in enumerate(items) if x.get("id") == req.get("id")), -1)
        if idx < 0: raise ValueError("Vault not found")
        item = items[idx]
        if act == "mount": mount_vault(item, str(req.get("secret", "")))
        elif act == "unmount":
            dst = path(item["mountPoint"])
            if mounted(dst):
                p = run(["umount", str(dst)])
                if p.returncode: raise RuntimeError(p.stderr.strip() or "Unmount failed")
        elif act == "remove":
            if mounted(path(item["mountPoint"])): raise RuntimeError("Unmount the vault before removing it")
            items.pop(idx); save_db(items)
        else:
            dst = path(req.get("mountPoint", item["mountPoint"]))
            if mounted(path(item["mountPoint"])): raise RuntimeError("Unmount before editing the mount point")
            item["mountPoint"] = str(dst); item["keepassEntry"] = str(req.get("keepassEntry", "")).strip()
            save_db(items)
        return {"ok": True, "message": "Operation completed"}
    if act == "mount_keepass":
        idx = next((i for i, x in enumerate(items) if x.get("id") == req.get("id")), -1)
        if idx < 0: raise ValueError("Vault not found")
        item = items[idx]
        db = path(req.get("database")); entry = str(req.get("entry", item.get("keepassEntry", "")))
        if not entry or len(entry) > 256: raise ValueError("Set a KeePassXC entry title or path")
        # The master password is piped to keepassxc-cli. The recovered vault secret
        # stays inside this process and is piped to ecryptfs-add-passphrase.
        p = run(["keepassxc-cli", "--pw-stdin", "show", "--show-protected", "--attributes", "Password", str(db), entry], str(req.get("masterPassword", "")) + "\n")
        if p.returncode: raise RuntimeError(p.stderr.strip() or "KeePassXC could not open that entry")
        mount_vault(item, p.stdout.rstrip("\r\n"))
        return {"ok": True, "message": "Vault mounted using KeePassXC"}
    if act == "dependencies": return {"ok": True, "dependencies": dependencies()}
    raise ValueError("Unknown operation")


def dependencies():
    checks = {"ecryptfs-utils": bool(shutil.which("mount.ecryptfs") or shutil.which("ecryptfs-add-passphrase")),
              "kernel module ecryptfs": pathlib.Path("/sys/module/ecryptfs").exists() or "ecryptfs" in pathlib.Path("/proc/filesystems").read_text(errors="ignore"),
              "keepassxc-cli": bool(shutil.which("keepassxc-cli")), "keepassxc": bool(shutil.which("keepassxc"))}
    return [{"name": k, "installed": v} for k, v in checks.items()]


def main():
    try:
        raw = sys.stdin.read(MAX_INPUT + 1)
        if len(raw) > MAX_INPUT: raise ValueError("Request too large")
        req = json.loads(raw or "{}")
        result = action(req)
        print(json.dumps(result, ensure_ascii=False))
    except Exception as exc:
        print(json.dumps({"ok": False, "error": str(exc)[:500]}, ensure_ascii=False))


if __name__ == "__main__": main()

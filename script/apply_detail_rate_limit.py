#!/usr/bin/env python3
"""Apply the HistoryForge proxy policy sent by the deploy coordinator."""

import argparse
import base64
import fcntl
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import tempfile


HOST_INCLUDES = Path("/etc/nginx/conf.d")
DOKKU_ROOT = Path("/home/dokku")
MARKER = b"# Managed by HistoryForge deploy."
LIMIT_DIRECTIVES = re.compile(r"^[ \t]*(limit_req(?:_status|_dry_run)?)\s+([^;]+);", re.MULTILINE)
DNS_LABEL = r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?"


def active_configs():
    """Read the active configuration without printing unrelated site settings."""
    dump = subprocess.check_output(["nginx", "-T"], text=True)
    sections = re.split(r"^# configuration file (/.+):\n", dump, flags=re.MULTILINE)
    return dict(zip(map(Path, sections[1::2]), sections[2::2]))


def app_status(configs, vhost, include_dir, ignored, hostname):
    """Return the 429 directive to add, or empty text when the app already sets it."""
    server_config = configs.get(vhost, "")
    if not re.search(r"^\s*include\s+" + re.escape(str(include_dir / "*.conf")) + r"\s*;", server_config, re.M):
        raise ValueError(f"{vhost} does not use the standard Dokku app includes")
    server_names = re.findall(r"^\s*server_name\s+([^;]+);", server_config, re.M)
    if not any(hostname in names.split() for names in server_names):
        raise ValueError(f"{hostname} is not a server_name for {vhost}")

    peer_limits = []
    for path, body in configs.items():
        if path in ignored:
            continue
        directives = [(name, value.strip()) for name, value in LIMIT_DIRECTIVES.findall(body)]
        if not directives:
            continue
        if path.parent == include_dir:
            uncommented = re.sub(r"(?m)^\s*#.*$", "", body)
            if re.search(r"(?m)^[^#\n]*\{", uncommented):
                raise ValueError(f"Review nested rate limits in {path} before adding a server-level limit")
            peer_limits.extend(directives)
        elif path == vhost or DOKKU_ROOT not in path.parents:
            if any(name == "limit_req" or (name == "limit_req_dry_run" and value != "off")
                   for name, value in directives):
                raise ValueError(f"Review rate limits in {path} before adding a server-level limit")

    statuses = [value for name, value in peer_limits if name == "limit_req_status"]
    if any(name == "limit_req_dry_run" and value != "off" for name, value in peer_limits):
        raise ValueError("The app has a dry-run limit. Enforcing it would change the existing policy")
    if statuses == ["429"]:
        return ""
    if statuses or any(name == "limit_req" for name, _ in peer_limits):
        raise ValueError("The app's existing limits do not explicitly return 429 at server scope")
    return "limit_req_status 429;"


def snapshot(path):
    """Return the contents and mode of a regular file, or None when absent."""
    if path.is_symlink() or (path.exists() and not path.is_file()):
        raise ValueError(f"Expected a regular configuration file at {path}")
    if path.exists():
        return path.read_bytes(), stat.S_IMODE(path.stat().st_mode)
    return None


def replace_file(path, state):
    """Atomically replace one include, or remove it when the state is None."""
    if state is None:
        path.unlink(missing_ok=True)
        return
    contents, mode = state
    path.parent.mkdir(exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, prefix=f".{path.name}.", delete=False) as file:
        staged = Path(file.name)
        try:
            file.write(contents)
            file.flush()
            os.fchmod(file.fileno(), mode)
            staged.replace(path)
        finally:
            staged.unlink(missing_ok=True)


def install_files(desired, originals):
    """Validate before reload and restore the previous files on failure."""
    touched = []
    reload_attempted = False
    try:
        for path, state in desired.items():
            if state != originals[path]:
                touched.append(path)
                replace_file(path, state)
        subprocess.run(["nginx", "-t"], check=True)
        if touched:
            reload_attempted = True
            subprocess.run(["systemctl", "reload", "nginx"], check=True)
    except BaseException:
        for path in reversed(touched):
            replace_file(path, originals[path])
        if reload_attempted:
            subprocess.run(["nginx", "-t"], check=True)
            subprocess.run(["systemctl", "reload", "nginx"], check=True)
        raise
    return bool(touched)


def policy(app, hostname, templates):
    """Render this app's two includes and retire the original Tompkins pair if present."""
    vhost = DOKKU_ROOT / app / "nginx.conf"
    include_dir = vhost.parent / "nginx.conf.d"
    host_include = HOST_INCLUDES / f"10-historyforge-{app}-detail-limit.conf"
    app_include = include_dir / "historyforge-detail-limit.conf"
    originals = {path: snapshot(path) for path in (host_include, app_include)}
    for path, state in originals.items():
        if state and not state[0].startswith(MARKER):
            raise ValueError(f"Refusing to replace an unmanaged file at {path}")

    retired = {}
    log_path = f"/var/log/nginx/historyforge-{app}-detail-limit.log"
    if (app, hostname) == ("hf", "tompkins.historyforge.net"):
        log_path = "/var/log/nginx/hf-detail-limit.log"
        old_host = HOST_INCLUDES / "10-hf-tompkins-detail-limit.conf"
        old_app = include_dir / "tompkins-detail-limit.conf"
        old_states = {old_host: snapshot(old_host), old_app: snapshot(old_app)}
        if any(old_states.values()):
            host_state, app_state = old_states.values()
            if not (host_state and app_state
                    and b"zone=hf_tompkins_detail:10m rate=120r/m;" in host_state[0]
                    and b"limit_req zone=hf_tompkins_detail burst=20 nodelay;" in app_state[0]):
                raise ValueError("Review the existing Tompkins detail-limit files before replacing them")
            originals.update(old_states)
            retired = dict.fromkeys(old_states)

    status = app_status(active_configs(), vhost, include_dir, originals, hostname)
    substitutions = {
        "__HF_APP_KEY__": app.replace("-", "_"),
        "__HF_HOST__": hostname,
        "__HF_STATUS__": status,
        "__HF_LOG__": log_path,
    }
    desired = {}
    for path, scope in ((host_include, "http"), (app_include, "app")):
        contents = templates[scope]
        for token, value in substitutions.items():
            contents = contents.replace(token, value)
        desired[path] = contents.encode(), 0o644
    desired.update(retired)
    return desired, originals, log_path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", help="Dokku app on this host")
    parser.add_argument("hostname", help="canonical HTTPS hostname served by the app")
    parser.add_argument("templates", help="encoded detail-policy templates from bin/deploy")
    args = parser.parse_args()
    if not re.fullmatch(r"[a-z0-9][a-z0-9-]{0,62}", args.app):
        parser.error("invalid Dokku app name")
    if len(args.hostname) > 253 or not re.fullmatch(rf"{DNS_LABEL}(?:\.{DNS_LABEL})+", args.hostname):
        parser.error("invalid lowercase hostname")
    if os.geteuid() != 0:
        parser.error("applying the proxy policy requires root on the Dokku host")

    templates = json.loads(base64.b64decode(args.templates, validate=True))
    with open("/run/lock/historyforge-detail-rate-limit.lock", "a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        desired, originals, log_path = policy(args.app, args.hostname, templates)
        changed = install_files(desired, originals)
    print("Reloaded Nginx." if changed else "Policy already installed.")
    print(f"{args.hostname}: detail 120/min per IP (burst 20), summaries 30/min per IP (burst 12), "
          "sign-in POSTs 10/min per IP (burst 5). "
          f"Rejections: {log_path}")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))

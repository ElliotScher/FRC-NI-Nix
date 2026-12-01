#!/usr/bin/env python3
"""Inspect and unpack NI Package Manager (.nipkg) feeds without NIPM.

A .nipkg is a Debian-style `ar` archive holding `debian-binary`,
`control.tar.*` and `data.tar.*`. A feed is a directory with a Debian-style
`Packages` (or `Packages.gz`) index next to the .nipkg files.

Subcommands:
  feeds    DIR                      list feed directories found under DIR
  list     DIR                      list every package in every feed under DIR
  closure  DIR ROOT...              print the dependency closure of ROOT packages
  inspect  FILE.nipkg               print a package's control file and data listing
  unpack   DIR --out OUT ROOT...    unpack the closure's data into OUT
"""

from __future__ import annotations

import argparse
import gzip
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
from dataclasses import dataclass, field
from pathlib import Path

# --------------------------------------------------------------------------
# ar archives


def read_ar(path: Path) -> dict[str, bytes]:
    """Return {member name: bytes} for a System V / GNU ar archive."""
    data = path.read_bytes()
    if not data.startswith(b"!<arch>\n"):
        raise ValueError(f"{path}: not an ar archive")
    pos = 8
    members: dict[str, bytes] = {}
    while pos + 60 <= len(data):
        header = data[pos : pos + 60]
        name = header[0:16].decode("ascii", "replace").strip()
        size = int(header[48:58].decode("ascii").strip())
        pos += 60
        body = data[pos : pos + size]
        pos += size + (size % 2)
        if name.endswith("/") and name not in ("/", "//"):
            name = name[:-1]
        members[name] = body
    return members


def extract_tar_bytes(name: str, blob: bytes, dest: Path) -> None:
    """Extract a (possibly zstd-compressed) tar blob into dest."""
    dest.mkdir(parents=True, exist_ok=True)
    if name.endswith(".zst"):
        # tarfile cannot read zstd; use the tar binary (zstd must be on PATH).
        with tempfile.NamedTemporaryFile(suffix=".tar.zst") as tmp:
            tmp.write(blob)
            tmp.flush()
            subprocess.run(
                ["tar", "--zstd", "-xf", tmp.name, "-C", str(dest), "--no-same-owner"],
                check=True,
            )
        return
    with tarfile.open(fileobj=io.BytesIO(blob), mode="r:*") as tf:
        tf.extractall(dest, filter="tar")


def tar_names(name: str, blob: bytes) -> list[str]:
    if name.endswith(".zst"):
        out = subprocess.run(
            ["tar", "--zstd", "-tf", "-"], input=blob, capture_output=True, check=True
        )
        return out.stdout.decode().splitlines()
    with tarfile.open(fileobj=io.BytesIO(blob), mode="r:*") as tf:
        return tf.getnames()


def member(members: dict[str, bytes], prefix: str) -> tuple[str, bytes]:
    for k, v in members.items():
        if k.startswith(prefix):
            return k, v
    raise KeyError(prefix)


# --------------------------------------------------------------------------
# Debian-style control files / Packages indexes


def parse_control(text: str) -> list[dict[str, str]]:
    stanzas: list[dict[str, str]] = []
    cur: dict[str, str] = {}
    last = None
    for line in text.splitlines():
        if not line.strip():
            if cur:
                stanzas.append(cur)
                cur, last = {}, None
            continue
        if line[0] in " \t" and last:
            cur[last] += "\n" + line.strip()
            continue
        if ":" in line:
            k, v = line.split(":", 1)
            last = k.strip()
            cur[last] = v.strip()
    if cur:
        stanzas.append(cur)
    return stanzas


def _vkey(v: str):
    # Loose Debian-ish version ordering: compare numeric and text runs.
    return [(0, int(p)) if p.isdigit() else (1, p) for p in re.findall(r"\d+|[A-Za-z]+", v)]


@dataclass
class Pkg:
    name: str
    version: str
    path: Path
    fields: dict[str, str] = field(default_factory=dict)

    def depends(self) -> list[list[str]]:
        """Depends as a list of alternatives (each a list of package names)."""
        out = []
        for key in ("Depends", "Pre-Depends"):
            raw = self.fields.get(key, "")
            for clause in filter(None, (c.strip() for c in raw.split(","))):
                alts = [re.sub(r"\s*\(.*?\)", "", a).strip() for a in clause.split("|")]
                out.append([a for a in alts if a])
        return out


def find_feeds(root: Path) -> list[Path]:
    return sorted(
        {p.parent for p in root.rglob("*") if p.name in ("Packages", "Packages.gz")}
    )


def load_feeds(root: Path) -> dict[str, list[Pkg]]:
    pkgs: dict[str, list[Pkg]] = {}
    for feed in find_feeds(root):
        idx = feed / "Packages"
        text = (
            idx.read_text("utf-8", "replace")
            if idx.exists()
            else gzip.decompress((feed / "Packages.gz").read_bytes()).decode("utf-8", "replace")
        )
        for st in parse_control(text):
            if "Package" not in st:
                continue
            fn = st.get("Filename", "")
            p = Pkg(st["Package"], st.get("Version", "0"), feed / fn, st)
            pkgs.setdefault(p.name, []).append(p)
            for prov in filter(None, (x.strip() for x in st.get("Provides", "").split(","))):
                pkgs.setdefault(re.sub(r"\s*\(.*?\)", "", prov), []).append(p)
    for v in pkgs.values():
        v.sort(key=lambda p: _vkey(p.version), reverse=True)
    return pkgs


def closure(pkgs: dict[str, list[Pkg]], roots: list[str], exclude: set[str]) -> tuple[list[Pkg], list[str]]:
    seen: dict[str, Pkg] = {}
    missing: list[str] = []
    stack = list(roots)
    while stack:
        name = stack.pop()
        if name in seen or name in exclude:
            continue
        cands = pkgs.get(name)
        if not cands:
            missing.append(name)
            continue
        p = cands[0]
        seen[name] = p
        seen.setdefault(p.name, p)
        for alts in p.depends():
            pick = next((a for a in alts if a in pkgs and a not in exclude), None)
            if pick is None:
                if not any(a in exclude for a in alts):
                    missing.append(" | ".join(alts))
                continue
            stack.append(pick)
    uniq = {id(p): p for p in seen.values()}
    return sorted(uniq.values(), key=lambda p: p.name), sorted(set(missing))


# --------------------------------------------------------------------------
# commands


def cmd_feeds(a):
    for f in find_feeds(Path(a.dir)):
        print(f)


def cmd_list(a):
    pkgs = load_feeds(Path(a.dir))
    for name in sorted(pkgs):
        for p in pkgs[name]:
            if p.name == name:
                print(f"{p.name}\t{p.version}\t{p.path.relative_to(a.dir) if p.path.is_relative_to(a.dir) else p.path}")


def cmd_closure(a):
    pkgs = load_feeds(Path(a.dir))
    got, missing = closure(pkgs, a.roots, set(a.exclude))
    if a.json:
        json.dump({"packages": [p.name for p in got], "missing": missing}, sys.stdout, indent=2)
        print()
        return
    for p in got:
        print(f"{p.name}\t{p.version}")
    for m in missing:
        print(f"MISSING\t{m}", file=sys.stderr)


def cmd_inspect(a):
    m = read_ar(Path(a.file))
    print("members:", ", ".join(m))
    cname, cblob = member(m, "control.tar")
    with tempfile.TemporaryDirectory() as td:
        extract_tar_bytes(cname, cblob, Path(td))
        for f in sorted(Path(td).rglob("*")):
            if f.is_file():
                print(f"--- control/{f.relative_to(td)}")
                print(f.read_text("utf-8", "replace"))
    dname, dblob = member(m, "data.tar")
    print(f"--- {dname}")
    for n in tar_names(dname, dblob):
        print(n)


def cmd_unpack(a):
    root = Path(a.dir)
    out = Path(a.out)
    mapping: dict[str, str] = json.loads(Path(a.map).read_text()) if a.map else {}
    pkgs = load_feeds(root)
    got, missing = closure(pkgs, a.roots, set(a.exclude))
    if missing and not a.allow_missing:
        sys.exit("unresolved dependencies:\n  " + "\n  ".join(missing))
    unknown: set[str] = set()
    manifest = []
    for p in got:
        m = read_ar(p.path)
        dname, dblob = member(m, "data.tar")
        with tempfile.TemporaryDirectory() as td:
            tdp = Path(td)
            extract_tar_bytes(dname, dblob, tdp)
            for top in sorted(tdp.iterdir()):
                key = top.name
                if key not in mapping:
                    unknown.add(key)
                    continue
                if mapping[key] is None:
                    continue  # explicitly dropped
                dest = out / mapping[key]
                dest.mkdir(parents=True, exist_ok=True)
                shutil.copytree(top, dest, dirs_exist_ok=True, symlinks=True)
        # keep control files: they can carry install-time instructions we may need to replay
        cname, cblob = member(m, "control.tar")
        extract_tar_bytes(cname, cblob, out / ".nipkg-control" / p.name)
        manifest.append({"name": p.name, "version": p.version})
    (out / ".nipkg-control").mkdir(parents=True, exist_ok=True)
    (out / ".nipkg-control" / "manifest.json").write_text(json.dumps(manifest, indent=2))
    if unknown:
        msg = "unmapped data roots (add them to the map JSON or map them to null): " + ", ".join(sorted(unknown))
        if a.allow_unmapped:
            print("warning: " + msg, file=sys.stderr)
        else:
            sys.exit(msg)


# --------------------------------------------------------------------------
# install plans: replay what NIPM's `wininst` plugin does, with Wine's msiexec


def topo_order(got: list[Pkg], pkgs: dict[str, list[Pkg]]) -> list[Pkg]:
    """Dependencies before dependents."""
    by_name = {p.name: p for p in got}
    order: list[Pkg] = []
    state: dict[str, int] = {}

    def visit(p: Pkg):
        if state.get(p.name) == 2:
            return
        if state.get(p.name) == 1:
            return  # cycle: NI feeds have a few; break it arbitrarily
        state[p.name] = 1
        for alts in p.depends():
            for a in alts:
                cand = pkgs.get(a, [None])[0]
                if cand is not None and cand.name in by_name:
                    visit(by_name[cand.name])
                    break
        state[p.name] = 2
        order.append(p)

    for p in sorted(got, key=lambda p: p.name):
        visit(p)
    return order


def _cond_ok(cond: str | None) -> bool:
    """Evaluate the handful of MSI conditions NI uses in instructions files.

    We are always a non-server Windows (MsiNTProductType = 1) without .NET
    detection properties set; anything else is treated as true and can be
    overridden per year via skipExecutes.
    """
    if not cond:
        return True
    c = cond.replace(" ", "")
    if "MsiNTProductType=3" in c:
        return False
    if "MsiNTProductType<>3" in c:
        return True
    # NI prerequisite probes (`<X>DETECTED="YES"`, e.g. KB2919355, .NET 4.5+) all
    # pass on the Windows 10 we present, so `NOT ...DETECTED...` helpers (which
    # show "missing requirement" dialogs) must not run.
    if c.startswith("NOT") and "DETECTED" in c:
        return False
    return True


# Helpers that only show a "your system is missing X" dialog; they block forever
# in a headless build and never matter for us.
DEFAULT_SKIP_EXECUTES = {"SystemRequirementsError.exe"}


def parse_instructions(xml_text: str) -> tuple[list[str] | None, list[dict], list[dict]]:
    import xml.etree.ElementTree as ET

    xml_text = xml_text.lstrip("﻿")
    root = ET.fromstring(xml_text)
    msis_el = root.find("msis")
    listed = [m.get("name") for m in msis_el.findall("msi")] if msis_el is not None else None
    pre, post = [], []
    for ce in root.iter("customExecute"):
        step = ce.get("step", "install")
        if step != "install":
            continue
        if not _cond_ok(ce.get("condition")):
            continue
        entry = {
            "exe": ce.get("exeName"),
            "args": ce.get("arguments", ""),
            "inPackage": ce.get("inPackage", "n") == "y",
            "wait": ce.get("wait", "y") == "y",
            "condition": ce.get("condition"),
        }
        (post if ce.get("schedule", "post") == "post" else pre).append(entry)
    return listed, pre, post


def build_plan(root: Path, roots: list[str], exclude: set[str]) -> tuple[list[dict], list[str]]:
    pkgs = load_feeds(root)
    got, missing = closure(pkgs, roots, exclude)
    plan = []
    for p in topo_order(got, pkgs):
        m = read_ar(p.path)
        dname, dblob = member(m, "data.tar")
        names = [n[2:] if n.startswith("./") else n for n in tar_names(dname, dblob)]
        msis = sorted(n for n in names if n.lower().endswith(".msi"))
        listed, pre, post = None, [], []
        if "instructions" in names:
            with tempfile.TemporaryDirectory() as td:
                extract_tar_bytes(dname, dblob, Path(td))
                listed, pre, post = parse_instructions(
                    (Path(td) / "instructions").read_text("utf-8", "replace")
                )
        if listed is not None:
            # instructions name MSIs relative to the package root, possibly without subdir
            resolved = []
            for want in listed:
                hit = next((n for n in msis if n == want or n.endswith("/" + want)), None)
                if hit:
                    resolved.append(hit)
            msis = resolved
        plan.append(
            {
                "name": p.name,
                "version": p.version,
                "plugin": p.fields.get("Plugin", ""),
                "nipkg": str(p.path),
                "msis": msis,
                "pre": pre,
                "post": post,
            }
        )
    return plan, missing


def cmd_plan(a):
    plan, missing = build_plan(Path(a.dir), a.roots, set(a.exclude))
    json.dump({"plan": plan, "missing": missing}, sys.stdout, indent=2)
    print()


def _run(cmd: list[str], log, env=None, cwd=None, timeout=1800) -> int:
    print("+ " + " ".join(cmd), file=log, flush=True)
    try:
        r = subprocess.run(cmd, env=env, cwd=cwd, stdout=log, stderr=log, timeout=timeout)
        return r.returncode
    except subprocess.TimeoutExpired:
        print(f"!! timeout after {timeout}s", file=log, flush=True)
        return -1


def cmd_install(a):
    """Install a closure into an existing Wine prefix (WINEPREFIX must be set)."""
    if "WINEPREFIX" not in os.environ:
        sys.exit("WINEPREFIX must be set")
    wine = a.wine
    plan, missing = build_plan(Path(a.dir), a.roots, set(a.exclude))
    if missing and not a.allow_missing:
        sys.exit("unresolved dependencies:\n  " + "\n  ".join(missing))
    skip_exec = set(a.skip_execute) | DEFAULT_SKIP_EXECUTES
    log = open(a.log, "a") if a.log else sys.stderr
    results = []
    for step in plan:
        if step["plugin"] != "wininst":
            results.append({"name": step["name"], "status": "skipped-" + (step["plugin"] or "none")})
            continue
        m = read_ar(Path(step["nipkg"]))
        dname, dblob = member(m, "data.tar")
        with tempfile.TemporaryDirectory(prefix=step["name"] + "-") as td:
            tdp = Path(td)
            extract_tar_bytes(dname, dblob, tdp)
            status = "ok"
            codes = []

            def run_exec(e):
                exe = e["exe"]
                if not e["inPackage"] or exe in skip_exec or f'{step["name"]}:{exe}' in skip_exec:
                    return  # system-path helpers (net.exe stop svc, etc.) are no-ops for us
                cmd = [wine, str(tdp / exe)] + (e["args"].split() if e["args"] else [])
                # helpers are quick; a long one is almost always a hidden dialog
                codes.append((exe, _run(cmd, log, cwd=td, timeout=min(a.timeout, a.exec_timeout))))

            for e in step["pre"]:
                run_exec(e)
            for msi in step["msis"]:
                rc = _run(
                    [wine, "msiexec", "/i", str(tdp / msi), "/qn", "/norestart",
                     "REBOOT=ReallySuppress", "ALLUSERS=1"],
                    log, cwd=str((tdp / msi).parent), timeout=a.timeout,
                )
                codes.append((msi, rc))
                # 0 ok, 3010/1641 reboot required, 1638 newer installed.
                # 194: Wine's msiexec reports this for several NI 32-bit MSIs whose
                # verbose log ends "INSTALL. Return value 1" (success) and whose
                # product is registered; treat it as a warning.
                if rc == 194:
                    status = "warning" if status == "ok" else status
                elif rc not in (0, 3010, 1641, 1638):
                    status = "failed"
            for e in step["post"]:
                run_exec(e)
            results.append({"name": step["name"], "status": status, "codes": codes})
            print(f"[{status}] {step['name']} {codes}", file=sys.stderr, flush=True)
    if a.report:
        Path(a.report).write_text(json.dumps(results, indent=2))
    failed = [r["name"] for r in results if r["status"] == "failed"]
    if failed and not a.keep_going:
        sys.exit("failed packages: " + ", ".join(failed))


def main():
    ap = argparse.ArgumentParser(prog="nipkg-tools", description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(required=True)

    s = sub.add_parser("feeds"); s.add_argument("dir"); s.set_defaults(f=cmd_feeds)
    s = sub.add_parser("list"); s.add_argument("dir"); s.set_defaults(f=cmd_list)

    s = sub.add_parser("closure")
    s.add_argument("dir"); s.add_argument("roots", nargs="+")
    s.add_argument("--exclude", action="append", default=[])
    s.add_argument("--json", action="store_true")
    s.set_defaults(f=cmd_closure)

    s = sub.add_parser("inspect"); s.add_argument("file"); s.set_defaults(f=cmd_inspect)

    s = sub.add_parser("unpack")
    s.add_argument("dir"); s.add_argument("roots", nargs="+")
    s.add_argument("--out", required=True)
    s.add_argument("--map", help="JSON {data-root-dir: path-under-out | null}")
    s.add_argument("--exclude", action="append", default=[])
    s.add_argument("--allow-missing", action="store_true")
    s.add_argument("--allow-unmapped", action="store_true")
    s.set_defaults(f=cmd_unpack)

    s = sub.add_parser("plan", help="print the ordered MSI install plan as JSON")
    s.add_argument("dir"); s.add_argument("roots", nargs="+")
    s.add_argument("--exclude", action="append", default=[])
    s.set_defaults(f=cmd_plan)

    s = sub.add_parser("install", help="run the plan with wine msiexec into $WINEPREFIX")
    s.add_argument("dir"); s.add_argument("roots", nargs="+")
    s.add_argument("--wine", default="wine")
    s.add_argument("--exclude", action="append", default=[])
    s.add_argument("--skip-execute", action="append", default=[],
                   help="custom-execute exe to skip, as EXE or PKG:EXE")
    s.add_argument("--timeout", type=int, default=1800, help="per-MSI timeout (s)")
    s.add_argument("--exec-timeout", type=int, default=300, help="per custom-execute timeout (s)")
    s.add_argument("--log"); s.add_argument("--report")
    s.add_argument("--allow-missing", action="store_true")
    s.add_argument("--keep-going", action="store_true")
    s.set_defaults(f=cmd_install)

    a = ap.parse_args()
    a.f(a)


if __name__ == "__main__":
    main()

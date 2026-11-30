#!/usr/bin/python3 -IB
"""HD Janitor · interactive, recoverable disk cleanup for macOS (Python 3.9+)."""

import argparse
import base64
import bisect
import bz2
import contextlib
import ctypes
import datetime
import gzip
import hashlib
import json
import lzma
import os
import plistlib
import pwd
import re
import secrets
import stat
import subprocess
import sys
import tarfile
import time
import unicodedata
import zipfile
import zlib
from collections import defaultdict
from dataclasses import dataclass, field
from pathlib import Path
from urllib.parse import urlsplit
from xml.parsers.expat import ExpatError


PERSONAL = ("Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public")
PROJECT_ROOTS = ("Code", "Projects", "Developer", "src")
DIR = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
READ = os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW
DATALESS = 0x40000000  # Darwin SF_DATALESS (a cloud placeholder).
LOCKED = stat.UF_IMMUTABLE | stat.UF_APPEND | stat.SF_IMMUTABLE | stat.SF_APPEND
DAY = 86400
GIT = "/usr/bin/git"


def plain(value):
    return "".join(c if c.isprintable() else ascii(c)[1:-1] for c in str(value))


def display(path, home):
    return plain(Path("~") / path.relative_to(home) if path.is_relative_to(home) else path)


def size(n):
    value = float(n)
    for unit in ("B", "KiB", "MiB", "GiB", "TiB"):
        if value < 1024 or unit == "TiB":
            return f"{n} B" if unit == "B" else f"{value:.1f} {unit}"
        value /= 1024


def file_count(n):
    return f"{n} file" + ("" if n == 1 else "s")


def normalized(path):
    return unicodedata.normalize("NFD", os.path.normpath(str(path))).casefold()


def sig(s):
    return (s.st_dev, s.st_ino, s.st_mode, s.st_uid, s.st_nlink,
            s.st_size, s.st_mtime_ns, s.st_ctime_ns, s.st_flags)


def last_activity(s):
    # Directory enumeration can refresh directory atime. Its mtime records entry changes.
    return max(s.st_mtime, s.st_atime) if stat.S_ISREG(s.st_mode) else s.st_mtime


def regular_owned(s, dev):
    return (stat.S_ISREG(s.st_mode) and s.st_uid == os.getuid() and s.st_dev == dev
            and s.st_nlink == 1 and not (s.st_flags & (DATALESS | LOCKED))
            and not (s.st_mode & (0o6000 | 0o111 | 0o022)))


def read_small(path, limit):
    # Metadata from scanned software is data. Never execute or import it.
    with os.fdopen(os.open(path, READ), "rb") as f:
        s = os.fstat(f.fileno())
        if not stat.S_ISREG(s.st_mode) or s.st_size > limit or s.st_flags & DATALESS:
            raise ValueError("unreadable or oversized metadata")
        data = f.read(limit + 1)
        if len(data) > limit:
            raise ValueError("oversized metadata")
        return data


class Notes:
    def __init__(self):
        self.messages = {}

    def add(self, where, reason):
        self.messages.setdefault((str(where), str(reason)), None)


def real_dir(path):
    try:
        return path.resolve(strict=True) == path and stat.S_ISDIR(path.lstat().st_mode)
    except (OSError, RuntimeError):
        return False


def entries(path, notes):
    try:
        with os.scandir(path) as it:
            result = []
            for e in it:
                try:
                    result.append((Path(e.path), e.stat(follow_symlinks=False)))
                except FileNotFoundError:
                    continue
                except OSError as error:
                    notes.add(e.path, error.strerror)
            return sorted(result, key=lambda x: x[0].name)
    except FileNotFoundError:
        return []
    except OSError as e:
        notes.add(path, e.strerror)
        return []


def walk(base, notes, prune=None):
    """Yield metadata only. Stay on this volume and leave links and placeholders alone."""
    try:
        first = base.lstat()
    except FileNotFoundError:
        return
    except OSError as e:
        notes.add(base, e.strerror)
        return
    pending = [(base, first)]
    while pending:
        path, s = pending.pop()
        if (s.st_dev != first.st_dev or stat.S_ISLNK(s.st_mode) or s.st_flags & DATALESS
                or (prune and prune(path, s))):
            continue
        yield path, s
        if stat.S_ISDIR(s.st_mode):
            pending.extend(reversed(entries(path, notes)))


def tree_info(path, notes):
    total, latest = 0, 0
    links = set()
    for _, s in walk(path, notes):
        latest = max(latest, last_activity(s))
        if stat.S_ISREG(s.st_mode):
            if s.st_nlink > 1:
                key = (s.st_dev, s.st_ino)
                if key in links:
                    continue
                links.add(key)
            total += s.st_size
    return total, latest


def git(repo, *args):
    # Use the real worktree index, literal pathspecs and NUL-delimited filenames.
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    env.update(GIT_OPTIONAL_LOCKS="0", GIT_TERMINAL_PROMPT="0", LC_ALL="C")
    cmd = [GIT, "--no-pager", "--no-optional-locks", "--literal-pathspecs", "-c",
           "core.fsmonitor=false", "-c", "core.untrackedCache=false", "-C", str(repo)]
    p = subprocess.run(cmd + list(args), env=env, stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, stdin=subprocess.DEVNULL, timeout=90)
    if p.returncode:
        raise ValueError("Git could not verify the worktree")
    return p.stdout


def git_paths(repo, *args):
    return {os.fsdecode(p).rstrip("/") for p in git(repo, *args).split(b"\0") if p}


def is_project_area(path, home):
    if not path.is_relative_to(home) or path == home:
        return False
    first = path.relative_to(home).parts[0].casefold()
    return first not in {p.casefold() for p in (*PERSONAL, "Library", "Applications")} and not first.startswith(".")


def young_project(repo, cutoff):
    # Worktree .git files can point to a separate gitdir. Reflogs and index are activity signals.
    raw = os.fsdecode(git(repo, "rev-parse", "--absolute-git-dir")).rstrip("\n")
    gitdir = Path(raw)
    for path in (repo, gitdir / "index", gitdir / "HEAD", gitdir / "logs/HEAD"):
        try:
            if path.stat().st_mtime >= cutoff:
                return True
        except FileNotFoundError:
            continue
    return False


@dataclass
class Item:
    path: Path
    snapshot: tuple
    kind: str
    source: object = None
    origin: object = None

    @property
    def bytes(self):
        return self.snapshot[5]


@dataclass
class Group:
    path: Path
    label: str
    scope: Path
    family: str
    repo: object = None
    items: list = field(default_factory=list)

    @property
    def bytes(self):
        return sum(i.bytes for i in self.items)


@dataclass
class Review:
    path: Path
    bytes: int
    reason: str
    details: list = field(default_factory=list)


# Cache locations and formats have separate rules. A directory's name alone never
# authorizes moving its contents. Moving individual entries also preserves new siblings.
NPM = re.compile(r"([0-9a-f]{2})/([0-9a-f]{2})/([0-9a-f]{124})")
GO = re.compile(r"([0-9a-f]{2})/([0-9a-f]{64})-d")
WHEEL = re.compile(r"(?:[a-f0-9]{2}/){3}[a-f0-9]{50}/[\w.+]+-[\w.+!]+-(?:[\w.]+-){2,3}[\w.]+\.whl")
BOTTLE = re.compile(r"[0-9a-f]{64}--([a-zA-Z0-9_+@.-]+)\.bottle(?:\.\d+)?\.tar\.gz")
NODE = re.compile(r"(?:bin|src)/(node-v\d+\.\d+\.\d+(?:-[A-Za-z0-9_.-]+)?)/\1\.tar\.(?:gz|xz|bz2)")
PYTHON = re.compile(r"(Python-\d+\.\d+\.\d+(?:(?:a|b|rc)\d+)?)\.(?:tgz|tar\.(?:gz|xz|bz2))")
RUBY = re.compile(r"(ruby-\d+\.\d+\.\d+(?:-[A-Za-z0-9.]+)?)\.tar\.(?:gz|xz|bz2)")
PYC = re.compile(r"(.+)\.(?:cpython-\d+t?|pypy\d+)(?:\.opt-[12])?\.pyc")
WEBPACK = re.compile(r"(?:index|\d+)\.pack(?:\.(?:gz|br))?")


def cache_kind(family, rel):
    if family == "npm" and NPM.fullmatch(rel):
        return "sha512", rel.replace("/", "")
    if family == "Go":
        m = GO.fullmatch(rel)
        if m and m[2].startswith(m[1]):
            return "sha256", m[2]
    if family == "Homebrew" and BOTTLE.fullmatch(rel):
        return "bottle", None
    if family == "pip" and WHEEL.fullmatch(rel):
        return "wheel", None
    rules = {"nvm": NODE, "pyenv": PYTHON, "rbenv": RUBY}
    if family in rules:
        m = rules[family].fullmatch(rel)
        if m:
            return "archive", m[1]
    return None


def cache_roots(home):
    return [(home / rel, family, label) for rel, family, label in (
        (".npm/_cacache/content-v2/sha512", "npm", "public npm package downloads"),
        ("Library/Caches/go-build", "Go", "Go build cache"),
        (".cache/go-build", "Go", "Go build cache"),
        ("Library/Caches/Homebrew/downloads", "Homebrew", "Homebrew bottle downloads"),
        ("Library/Caches/pip/wheels", "pip", "pip wheels built from public PyPI archives"),
        (".cache/pip/wheels", "pip", "pip wheels built from public PyPI archives"),
        (".nvm/.cache", "nvm", "Node installer archives"),
        (".pyenv/cache", "pyenv", "Python installer archives"),
        (".rbenv/cache", "rbenv", "Ruby installer archives"),
        (".rbenv/plugins/ruby-build/cache", "rbenv", "Ruby installer archives"),
    )]


def public_wheel(path):
    try:
        record = json.loads(read_small(path.parent / "origin.json", 32768))
        url = urlsplit(record["url"])
        digest = record["archive_info"]["hashes"]["sha256"]
        return bool(url.scheme == "https" and url.hostname == "files.pythonhosted.org"
                    and url.path.startswith("/packages/") and re.fullmatch("[0-9a-f]{64}", digest))
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return False


NPM_REQUEST = re.compile(r"make-fetch-happen:request-cache:https://registry\.npmjs\.org/"
                         r"([a-z0-9][a-z0-9._-]*)/-/\1-[0-9][A-Za-z0-9.+_~-]*\.tgz")


def npm_origin(path, index, cutoff):
    """Accept an intact current cache record for an unscoped public registry tarball."""
    if path.lstat().st_mtime >= cutoff:
        return None
    lines = read_small(path, 4 * 1024 * 1024).splitlines()
    if not lines:
        return None
    checksum, sep, raw = lines[-1].partition(b"\t")
    if not sep or hashlib.sha1(raw).hexdigest().encode() != checksum:
        return None
    try:
        row = json.loads(raw)
        key, integrity, meta = row["key"], row["integrity"], row["metadata"]
        if not NPM_REQUEST.fullmatch(key) or meta.get("url") != key.split("request-cache:", 1)[1]:
            return None
        if hashlib.sha256(key.encode()).hexdigest() != "".join(path.relative_to(index).parts):
            return None
        req = {h.lower() for h in meta.get("reqHeaders", {})}
        policy = {v.strip().lower() for v in meta["resHeaders"]["cache-control"].split(",")}
        if (not 0 < row["time"] < cutoff * 1000 or req & {"authorization", "cookie"}
                or "public" not in policy or policy & {"private", "no-store"}
                or not integrity.startswith("sha512-")):
            return None
        digest = base64.b64decode(integrity[7:], validate=True)
        return digest.hex() if len(digest) == 64 else None
    except (ValueError, TypeError, KeyError, AttributeError):
        return None


def npm_origins(root, inv):
    index = root.parents[1] / "index-v5"
    found = {}
    if real_dir(index):
        for path, s in walk(index, inv.notes):
            if stat.S_ISREG(s.st_mode) and re.fullmatch(r"[0-9a-f]{60}", path.name):
                try:
                    digest = npm_origin(path, index, inv.cutoff)
                    if digest:
                        found[digest] = path
                except (OSError, ValueError) as e:
                    inv.notes.add(path, str(e))
    return found


def repository_ancestor(path, home):
    while path.is_relative_to(home):
        if os.path.lexists(path / ".git"):
            return True
        path = path.parent
    return False


class Inventory:
    def __init__(self, home, days):
        self.home = home
        self.cutoff = time.time() - days * DAY
        self.dev = home.stat().st_dev
        self.notes = Notes()
        self.groups = {}
        self.review = {}
        self.flags = []
        self.referenced = set()
        self.launch_roots = []

    def add_item(self, base, label, scope, family, path, s, kind, source=None, repo=None, origin=None):
        if not regular_owned(s, self.dev) or last_activity(s) >= self.cutoff:
            return
        group = self.groups.setdefault(base, Group(base, label, scope, family, repo))
        group.items.append(Item(path, sig(s), kind, source, origin))

    def add_review(self, path, reason, always=False):
        if path in self.review or not path.parent.is_dir():
            return
        total, latest = tree_info(path, self.notes)
        if latest and (always or latest < self.cutoff):
            self.review[path] = Review(path, total, reason)

    def review_old_files(self, base, reason, exclude=()):
        files = [(p, s.st_size) for p, s in walk(base, self.notes, lambda p, s: p in exclude)
                 if stat.S_ISREG(s.st_mode) and last_activity(s) < self.cutoff]
        if files:
            self.review[base] = Review(base, sum(n for _, n in files), reason + " · " + file_count(len(files)), files)

    def caches(self):
        for base, family, label in cache_roots(self.home):
            if not real_dir(base):
                continue
            if repository_ancestor(base, self.home):
                self.add_review(base, "cache inside a Git worktree · protected")
                continue
            stale = []
            for path, s in walk(base, self.notes):
                if not stat.S_ISREG(s.st_mode):
                    continue
                if s.st_mode & 0o111 and path.suffix.lower() in (".sh", ".command", ".dylib"):
                    self.flags.append((path, "executable in a cache intended for downloaded or generated objects"))
                    self.referenced.add(path)
                if last_activity(s) < self.cutoff:
                    stale.append((path, s))
            origins = npm_origins(base, self) if stale and family == "npm" else {}
            protected = []
            for path, s in stale:
                match = cache_kind(family, path.relative_to(base).as_posix())
                if (match and regular_owned(s, self.dev)
                        and (family != "npm" or match[1] in origins)
                        and (match[0] != "wheel" or public_wheel(path))):
                    self.add_item(base, label, base, family, path, s, *match, origin=origins.get(match[1]))
                else:
                    protected.append((path, s.st_size))
            if protected:
                self.review[base] = Review(base, sum(n for _, n in protected),
                                           "other old cache contents · origin, format, or ownership unverified", protected)

    def personal(self):
        for name in PERSONAL:
            base = self.home / name
            if real_dir(base):
                self.review_old_files(base, "protected personal files")

    def projects(self, roots):
        seen = set()
        skip = {".git", ".hg", ".svn", "node_modules", "vendor", "Pods", "target",
                ".venv", "venv", ".build", ".next", ".gradle", "__pycache__"}
        for root in roots:
            if not root.is_relative_to(self.home) or not real_dir(root) or root == self.home:
                self.notes.add(root, "project root must be a real directory inside your home")
                continue
            def prune(p, s):
                return (p != root and (p.name.startswith(".") or p.name in skip
                                       or p.suffix in (".app", ".bundle", ".photoslibrary")))
            for path, s in walk(root, self.notes, prune):
                if not stat.S_ISDIR(s.st_mode) or path in seen:
                    continue
                dotgit = path / ".git"
                if not (dotgit.is_file() or dotgit.is_dir()) or dotgit.is_symlink():
                    continue
                seen.add(path)
                try:
                    self.project(path)
                except (OSError, ValueError, subprocess.TimeoutExpired) as e:
                    self.notes.add(path, str(e))

    def project(self, repo):
        ignored = git_paths(repo, "ls-files", "-z", "--others", "--ignored",
                            "--exclude-standard", "--directory")
        if not ignored:
            return
        tracked = git_paths(repo, "ls-files", "-z", "--cached")
        can_clean = is_project_area(repo, self.home) and not young_project(repo, self.cutoff)
        for rel in sorted(ignored):
            path = repo / rel
            if (not rel or Path(rel).is_absolute() or ".." in Path(rel).parts
                    or path.is_symlink() or path.parent.resolve() != path.parent):
                continue
            # Index files, submodules and tracked descendants take precedence over ignore rules.
            if rel in tracked:
                continue
            total, latest = 0, 0
            added = defaultdict(list)
            for p, s in walk(path, self.notes):
                latest = max(latest, last_activity(s))
                if not stat.S_ISREG(s.st_mode):
                    continue
                total += s.st_size
                if not can_clean or not regular_owned(s, self.dev) or last_activity(s) >= self.cutoff:
                    continue
                hit = project_kind(p, repo, tracked, self.cutoff)
                if hit:
                    base, kind, source = hit
                    added[base].append((p, s, kind, source))
            for base, hits in added.items():
                for p, s, kind, source in hits:
                    self.add_item(base, "Git-ignored " + ("Python bytecode" if kind == "pyc" else "webpack cache"),
                                  repo, "project", p, s, kind, source, repo)
            if latest and latest < self.cutoff:
                selected_bytes = sum(s.st_size for hits in added.values() for _, s, _, _ in hits)
                if not added or total > selected_bytes:
                    self.review[path] = Review(path, total - selected_bytes,
                                               "other Git-ignored content · may contain personal or project data")


def project_kind(path, repo, tracked, cutoff):
    rel = path.relative_to(repo)
    if rel.as_posix() in tracked or any(p == ".git" for p in rel.parts):
        return None
    m = PYC.fullmatch(path.name)
    if m and path.parent.name == "__pycache__":
        source = path.parent.parent / (m[1] + ".py")
        if source.relative_to(repo).as_posix() in tracked:
            try:
                s = source.lstat()
                if stat.S_ISREG(s.st_mode) and last_activity(s) < cutoff:
                    return path.parent, "pyc", source
            except FileNotFoundError:
                pass
    # Only recipe-generated webpack packs in a tracked Node project qualify.
    if (WEBPACK.fullmatch(path.name) and not path.name.endswith(".br")
            and path.parent.parent.name == "webpack"
            and path.parent.parent.parent.name == "cache"
            and path.parent.parent.parent.parent.name == ".next"
            and re.fullmatch(r"(?:client|server|edge-server)-(?:production|development)", path.parent.name)):
        root = path.parent.parents[3]
        manifest = root / "package.json"
        if manifest.relative_to(repo).as_posix() in tracked and not manifest.is_symlink():
            return path.parent, "webpack", manifest
    return None


BUNDLE_ID = re.compile(r"[A-Za-z][A-Za-z0-9-]+(?:\.[A-Za-z0-9_-]+)+")


def app_last_use(path):
    try:
        proc = subprocess.run(["/usr/bin/mdls", "-raw", "-name", "kMDItemLastUsedDate", str(path)],
                              stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=3)
        if not proc.returncode:
            return datetime.datetime.strptime(proc.stdout.decode().strip(), "%Y-%m-%d %H:%M:%S %z")
    except (OSError, ValueError, subprocess.TimeoutExpired):
        pass
    return None


def installed_ids(app_roots, inv):
    ids = set()
    for base in app_roots:
        if not real_dir(base):
            continue
        def prune(p, s):
            if p.suffix.lower() != ".app" or not stat.S_ISDIR(s.st_mode):
                return p.name.startswith(".")
            info = p / "Contents/Info.plist"
            try:
                data = plistlib.loads(read_small(info, 4 * 1024 * 1024))
                bundle = data.get("CFBundleIdentifier") if isinstance(data, dict) else None
                if isinstance(bundle, str):
                    ids.add(bundle.casefold())
            except (OSError, ValueError, ExpatError, plistlib.InvalidFileException):
                inv.notes.add(info, "could not read app identity")
            if not p.is_relative_to(Path("/System")) and s.st_mtime < inv.cutoff:
                used = app_last_use(p)
                if used and used.timestamp() < inv.cutoff:
                    inv.add_review(p, f"application · last use recorded by Spotlight on {used.date()}", True)
            return True
        for _ in walk(base, inv.notes, prune):
            pass
    return ids


def application_data(inv, app_roots):
    ids = installed_ids(app_roots, inv)
    locations = ("Library/Caches", ".cache", "Library/Application Support", "Library/Containers",
                 "Library/Saved Application State", "Library/Preferences", "Library/HTTPStorages")
    known = {p for p, _, _ in cache_roots(inv.home)}
    for location in locations:
        base = inv.home / location
        if not real_dir(base):
            continue
        for p, s in entries(base, inv.notes):
            if p.name.startswith(".") or not (stat.S_ISREG(s.st_mode) or stat.S_ISDIR(s.st_mode)):
                continue
            bundle = re.sub(r"(?:\.savedState|\.plist)$", "", p.name).casefold()
            if p in known:
                continue
            possible_leftover = (BUNDLE_ID.fullmatch(bundle) and not bundle.startswith("com.apple.")
                                 and not any(bundle == i or bundle.startswith(i + ".") for i in ids))
            if location in ("Library/Caches", ".cache"):
                reason = ("possible app leftover · old cache files with no matching installed app ID"
                          if possible_leftover else "other old application cache files · contents unverified")
                inv.review_old_files(p, reason, exclude=known)
            elif possible_leftover:
                inv.add_review(p, "possible app leftover · no matching bundle ID in standard Applications folders")


def runtime_versions(inv):
    definitions = [
        (".nvm", "NVM_DIR", "versions/node", "nvm"), (".rbenv", "RBENV_ROOT", "versions", "rbenv"),
        (".pyenv", "PYENV_ROOT", "versions", "pyenv"), (".nodenv", "NODENV_ROOT", "versions", "nodenv"),
        (".rustup", "RUSTUP_HOME", "toolchains", "rustup"), (".asdf", "ASDF_DATA_DIR", "installs/*", "asdf"),
        (".local/share/mise", "MISE_DATA_DIR", "installs/*", "mise"),
        ("Library/Application Support/fnm", "FNM_DIR", "node-versions", "fnm"),
        (".local/share/fnm", "", "node-versions", "fnm")]
    for default, env, sub, manager in definitions:
        roots = {inv.home / default}
        if env and os.environ.get(env):
            roots.add(Path(os.environ[env]).expanduser())
        for root in sorted(roots):
            if not root.is_relative_to(inv.home) or root == inv.home or not real_dir(root):
                continue
            base = root / sub.rstrip("/*")
            if not real_dir(base):
                if root == inv.home / default:
                    inv.add_review(root, f"old {manager} manager files · may include shims or configuration")
                continue
            parents = ([p for p, s in entries(base, inv.notes) if stat.S_ISDIR(s.st_mode)]
                       if sub.endswith("/*") else [base])
            for parent in parents:
                for p, s in entries(parent, inv.notes):
                    if stat.S_ISDIR(s.st_mode):
                        inv.add_review(p, f"{manager} runtime · projects or shell defaults may pin this version")


BREW_DATE = re.compile(rb"""(?m)^\s*(deprecate|disable)!\s+date:\s*["'](\d{4}-\d{2}-\d{2})["']""")


def brew_status(row, today):
    for action, state in (("disable", "disabled"), ("deprecate", "deprecated")):
        args = row.get(action + "_args")
        date = (args.get(":date") or args.get("date")) if isinstance(args, dict) else None
        date = date or row.get("disable_date" if state == "disabled" else "deprecation_date")
        if isinstance(date, str) and re.fullmatch(r"\d{4}-\d{2}-\d{2}", date):
            if date <= today:
                return state
        elif row.get(state) is True:
            return state
    return None


def cached_brew_status(inv, today):
    flags = {}
    base = inv.home / "Library/Caches/Homebrew/api"
    if not real_dir(base):
        return flags
    modern = sorted((p for p, s in entries(base / "internal", inv.notes)
                     if stat.S_ISREG(s.st_mode) and p.match("packages.*.jws.json")),
                    key=lambda p: p.stat().st_mtime, reverse=True)
    catalogs = [(modern[0], None)] if modern else [(base / "formula.jws.json", "formulae"),
                                                    (base / "cask.jws.json", "casks")]
    for path, kind in catalogs:
        if not path.exists():
            continue
        try:
            envelope = json.loads(read_small(path, 96 * 1024 * 1024))
            data = json.loads(envelope["payload"])
            catalogs_by_kind = ({kind: {r.get("name") if kind == "formulae" else r.get("token"): r
                                         for r in data if isinstance(r, dict)}} if kind else data)
            for key in ("formulae", "casks"):
                for name, row in catalogs_by_kind.get(key, {}).items():
                    state = brew_status(row, today)
                    if state:
                        flags[key, name] = state
        except (OSError, ValueError, TypeError, KeyError, AttributeError):
            inv.notes.add(path, "could not read the cached Homebrew catalog")
    return flags


def homebrew(inv, prefixes):
    """Offline inventory from installed receipts and recipes. Never invoke brew or uninstall."""
    today = datetime.date.today().isoformat()
    states = cached_brew_status(inv, today)
    for prefix in prefixes:
        racks = prefix / "Cellar"
        required, records = set(), []
        if not real_dir(racks):
            continue
        casks = prefix / "Caskroom"
        if real_dir(casks):
            for cask, s in entries(casks, inv.notes):
                if not stat.S_ISDIR(s.st_mode):
                    continue
                metadata = cask / ".metadata"
                if not real_dir(metadata):
                    continue
                manifests = sorted(metadata.glob("*/*/Casks/*.json"))
                if not manifests:
                    continue
                try:
                    info = json.loads(read_small(manifests[-1], 8 * 1024 * 1024))
                    deps = (info.get("depends_on") or {}).get("formula") or []
                    required.update(n.split("/")[-1] for n in deps if isinstance(n, str))
                    state = states.get(("casks", cask.name)) if info.get("tap") == "homebrew/cask" else None
                    if state:
                        inv.add_review(cask, f"Homebrew cask marked {state} in the local catalog", True)
                    elif brew_status(info, today):
                        inv.add_review(cask, f"Homebrew cask recorded as {brew_status(info, today)} in installed metadata", True)
                except (OSError, ValueError, AttributeError, TypeError):
                    inv.notes.add(cask, "could not read installed cask metadata")
        for rack, s in entries(racks, inv.notes):
            if not stat.S_ISDIR(s.st_mode):
                continue
            for keg, ks in entries(rack, inv.notes):
                if not stat.S_ISDIR(ks.st_mode):
                    continue
                try:
                    rec = json.loads(read_small(keg / "INSTALL_RECEIPT.json", 4 * 1024 * 1024))
                    for dep in rec.get("runtime_dependencies", []):
                        name = dep.get("full_name", dep.get("name", ""))
                        if isinstance(name, str):
                            required.add(name.split("/")[-1])
                    flagged = None
                    recipe = keg / ".brew" / (rack.name + ".rb")
                    if recipe.exists():
                        for action, date in BREW_DATE.findall(read_small(recipe, 2 * 1024 * 1024)):
                            if date.decode() <= today:
                                flag = "deprecation" if action == b"deprecate" else "disable"
                                flagged = f"Homebrew recipe contains a {flag} declaration dated {date.decode()}"
                    if (rec.get("source") or {}).get("tap") == "homebrew/core":
                        state = states.get(("formulae", rack.name))
                        if state:
                            flagged = f"Homebrew formula marked {state} in the local catalog"
                    dependency = (rec.get("installed_on_request") is False and
                                  rec.get("installed_as_dependency") is not False)
                    records.append((rack.name, keg, dependency, flagged))
                except (OSError, ValueError, AttributeError, TypeError):
                    inv.notes.add(keg, "could not read installed Homebrew metadata")
        for name, keg, dependency, flagged in records:
            if flagged:
                inv.add_review(keg, flagged, True)
            elif dependency and name not in required and not (prefix / "var/homebrew/pinned" / name).is_symlink():
                inv.add_review(keg, "not directly requested · no dependent in the inspected receipts", True)


def suspicious_launch_items(inv, roots):
    """Static hints only. Do not start, unload, delete or print the arguments of a launch item."""
    inv.launch_roots = roots
    temp_dirs = ("/tmp", "/private/tmp", "/var/tmp", "/private/var/tmp",
                 "/var/folders", "/private/var/folders")
    watched = [Path(p) for p in temp_dirs] + [inv.home / p for p in ("Downloads", "Library/Caches", ".cache")]
    for base in roots:
        if not real_dir(base):
            continue
        for path, s in entries(base, inv.notes):
            if path.suffix != ".plist" or not stat.S_ISREG(s.st_mode):
                continue
            try:
                info = plistlib.loads(read_small(path, 1024 * 1024))
                if not isinstance(info, dict):
                    raise ValueError()
            except (OSError, ValueError, ExpatError, plistlib.InvalidFileException):
                inv.notes.add(path, "could not inspect launch item")
                continue
            args = info.get("ProgramArguments", [])
            if not isinstance(args, list) or not all(isinstance(v, str) for v in args):
                args = []
            program = info.get("Program") or (args[0] if args else "")
            if not isinstance(program, str):
                continue
            refs = [Path(os.path.normpath(v)) for v in [program] + args if v.startswith("/")]
            inv.referenced.update(refs)
            odd = next((p for p in refs if any(p.is_relative_to(d) for d in watched)), None)
            reasons = []
            if odd:
                reasons.append("launch item references a temporary, cache, or Downloads path " + display(odd, inv.home))
            shell = Path(program).name in ("sh", "bash", "zsh", "dash", "ksh")
            if shell and "-c" in args:
                command = " ".join(args[args.index("-c") + 1:])
                if re.search(r"\b(curl|wget)\b", command) and re.search(r"\|\s*(?:/bin/)?(?:ba|z)?sh\b", command):
                    reasons.append("launch item downloads content and pipes it into a shell")
            if reasons:
                inv.flags.append((path, " · ".join(reasons)))
                inv.referenced.add(path)


def file_activity():
    """Require a successful open-file snapshot; paths cover cwd and executables, too."""
    run = subprocess.run(["/usr/sbin/lsof", "-nP", "-F0pcfDin"], stdout=subprocess.PIPE,
                         stderr=subprocess.PIPE, stdin=subprocess.DEVNULL, timeout=45)
    if run.returncode or run.stderr or not run.stdout.startswith(b"p"):
        raise ValueError("open-file inventory was incomplete")
    paths, inodes, commands = set(), set(), set()
    mine = str(os.getpid()).encode()
    pid, dev = None, None
    for field_ in run.stdout.split(b"\0"):
        f = field_.lstrip(b"\n")
        if not f:
            continue
        k, v = f[:1], f[1:]
        if k == b"p":
            pid, dev = v, None
        elif pid == mine:
            continue
        elif k == b"c":
            commands.add(os.fsdecode(v).lower())
        elif k == b"f":
            dev = None
        elif k == b"D":
            dev = int(v, 16)
        elif k == b"i" and dev is not None and v.isdigit():
            inodes.add((dev, int(v)))
        elif k == b"n" and v.startswith(b"/"):
            paths.add(normalized(os.fsdecode(v)))
    if not paths or not inodes or not commands:
        raise ValueError("open-file inventory was empty")
    return sorted(paths), inodes, commands


PRODUCERS = {
    "npm": r"npm(?: .*)?|npx|pnpm|yarn(?:pkg)?|pacote",
    "Homebrew": r"brew(?:\.rb)?|Homebrew",
    "Go": r"go|gopls|compile|link|gofmt",
    "pip": r"pip(?:[0-9.]*)?|pipx|uv",
    "nvm": r"nvm|node-build", "pyenv": r"pyenv|python-build",
    "rbenv": r"rbenv|ruby-build", "project": r"webpack|next(?:-server)?",
}


class Busy(ValueError):
    pass


class Activity:
    def __init__(self, inv):
        self.inv = inv
        self.refresh()

    def refresh(self):
        self.checked = None
        self.problem = ""
        try:
            self.paths, self.inodes, self.commands = file_activity()
        except (OSError, ValueError, subprocess.TimeoutExpired) as e:
            self.problem = f"could not verify open files ({e})"
        self.when = time.monotonic()

    def require_idle(self, group):
        if time.monotonic() - self.when > 2:
            self.refresh()
        if self.checked is not group:
            self.reason = self.block(group)
            self.checked = group
        if self.reason:
            raise Busy(self.reason)

    def block(self, group):
        if self.problem:
            return self.problem
        scope = normalized(group.scope)
        prefix = scope.rstrip("/") + "/"
        idx = bisect.bisect_left(self.paths, prefix)
        if scope in self.paths or (idx < len(self.paths) and self.paths[idx].startswith(prefix)):
            return "a process has this cache or project open"
        if any(i.snapshot[:2] in self.inodes for i in group.items):
            return "a listed file is open"
        producer = next((c for c in sorted(self.commands) if re.fullmatch(PRODUCERS[group.family], c, re.I)), None)
        if producer:
            return f"related tool is running ({plain(producer)})"
        for ref in self.inv.referenced:
            if ref == group.scope or ref.is_relative_to(group.scope) or group.scope.is_relative_to(ref):
                return "a launch item references this location"
        return ""


def valid_contents(f, item):
    """Verify the object from its open descriptor. Never unpack or execute scanned content."""
    if item.kind in ("sha256", "sha512"):
        digest = hashlib.new(item.kind)
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            digest.update(chunk)
        return digest.hexdigest() == item.source
    if item.kind == "pyc":
        header = f.read(17)
        if len(header) != 17 or header[2:4] != b"\r\n" or header[16] & 0x7f != ord("c"):
            return False
        flags = int.from_bytes(header[4:8], "little")
        if flags == 0:
            src = item.source.lstat()
            return (int.from_bytes(header[8:12], "little") == int(src.st_mtime) & 0xffffffff
                    and int.from_bytes(header[12:16], "little") == src.st_size & 0xffffffff)
        return flags in (1, 3)
    if item.kind == "webpack":
        if item.path.suffix == ".gz":
            with gzip.GzipFile(fileobj=f) as packed:
                return packed.read(4) == b"wpc\x01"
        return f.read(4) == b"wpc\x01"
    if item.kind == "wheel":
        if not public_wheel(item.path):
            return False
        dist, version = item.path.name.split("-")[:2]
        prefix = f"{dist}-{version}.dist-info/"
        with zipfile.ZipFile(f) as wheel:
            return all(prefix + name in wheel.NameToInfo for name in ("WHEEL", "RECORD", "METADATA"))
    if item.kind not in ("bottle", "archive"):
        return False
    opener = {".gz": gzip.open, ".tgz": gzip.open, ".xz": lzma.open, ".bz2": bz2.open}
    with opener[item.path.suffix](f, "rb") as packed:
        for _ in range(4):
            member = tarfile.TarInfo.frombuf(packed.read(512), "utf-8", "surrogateescape")
            if member.type not in (tarfile.XHDTYPE, tarfile.XGLTYPE, tarfile.GNUTYPE_LONGNAME):
                break
            if not 0 <= member.size <= 65536:
                return False
            packed.read(((member.size + 511) // 512) * 512)
    parts = Path(member.name).parts
    if not parts or not (member.isfile() or member.isdir()) or ".." in parts:
        return False
    if item.kind == "archive":
        return parts[0] == item.source
    # Homebrew bottles contain a formula/version tree in a gzip-compressed tar.
    name = item.path.name.split("--", 1)[1]
    return (len(parts) >= 2 and bool(re.fullmatch(r"[A-Za-z0-9+@_.-]+", parts[0]))
            and name.startswith(parts[0] + "--" + parts[1] + "."))


@contextlib.contextmanager
def directory(path, home, create=False):
    """Pin each directory by fd, reject links, shared writers, and mount changes."""
    rel = path.relative_to(home)
    if ".." in rel.parts:
        raise ValueError("invalid path")
    fd = os.open(home, DIR)
    try:
        dev = os.fstat(fd).st_dev
        for part in (None, *rel.parts):
            if part is not None:
                if create:
                    try:
                        os.mkdir(part, 0o700, dir_fd=fd)
                    except FileExistsError:
                        pass
                child = os.open(part, DIR, dir_fd=fd)
                os.close(fd)
                fd = child
            s = os.fstat(fd)
            if s.st_uid != os.getuid() or s.st_dev != dev or s.st_mode & 0o022 or s.st_flags & DATALESS:
                raise ValueError("directory ownership, permissions, or volume changed")
        yield fd
    finally:
        os.close(fd)


def rename_exclusive(src_dir, name, dst_dir):
    fn = ctypes.CDLL(None, use_errno=True).renameatx_np
    fn.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint]
    fn.restype = ctypes.c_int
    raw = os.fsencode(name)
    if fn(src_dir, raw, dst_dir, raw, 4):  # Darwin RENAME_EXCL
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error), name)


def only_our_handle(path):
    # An open descriptor in this process must be visible as a positive control.
    # Ask libproc again for this exact file immediately before its rename.
    fn = ctypes.CDLL("/usr/lib/libproc.dylib", use_errno=True).proc_listpidspath
    fn.argtypes = [ctypes.c_uint32, ctypes.c_uint32, ctypes.c_char_p, ctypes.c_uint32,
                   ctypes.c_void_p, ctypes.c_int]
    fn.restype = ctypes.c_int
    pids = (ctypes.c_int * 8)()
    used = fn(1, 0, os.fsencode(path), 0, pids, ctypes.sizeof(pids))  # PROC_ALL_PIDS
    return used == ctypes.sizeof(ctypes.c_int) and pids[0] == os.getpid()


class Trash:
    def __init__(self, home):
        self.home = home
        self.session = None

    def destination(self, path):
        if self.session is None:
            base = self.home / ".Trash"
            name = "HD Janitor " + time.strftime("%Y-%m-%d %H.%M.%S ") + secrets.token_hex(4)
            with directory(base, self.home, create=True) as fd:
                if os.fstat(fd).st_mode & 0o077:
                    raise ValueError("Trash is accessible to other users")
                os.mkdir(name, 0o700, dir_fd=fd)
            self.session = base / name
        return self.session / path.parent.relative_to(self.home)


def verify_project_item(group, item, inv):
    repo = group.repo
    if not real_dir(repo) or not is_project_area(repo, inv.home) or young_project(repo, inv.cutoff):
        raise ValueError("project is recent or its location changed")
    rel = item.path.relative_to(repo).as_posix()
    source = item.source.relative_to(repo).as_posix()
    tracked = git_paths(repo, "ls-files", "-z", "--cached", "--", rel, source)
    ignored = git_paths(repo, "ls-files", "-z", "--others", "--ignored", "--exclude-standard", "--", rel)
    if rel not in ignored or project_kind(item.path, repo, tracked, inv.cutoff) != (group.path, item.kind, item.source):
        raise ValueError("Git or the source file no longer qualifies")


def move_item(item, group, inv, activity, trash):
    activity.require_idle(group)
    if group.repo is None:
        allowed = any(group.path == root and group.family == family for root, family, _ in cache_roots(inv.home))
        if (not allowed or repository_ancestor(item.path.parent, inv.home)
                or cache_kind(group.family, item.path.relative_to(group.path).as_posix()) != (item.kind, item.source)):
            raise ValueError("unrecognized cache location")
        if group.family == "npm":
            index = group.path.parents[1] / "index-v5"
            if (not item.origin or not real_dir(item.origin.parent)
                    or npm_origin(item.origin, index, inv.cutoff) != item.source):
                raise ValueError("could not confirm the public npm download record")

    with directory(item.path.parent, inv.home) as src:
        # NOFOLLOW and NONBLOCK also protect against replacement with a symlink or FIFO.
        with os.fdopen(os.open(item.path.name, READ, dir_fd=src), "rb") as f:
            s = os.fstat(f.fileno())
            if sig(s) != item.snapshot or not regular_owned(s, inv.dev) or last_activity(s) >= inv.cutoff:
                raise ValueError("changed or recently used since the scan")
            if not valid_contents(f, item):
                raise ValueError("content does not match the cache format")
            # Reading the header or digest may update atime. The fingerprint covers
            # ctime, mtime, identity, mode, ownership, size, link count and file flags.
            activity.require_idle(group)
            if group.repo:
                verify_project_item(group, item, inv)
            if not only_our_handle(item.path):
                raise ValueError("file is open elsewhere or its handles could not be verified")
            destination = trash.destination(item.path)
            with directory(destination, inv.home, create=True) as dst:
                if sig(os.stat(item.path.name, dir_fd=src, follow_symlinks=False)) != item.snapshot:
                    raise ValueError("changed during verification")
                rename_exclusive(src, item.path.name, dst)
                moved = os.stat(item.path.name, dir_fd=dst, follow_symlinks=False)
                if (moved.st_dev, moved.st_ino) != (s.st_dev, s.st_ino):
                    # A concurrent replacement raced the rename. Restore without overwriting.
                    try:
                        rename_exclusive(dst, item.path.name, src)
                    except OSError as e:
                        raise RuntimeError(f"concurrent replacement needs recovery from {destination / item.path.name}") from e
                    raise ValueError("concurrent replacement returned to its original directory")


def apply_selection(inv, selected):
    trash = Trash(inv.home)
    nbytes = count = skipped = 0
    if inv.launch_roots:
        suspicious_launch_items(inv, inv.launch_roots)
    activity = Activity(inv)
    errors = (OSError, ValueError, EOFError, zlib.error, lzma.LZMAError, tarfile.TarError, zipfile.BadZipFile, subprocess.TimeoutExpired)
    tick = time.monotonic()
    for group in selected:
        for index, item in enumerate(group.items):
            try:
                if sys.stderr.isatty() and time.monotonic() - tick > 5:
                    print(f"  Checking {display(group.path, inv.home)} ({index+1}/{len(group.items)})…", file=sys.stderr)
                    tick = time.monotonic()
                move_item(item, group, inv, activity, trash)
                count += 1
                nbytes += item.bytes
            except Busy as e:
                skipped += len(group.items) - index
                print(f"  Kept remaining files in {display(group.path, inv.home)} · {plain(e)}")
                break
            except errors as e:
                skipped += 1
                print(f"  Kept {display(item.path, inv.home)} · {plain(e)}")
    print(f"Moved {file_count(count)} ({size(nbytes)}) to Trash.")
    if skipped:
        print(f"Kept {file_count(skipped)} from your selection.")
    if trash.session is not None:
        print("Recovery folder  " + display(trash.session, inv.home))
        print("Paths inside this folder mirror your home. Move a file back to its matching path to restore it.")
        print("Disk space is released when you empty Trash in Finder.")
    return 1 if skipped else 0


def pick(text, count):
    if text == "all":
        return list(range(count))
    selected = set()
    for part in text.split(","):
        match = re.fullmatch(r"(\d+)(?:\s*-\s*(\d+))?", part.strip())
        if not match:
            raise ValueError("enter numbers, ranges, or all")
        a, b = int(match[1]), int(match[2] or match[1])
        if not 1 <= a <= b <= count:
            raise ValueError("choose only numbers shown in the selectable list")
        selected.update(range(a - 1, b))
    return sorted(selected)


def show_group(group, home):
    print(f"{size(group.bytes):>11}  {display(group.path, home)}  ({file_count(len(group.items))} · {group.label})")


def details(files, home):
    for p, n in sorted(files, key=lambda pair: (-pair[1], pair[0])):
        print(f"        {size(n):>11}  {display(p, home)}")


def report(inv, verbose):
    eligible, held = [], []
    if inv.groups:
        activity = Activity(inv)
        for group in sorted(inv.groups.values(), key=lambda g: (-g.bytes, g.path)):
            reason = activity.block(group)
            if reason:
                held.append(Review(group.path, group.bytes, reason, [(i.path, i.bytes) for i in group.items]))
            else:
                eligible.append(group)
    print("\nSELECTABLE CACHE FILES  ·  grouped by directory, largest first")
    if not eligible:
        print("  No eligible files.")
    for idx, group in enumerate(eligible, 1):
        print(f"  [{idx}] ", end="")
        show_group(group, inv.home)
        if verbose:
            details([(i.path, i.bytes) for i in group.items], inv.home)
    print(f"  Total  {size(sum(g.bytes for g in eligible))} in {file_count(sum(len(g.items) for g in eligible))}")
    findings = sorted([*inv.review.values(), *held], key=lambda r: (-r.bytes, r.path))
    print("\nPROTECTED / REVIEW ONLY")
    if not findings:
        print("  No findings in the inspected locations.")
    for r in findings:
        print(f"  {size(r.bytes):>11}  {display(r.path, inv.home)}  ·  {plain(r.reason)}")
        if verbose and r.details:
            details(r.details, inv.home)
    print("\nPOSSIBLE MALWARE  ·  static launch-item and cache checks")
    for path, reason in inv.flags:
        print(f"  FLAG  {display(path, inv.home)}  ·  {plain(reason)}")
    if not inv.flags:
        print("  No indicators found by these checks.")
    if inv.notes.messages:
        print("\nSCAN NOTES  ·  some coverage was unavailable")
        for (path, why) in inv.notes.messages:
            print(f"  {display(Path(path), inv.home)}  ·  {plain(why)}")
    return eligible


def interact(inv, eligible):
    while True:
        try:
            text = input("\nSelect groups (all, 1,3-5, show 2, or q to quit) > ").strip().lower()
            if not text or text in ("q", "quit"):
                print("Cancelled. Nothing moved.")
                return 0
            inspect = text.startswith("show ")
            indices = pick(text[5:].strip() if inspect else text, len(eligible))
            selected = [eligible[i] for i in indices]
            if inspect:
                for g in selected:
                    details([(i.path, i.bytes) for i in g.items], inv.home)
                continue
            break
        except ValueError as e:
            print("  " + plain(e))
        except EOFError:
            print("\nCancelled. Nothing moved.")
            return 0
    print("\nSELECTION")
    for g in selected:
        show_group(g, inv.home)
    n = sum(len(g.items) for g in selected)
    print(f"Move up to {file_count(n)} ({size(sum(g.bytes for g in selected))}) into your macOS Trash?")
    token = f"TRASH {n}"
    try:
        confirmation = input(f"Type {token} to confirm, or press Return to cancel > ")
    except EOFError:
        confirmation = ""
    if confirmation != token:
        print("Cancelled. Nothing moved.")
        return 0
    return apply_selection(inv, selected)


def main(argv=None):
    parser = argparse.ArgumentParser(prog="hd-janitor", description="HD Janitor · macOS disk cleanup",
        epilog="In a terminal, select numbered groups and confirm the file count to move them to Trash. "
               "Piped runs only report. Default project roots are ~/Code, ~/Projects, ~/Developer and ~/src. "
               "Personal files and installed software are review-only.")
    parser.add_argument("--check", "--scan", action="store_true", help="print the inventory and exit")
    parser.add_argument("--days", metavar="N", type=int, default=200, help="minimum age in days (default 200)")
    parser.add_argument("--projects", metavar="DIR", action="append", help="scan this project root (repeatable)")
    parser.add_argument("--details", action="store_true", help="expand cache groups and protected personal-file lists")
    parser.add_argument("--skip-personal", action="store_true", help="omit the personal-folder inventory")
    args = parser.parse_args(argv)
    if not 1 <= args.days <= 36500:
        parser.error("--days must be between 1 and 36500")
    if sys.platform != "darwin" or os.geteuid() == 0 or os.geteuid() != os.getuid() or os.environ.get("SUDO_USER"):
        parser.exit(1, "Run HD Janitor from your regular macOS account.\n")
    home = Path(pwd.getpwuid(os.getuid()).pw_dir)
    if not home.is_absolute() or home == Path("/") or not real_dir(home) or home.stat().st_uid != os.getuid():
        parser.exit(1, "Could not verify the account's home directory.\n")
    roots = ([Path(os.path.abspath(Path(p).expanduser())) for p in args.projects] if args.projects else
             [home / name for name in PROJECT_ROOTS if (home / name).is_dir()])
    inv = Inventory(home, args.days)
    print(f"HD Janitor   |   {args.days}-day scan")
    print("Age uses the later of file access and modification times. Sizes are logical file sizes.")
    print("Installed-package metadata and launch-item flags can appear at any age.", flush=True)
    scans = [
        ("Checking launch items", suspicious_launch_items, (inv, [home / "Library/LaunchAgents",
          Path("/Library/LaunchAgents"), Path("/Library/LaunchDaemons")])),
        ("Finding cache files", inv.caches, ()), ("Inspecting Git projects", inv.projects, (roots,)),
        ("Checking version managers", runtime_versions, (inv,)),
        ("Reading Homebrew receipts", homebrew, (inv, [Path("/opt/homebrew"), Path("/usr/local")])),
        ("Checking application caches and leftovers", application_data, (inv, [home / "Applications",
          Path("/Applications"), Path("/System/Applications"), Path("/System/Library/CoreServices")]))]
    if not args.skip_personal:
        scans.append(("Listing protected personal files", inv.personal, ()))
    for label, fn, params in scans:
        if sys.stderr.isatty():
            print("  " + label + "…", file=sys.stderr, flush=True)
        try:
            fn(*params)
        except (OSError, ValueError, RecursionError, subprocess.TimeoutExpired) as e:
            inv.notes.add(label, str(e))
    eligible = report(inv, args.details)
    if args.check or not (sys.stdin.isatty() and sys.stdout.isatty()) or not eligible:
        print("\nScan complete. Nothing moved.")
        return 0
    return interact(inv, eligible)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit("\nStopped. Any files already moved are in the HD Janitor folder in Trash.")
    except (OSError, RuntimeError) as error:
        sys.exit("Stopped · " + plain(error))

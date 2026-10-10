"""Downloads the pinned sources into a cache directory outside the repository."""

import hashlib
import os
import shutil
import subprocess
import urllib.request

import pins

RAW = "https://raw.githubusercontent.com/{repo}/{commit}/{path}"


class FetchError(RuntimeError):
    pass


def sha256_of(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 16), b""):
            h.update(chunk)
    return h.hexdigest()


def _download(url, dest, timeout=120):
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    tmp = dest + ".part"
    req = urllib.request.Request(url, headers={"User-Agent": "dnd-tabletop-rules-import"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r, open(tmp, "wb") as f:
            shutil.copyfileobj(r, f)
    except OSError as e:
        if os.path.exists(tmp):
            os.remove(tmp)
        raise FetchError(f"download failed: {url}: {e}") from e
    os.replace(tmp, dest)


def _checked(path, want, what):
    got = sha256_of(path)
    if want and got != want:
        raise FetchError(f"{what}: sha256 {got} does not match the pinned {want}")
    return got


def repo_dir(cache, source):
    return os.path.join(cache, source["repo"].replace("/", "__"), source["commit"])


def fetch_files(cache, repo, verify=True):
    """Pinned single files of one repo; returns {path: local file}."""
    src = pins.source_by_repo(repo)
    base = repo_dir(cache, src)
    out = {}
    for path, want in pins.FILES[repo].items():
        dest = os.path.join(base, path)
        if not os.path.exists(dest):
            _download(RAW.format(repo=repo, commit=src["commit"], path=path), dest)
        if verify:
            _checked(dest, want, f"{repo}/{path}")
        out[path] = dest
    return out


def fetch_sparse(cache, source):
    """Shallow, blob-filtered sparse checkout of the pinned commit; returns the work tree."""
    base = repo_dir(cache, source)
    marker = os.path.join(base, ".checked-out")
    if os.path.exists(marker):
        return base
    if os.path.exists(base):
        shutil.rmtree(base)
    os.makedirs(base)

    def git(*args):
        r = subprocess.run(["git", "-C", base, *args], capture_output=True, text=True)
        if r.returncode != 0:
            raise FetchError(f"git {' '.join(args)}: {r.stderr.strip()}")
        return r.stdout

    git("init", "-q")
    git("config", "core.sparseCheckout", "true")
    git("sparse-checkout", "set", "--no-cone", *[d + "/" for d in source["sparse"]])
    git("fetch", "-q", "--depth", "1", "--filter=blob:none", f"https://github.com/{source['repo']}", source["commit"])
    git("checkout", "-q", "FETCH_HEAD")
    head = git("rev-parse", "HEAD").strip()
    if head != source["commit"]:
        raise FetchError(f"{source['repo']}: checked out {head}, pinned {source['commit']}")
    open(marker, "w").close()
    return base


def fetch_pdf(cache, ruleset):
    pin = pins.SRD_PDFS[ruleset]
    dest = os.path.join(cache, "pdf", pin["file"])
    if not os.path.exists(dest):
        _download(pin["url"], dest, timeout=300)
    _checked(dest, pin["sha256"], pin["file"])
    return dest


def fetch_all(cache, verify=True):
    # The sparse checkout first: it starts from an empty folder, which would drop single files fetched into it before.
    foundry = fetch_sparse(cache, pins.FOUNDRY)
    files = {}
    for repo in pins.FILES:
        files[repo] = fetch_files(cache, repo, verify)
    return files, foundry


def print_hashes(cache):
    """Hashes of the cached single files, for updating pins.FILES after a deliberate re-pin."""
    for repo in pins.FILES:
        for path, dest in fetch_files(cache, repo, verify=False).items():
            print(f"{repo} {path} {sha256_of(dest)}")

"""Fetch one exact source tag or verify final archives against the current tap."""

import argparse
import hashlib
from pathlib import Path
import re
import subprocess

BASE = "https://github.com/OwO-Workshop/homebrew-owo/releases/download"
FORMULAS = ("core", "buddy", "print")
CASKS = ("mux", "buddy", "speak", "macros")


def checkout(version, url, dest):
    # A branch can share a tag's name. Fetch only the fully qualified tag.
    Path(dest).mkdir(parents=True)
    for command in (["init", "-q"], ["fetch", "--depth=1", "--no-tags", url, f"refs/tags/v{version}"],
                    ["checkout", "--detach", "FETCH_HEAD"]):
        subprocess.run(["git", "-C", dest, *command], check=True)


def digest(path):
    sha = hashlib.sha256()
    with path.open("rb") as archive:
        for chunk in iter(lambda: archive.read(1024 * 1024), b""):
            sha.update(chunk)
    return sha.hexdigest()


def field(text, name):
    matches = re.findall(rf'^  {name} "([^"\n]+)",?$', text, re.M)
    if len(matches) != 1:
        raise ValueError(f"expected one literal {name} field")
    return matches[0]


def verify(version, out):
    expected = {"db-versions.json": digest(Path("db-versions.json"))}
    targets = [
        (Path(f"Formula/owo-{name}.rb"), f"owo-{name}-{version}-aarch64-apple-darwin.tar.gz")
        for name in FORMULAS
    ] + [
        (Path(f"Casks/owo-{name}.rb"), f"OwO-{name.title()}-{version}-aarch64-apple-darwin.zip")
        for name in CASKS
    ]
    for rb, filename in targets:
        text = rb.read_text()
        if rb.parent.name == "Casks" and field(text, "version") != version:
            raise ValueError(f"{rb}: incorrect version")
        url = field(text, "url").replace("#{version}", version)
        if url != f"{BASE}/v{version}/{filename}":
            raise ValueError(f"{rb}: expected release v{version} file {filename}")
        pin = field(text, "sha256")
        if "shortcut: pending" in text or not re.fullmatch("[a-f0-9]{64}", pin) or len(set(pin)) == 1:
            raise ValueError(f"{rb}: pending or invalid pin, review the signed candidate")
        expected[filename] = pin

    files = set(expected) | {"SHA256SUMS.txt"}
    required = files | {f"{name}.sigstore.json" for name in files}
    if {p.name for p in out.iterdir()} != required or any(
        not p.is_file() or p.is_symlink() for p in out.iterdir()
    ):
        raise ValueError(f"expected exactly {len(targets)} archives, db-versions.json, checksums and their Sigstore bundles")
    checksums = (out / "SHA256SUMS.txt").read_text().splitlines()
    if sorted(checksums) != sorted(f"{pin}  {file}" for file, pin in expected.items()):
        raise ValueError(f"SHA256SUMS.txt must exactly match all {len(targets)} tap pins and db-versions.json")
    for file, pin in expected.items():
        if digest(out / file) != pin:
            raise ValueError(f"{file}: bytes differ from SHA256SUMS.txt")
    print(f"Verified {len(targets)} tap pins and db-versions.json for v{version}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    source = commands.add_parser("checkout")
    source.add_argument("version")
    source.add_argument("url")
    source.add_argument("dest")
    candidate = commands.add_parser("verify")
    candidate.add_argument("version")
    candidate.add_argument("out", type=Path)
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", args.version):
        parser.error("expected a numeric X.Y.Z release version")
    try:
        if args.command == "checkout":
            checkout(args.version, args.url, args.dest)
        else:
            verify(args.version, args.out)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.error(str(error))

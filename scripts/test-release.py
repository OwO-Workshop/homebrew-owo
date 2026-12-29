"""Offline tag and checksum fixtures for all seven tap packages."""

import hashlib
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts/release.py"
VERSION = re.search(r'/download/v([0-9.]+)/', (ROOT / "Formula/owo-core.rb").read_text())[1]


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.out = self.root / "out"
        self.out.mkdir()

    def run_script(self, *args, succeeds=True):
        result = subprocess.run([sys.executable, SCRIPT, *args], cwd=self.root,
                                capture_output=True, text=True)
        self.assertEqual(result.returncode == 0, succeeds, result.stdout + result.stderr)
        return result.stderr

    def test_sources(self):
        repo = self.root / "source"
        def git(*args):
            return subprocess.check_output(["git", "-C", repo, *args], text=True).strip()
        repo.mkdir()
        git("init", "-q")
        git("-c", "user.name=Fixture", "-c", "user.email=test@example.org",
            "commit", "--allow-empty", "-qm", "initial")
        git("branch", f"v{VERSION}")
        self.run_script("checkout", VERSION, repo, "missing", succeeds=False)
        git("tag", f"v{VERSION}")
        expected = git("rev-parse", "HEAD")
        git("-c", "user.name=Fixture", "-c", "user.email=test@example.org",
            "commit", "--allow-empty", "-qm", "later")
        self.run_script("checkout", VERSION, repo, "tagged")
        self.assertEqual(git("-C", self.root / "tagged", "rev-parse", "HEAD"), expected)

    def test_promotion(self):
        for directory in ["Formula", "Casks"]:
            shutil.copytree(ROOT / directory, self.root / directory)
        shutil.copyfile(ROOT / "db-versions.json", self.out / "db-versions.json")
        shutil.copyfile(ROOT / "db-versions.json", self.root / "db-versions.json")
        sums = self.out / "SHA256SUMS.txt"
        pins = {}
        for rb in sorted(self.root.glob("*/*.rb")):
            name = rb.stem
            app = rb.parent.name == "Casks"
            stem = "OwO-" + name[4:].title() if app else name
            suffix = "zip" if app else "tar.gz"
            archive = self.out / f"{stem}-{VERSION}-aarch64-apple-darwin.{suffix}"
            archive.write_text(f"fixture {name}")
            digest = hashlib.sha256(archive.read_bytes()).hexdigest()
            text = re.sub(r'^  sha256 .*$', f'  sha256 "{digest}"', rb.read_text(), flags=re.M)
            pins[rb] = re.sub(r'^  # shortcut: pending .*\n', '', text, flags=re.M)
        self.assertEqual(len(pins), 7)
        self.assertEqual(
            sorted(rb.relative_to(self.root).as_posix() for rb in pins),
            [
                "Casks/owo-buddy.rb",
                "Casks/owo-macros.rb",
                "Casks/owo-mux.rb",
                "Casks/owo-print.rb",
                "Casks/owo-speak.rb",
                "Formula/owo-buddy.rb",
                "Formula/owo-core.rb",
            ],
        )
        manifest = "".join(f"{hashlib.sha256(f.read_bytes()).hexdigest()}  {f.name}\n"
                           for f in self.out.iterdir())
        sums.write_text(manifest)
        for f in list(self.out.iterdir()):
            (self.out / f"{f.name}.sigstore.json").write_text("{}")
        args = ("verify", VERSION, self.out)
        for rb, text in pins.items():
            rb.write_text(text)
        self.run_script(*args)
        for rb, text in pins.items():
            with self.subTest(package=str(rb.relative_to(self.root))):
                different = hashlib.sha256(rb.name.encode()).hexdigest()
                for replacement in [
                    re.sub(r'sha256 ".+"', f'sha256 "{different}"', text),
                    re.sub(r'sha256 ".+"', 'sha256 "' + "0" * 64 + '"', text),
                    text.replace("/download/", "/elsewhere/"),
                    "  # shortcut: pending v2.0.0 release\n" + text,
                ]:
                    rb.write_text(replacement)
                    self.run_script(*args, succeeds=False)
                rb.write_text(text)
        self.run_script("verify", "0.0.1", self.out, succeeds=False)
        bundle = self.out / "SHA256SUMS.txt.sigstore.json"
        bundle.unlink()
        self.run_script(*args, succeeds=False)
        bundle.write_text("{}")
        extra = self.out / "unexpected.zip"
        extra.touch()
        self.run_script(*args, succeeds=False)
        extra.unlink()
        sums.write_text(manifest + manifest)
        self.run_script(*args, succeeds=False)
        sums.write_text(manifest)
        archive.write_text("changed bytes")
        self.run_script(*args, succeeds=False)
        archive.unlink()
        self.run_script(*args, succeeds=False)


if __name__ == "__main__":
    unittest.main()

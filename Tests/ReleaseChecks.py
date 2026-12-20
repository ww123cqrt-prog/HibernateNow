"""Exercise the release gate with a clean and a changed Git checkout."""
from pathlib import Path
import hashlib
import sys
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory() as directory:
    repo = Path(directory)
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=repo, text=True).strip()

    git("init", "-q")
    sample = repo / "VERSION"
    sample.write_text("1")
    git("add", "VERSION")
    git("-c", "user.name=test", "-c", "user.email=test@example.invalid", "commit", "-qm", "test")
    head = git("rev-parse", "HEAD")
    sys.path.insert(0, str(root / "script"))
    import verify_release
    verify_release.ROOT = repo
    manifest = dict(source_commit=head, source_tree_clean=True,
                    source_sha256={"VERSION": hashlib.sha256(b"1").hexdigest()})
    def reject(**changes):
        try:
            verify_release.check_source(dict(manifest, **changes))
        except ValueError:
            return
        raise AssertionError("Accepted invalid release source")

    verify_release.check_source(manifest)
    reject(source_tree_clean=False)
    reject(source_commit=None)
    reject(source_commit="0"*40)
    reject(source_sha256={})
    sample.write_text("2")
    reject(source_sha256={"VERSION": hashlib.sha256(b"2").hexdigest()})
print("release source checks passed")

"""Exercise both installers offline, substituting only the network calls."""

import hashlib
import io
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile
import unittest
import zipfile


SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"
RELEASES = "https://github.com/847850277/postman-gpui/releases"
TAG = "v1.2.3-rc.1"
OS = os.environ.get("RUNNER_OS", "Windows" if os.name == "nt" else "Linux")
WINDOWS = OS == "Windows"
ASSET = {
    "Windows": "postman-g-windows-x86_64.zip",
    "macOS": "postman-g-macos-universal.tar.gz",
    "Linux": "postman-g-linux-x86_64.tar.gz",
}[OS]
EXE = "postman-g.exe" if WINDOWS else "postman-g"

CURL = r"""#!/usr/bin/env bash
set -eu
url=${!#}
echo "$url" >> calls
if [[ $url == */latest ]]; then
    printf '%s' "$REDIRECT"
else
    while [[ $1 != --output ]]; do shift; done
    cp "${url##*/}" "$2"
fi
"""

PWSH = r"""
$ErrorActionPreference = 'Stop'
function Invoke-WebRequest {
    param($Uri, $Method, $OutFile, $TimeoutSec, $MaximumRetryCount)
    [IO.File]::AppendAllText("$PWD/calls", $Uri + [Environment]::NewLine)
    if ($Method -eq 'Head') {
        return @{BaseResponse=@{RequestMessage=@{RequestUri=@{AbsoluteUri=$env:REDIRECT}}}}
    }
    [IO.File]::Copy("$PWD/" + ($Uri -split '/')[-1], $OutFile)
}
& $env:INSTALLER
"""


class InstallTests(unittest.TestCase):
    def install(self, *, version=TAG, redirect=f"{RELEASES}/tag/{TAG}", arch="X64",
                checksum="{hash}  ./{name}\r\n", member=EXE, success=False):
        with tempfile.TemporaryDirectory(prefix="postman-g test ") as tmp:
            root = Path(tmp).resolve()
            runner = root / "runner temp"
            runner.mkdir()
            if WINDOWS:
                with zipfile.ZipFile(root / ASSET, "w") as archive:
                    archive.writestr(member, b"cli")
                command = ["pwsh", "-NoProfile", "-NonInteractive", "-Command", PWSH]
            else:
                with tarfile.open(root / ASSET, "w:gz") as archive:
                    entry = tarfile.TarInfo(member)
                    entry.size = 3
                    archive.addfile(entry, io.BytesIO(b"cli"))
                (root / "curl").write_text(CURL)
                (root / "curl").chmod(0o755)
                command = ["bash", str(SCRIPTS / "install.sh")]

            digest = hashlib.sha256((root / ASSET).read_bytes()).hexdigest().upper()
            (root / "SHA256SUMS").write_bytes(checksum.format(hash=digest, name=ASSET).encode())
            env = dict(os.environ, RUNNER_OS=OS, RUNNER_ARCH=arch, RUNNER_TEMP=str(runner),
                       POSTMAN_G_VERSION=version, REDIRECT=redirect, INSTALLER=str(SCRIPTS / "install.ps1"),
                       GITHUB_PATH=str(root / "path"), GITHUB_OUTPUT=str(root / "output"),
                       PATH=str(root) + os.pathsep + os.environ["PATH"])
            result = subprocess.run(command, cwd=root, env=env, capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode == 0, success, result.stderr)
            self.assertFalse((root / "escaped").exists())
            if success:
                binary = Path((root / "path").read_text().strip()) / EXE
                self.assertTrue(binary.is_relative_to(runner))
                self.assertEqual(binary.read_bytes(), b"cli")
                self.assertEqual((root / "output").read_text().splitlines(), [f"version={TAG}", f"path={binary}"])
            else:
                self.assertEqual(list(runner.iterdir()), [], result.stderr)
                self.assertFalse((root / "path").exists())
                self.assertFalse((root / "output").exists())
            return (root / "calls").read_text().splitlines() if (root / "calls").exists() else []

    def test_resolve_once_and_pin_both_downloads(self):
        downloads = [f"{RELEASES}/download/{TAG}/{name}" for name in (ASSET, "SHA256SUMS")]
        self.assertEqual(self.install(version="latest", success=True), [f"{RELEASES}/latest", *downloads])
        self.assertEqual(self.install(checksum="{hash} *{name}\n", success=True), downloads)

    def test_reject_invalid_input_before_downloading(self):
        self.assertEqual(self.install(arch="ARM"), [])
        self.assertEqual(self.install(version="v1.2.3\npath=bad"), [])
        self.assertEqual(self.install(version="latest", redirect="https://example.org/tag/v1.2.3"),
                         [f"{RELEASES}/latest"])

    def test_reject_bad_checksums(self):
        for line in ("{hash}  other", "{hash}  ./{name}\n{hash} *{name}", "0" * 63 + "  {name}",
                     "Z" * 64 + "  {name}", "0" * 64 + "  {name}", "{hash}  {name} extra"):
            with self.subTest(line=line):
                self.install(checksum=line)

    def test_reject_traversal_even_with_valid_hash(self):
        self.install(member="../../escaped")


if __name__ == "__main__":
    unittest.main()

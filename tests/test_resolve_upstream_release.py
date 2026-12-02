import contextlib
import io
import json
import os
import runpy
import tempfile
import unittest
import urllib.error
import urllib.request
from pathlib import Path
from unittest.mock import patch

SCRIPT = Path(__file__).parents[1] / "scripts" / "resolve-upstream-release.py"
RPM_NAME = "9remote-1.2.3-1.x86_64.rpm"
CHECKSUM_URL = "https://example.test/SHA256SUMS"


class Response:
    status = 200

    def __init__(self, content):
        self.content = content

    def read(self):
        return self.content

    def __enter__(self):
        return self

    def __exit__(self, *args):
        pass


class ResolveReleaseTests(unittest.TestCase):
    def run_resolver(self, existing_release, checksum_text="", force_rebuild=False):
        upstream_release = {"tag_name": "v1.2.3", "body": "upstream notes"}

        def fake_urlopen(request, timeout=30):
            url = request.full_url if isinstance(request, urllib.request.Request) else request
            if url.endswith("/repos/decolua/9remote/releases/latest"):
                return Response(json.dumps(upstream_release).encode())
            if url.endswith("/repos/owner/repo/releases/tags/9remote-1.2.3-rpm"):
                if existing_release is None:
                    error = urllib.error.HTTPError(url, 404, "not found", {}, None)
                    error.close()
                    raise error
                return Response(json.dumps(existing_release).encode())
            if url == CHECKSUM_URL:
                return Response(checksum_text.encode())
            raise AssertionError(f"Unexpected request: {url}")

        with tempfile.NamedTemporaryFile() as output:
            with patch.dict(
                os.environ,
                {
                    "GH_TOKEN": "test-token",
                    "GITHUB_REPOSITORY": "owner/repo",
                    "UPSTREAM_TAG": "",
                    "FORCE_REBUILD": str(force_rebuild).lower(),
                    "GITHUB_OUTPUT": output.name,
                },
            ), patch("urllib.request.urlopen", side_effect=fake_urlopen), contextlib.redirect_stdout(io.StringIO()):
                runpy.run_path(str(SCRIPT), run_name="__main__")
            output.seek(0)
            return output.read().decode()

    def test_complete_release_with_checksum_is_skipped(self):
        release = {
            "assets": [
                {"name": RPM_NAME, "size": 1},
                {"name": "SHA256SUMS", "size": 1, "browser_download_url": CHECKSUM_URL},
            ]
        }
        checksum = f"{'a' * 64}  ./{RPM_NAME}\n"
        output = self.run_resolver(release, checksum)
        self.assertIn("should_build=false", output)
        self.assertIn("upstream notes", output)
        self.assertIn("should_build=true", self.run_resolver(release, checksum, force_rebuild=True))

    def test_missing_or_malformed_package_release_is_built(self):
        self.assertIn("should_build=true", self.run_resolver(None))
        release = {
            "assets": [
                {"name": RPM_NAME, "size": 1},
                {"name": "SHA256SUMS", "size": 1, "browser_download_url": CHECKSUM_URL},
            ]
        }
        self.assertIn("should_build=true", self.run_resolver(release, "not a checksum\n"))


if __name__ == "__main__":
    unittest.main()

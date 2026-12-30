"""Offline routing fixtures. Run with python -B test_inspect_source.py."""

import base64
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
from zipfile import ZipFile, ZIP_DEFLATED

from inspect_source import inspect_source, LIMIT


class InspectSourceTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.meta = {"contentKinds": ["novel", "audio"], "id": "SECRET",
                     "account": {"loginUrl": "SECRET", "reads": [{"url": "SECRET"}]}}

    def inspect(self, path, form, quick=None):
        result = inspect_source(path)
        self.assertNotIn("SECRET", json.dumps(result))
        self.assertEqual(result["form"], form)
        self.assertEqual(result["quickCheck"], quick)
        return result

    def test_project_and_native_require_metadata(self):
        (self.root / "Cargo.toml").write_text("SECRET")
        self.inspect(self.root, "unknown")
        file = self.root / "package.json"
        file.write_text(json.dumps({"mgread": self.meta, "scripts": {"build": "SECRET"}}))
        for path in (self.root, file):
            result = self.inspect(path, "node-project")
            self.assertEqual(result["contentKinds"], ["novel", "audio"])
            self.assertEqual(result["packageMode"], "single-file")
            self.assertEqual(result["account"], "website")
        native = self.root / "manifest.json"
        native.write_text(json.dumps({"engine": "native", "abi": 3, "contentKinds": ["manga"]}))
        self.inspect(native, "native-manifest")
        self.inspect(self.root, "unknown")

    def test_project_selector_only_for_discovered_directory(self):
        with patch("inspect_source.SOURCES", self.root.resolve()):
            for folder in (self.root / "example", self.root / "example" / "copy"):
                folder.mkdir()
                file = folder / "package.json"
                file.write_text(json.dumps({"mgread": self.meta}))
                selector = "--source" if folder.parent == self.root else None
                self.inspect(folder, "node-project", selector)
                self.inspect(file, "node-project", selector)

    @unittest.skipIf(sys.version_info < (3, 11), "Cargo detection needs tomllib")
    def test_native_project_needs_plugin_crate_and_dependency(self):
        file = self.root / "Cargo.toml"
        lib = '[lib]\ncrate-type = ["cdylib", "rlib"]\n'
        deps = '[dependencies]\nmgread-native-abi = { path = "SECRET" }\n'
        for text in (lib, deps):
            file.write_text(text)
            self.inspect(self.root, "unknown")
        file.write_text(lib + deps)
        for path in (self.root, file):
            self.assertIsNone(self.inspect(path, "native-project")["contentKinds"])

    def test_js_uses_marker_not_extension(self):
        file = self.root / "SECRET.mgplugin.js"
        self.meta["account"] = {"mode": "form"}
        file.write_bytes(b"/* @mgread-source-v1\r\n" + json.dumps(self.meta).encode() +
                         b"\r\n*/\r\nthrow Error('SECRET')")
        self.assertEqual(self.inspect(file, "source-v1", "--source-file")["account"], "form")
        for version in (1, 2):
            payload = json.dumps({"formatVersion": version, "descriptor": {"mgread": self.meta}}).encode()
            header = (b"// @mgread-plugin-v1 " + base64.urlsafe_b64encode(payload).rstrip(b"=")
                      if version == 1 else b"/* @mgread-plugin-v2\n" + payload + b"\n*/")
            file.write_bytes(header + b"\n\nthrow Error('SECRET')")
            self.inspect(file, f"plugin-v{version}")
        for bad in (b"SECRET", b"/* @mgread-source-v1\n{}", b"// @mgread-plugin-v1 %SECRET\n"):
            file.write_bytes(bad)
            self.inspect(file, "unknown")

    def test_archive_routes_by_root_metadata_only(self):
        file = self.root / "SECRET.mgplugin"
        package = json.dumps({"mgread": dict(self.meta, packageMode="archive")})
        manifest = json.dumps({"engine": "native", "contentKinds": ["video"]})
        for entries, form in [
            ({"package.json": package}, "node-archive"),
            ({"manifest.json": manifest}, "native-archive"),
            ({"sub/package.json": package}, "unknown"),
            ({"manifest.json": manifest, "package.json": package}, "unknown"),
            ({"manifest.json": '{"engine":"SECRET"}'}, "unknown"),
            ({"manifest.json": "X" * (LIMIT + 1)}, "unknown"),
        ]:
            with ZipFile(file, "w", ZIP_DEFLATED) as archive:
                for name, data in entries.items():
                    archive.writestr(name, data)
                archive.writestr("dist/index.mjs", "SECRET")
            self.inspect(file, form)
            self.assertFalse((self.root / "dist").exists())

    def test_malformed_and_untrusted_values(self):
        file = self.root / "package.json"
        for value in ("SECRET", "{}", "X" * (LIMIT + 1), '{"mgread":{"contentKinds":["SECRET"]}}'):
            file.write_text(value)
            self.inspect(file, "unknown")
        self.meta["account"] = {"mode": "SECRET"}
        file.write_text(json.dumps({"mgread": self.meta}))
        self.assertEqual(self.inspect(file, "node-project")["account"], "unknown")
        self.meta["contentKinds"] = ["audio", "audio"]
        file.write_text(json.dumps({"mgread": self.meta}))
        self.inspect(file, "unknown")

    def test_broken_deflate_metadata_does_not_echo_archive_details(self):
        file = self.root / "SECRET.mgplugin"
        with ZipFile(file, "w", ZIP_DEFLATED) as archive:
            archive.writestr("package.json", json.dumps({"mgread": self.meta}))
        damaged = bytearray(file.read_bytes())
        damaged[30 + len("package.json")] = 0xff  # Invalid DEFLATE block type.
        file.write_bytes(damaged)
        self.inspect(file, "unknown")


if __name__ == "__main__":
    unittest.main()

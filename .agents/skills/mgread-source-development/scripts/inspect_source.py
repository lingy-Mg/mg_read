"""Identify one local MgRead source for task routing. Never load plugin code."""

import base64
import io
import json
from pathlib import Path
import sys
import zipfile
import zlib


LIMIT = 512 * 1024  # Runtime single-file header limit, also our metadata read budget.
SOURCES = Path(__file__).resolve().parents[4] / "plugins" / "sources"
KINDS = ("novel", "manga", "audio", "video")
LEGACY = b"// @mgread-plugin-v1 "


def unknown(reason):
    return {"form": "unknown", "reason": reason, "quickCheck": None}


def describe(form, meta):
    # Never echo untrusted names, URLs, account fields, scripts or exception messages.
    kinds = meta.get("contentKinds")
    if (not isinstance(kinds, list) or not kinds or any(k not in KINDS for k in kinds)
            or len(set(kinds)) != len(kinds)):
        return unknown("unrecognized-content-kinds")
    mode = None
    if form.startswith("node-"):
        mode = meta.get("packageMode", "single-file" if form == "node-project" else "archive")
        if mode not in ("single-file", "archive"):
            return unknown("unrecognized-package-mode")
    account = meta.get("account")
    auth = None
    if account is not None:
        auth = "unknown"
        if isinstance(account, dict):
            if account.get("mode") == "form":
                auth = "form"
            elif "mode" not in account and account.get("loginUrl") and account.get("reads"):
                auth = "website"
    return {
        "form": form, "contentKinds": kinds, "account": auth,
        "packageMode": mode,
        "quickCheck": "--source-file" if form == "source-v1" else None,
    }


def read_object(data):
    if len(data) > LIMIT:
        raise OverflowError
    obj = json.loads(data.decode("utf-8-sig"))
    if not isinstance(obj, dict):
        raise ValueError
    return obj


def manifest(name, data, archived=False):
    obj = read_object(data)
    if name == "package.json":
        return describe("node-archive" if archived else "node-project", obj["mgread"])
    if obj.get("engine") == "native":
        return describe("native-archive" if archived else "native-manifest", obj)
    return unknown("unrecognized-manifest")


def native_project(stream):
    # The packaging step generates the manifest. Cargo alone cannot tell us the kinds.
    try:
        import tomllib
    except ImportError:
        return unknown("explicit-manifest-required")
    data = stream.read(LIMIT + 1)
    if len(data) > LIMIT:
        raise OverflowError
    cargo = tomllib.loads(data.decode("utf-8-sig"))
    crates = cargo.get("lib", {}).get("crate-type")
    deps = cargo.get("dependencies", {})
    if (isinstance(crates, list) and "cdylib" in crates and isinstance(deps, dict)
            and {"mgread-native-abi", "mgread-native-sdk"} & deps.keys()):
        return {"form": "native-project", "contentKinds": None, "account": None,
                "packageMode": None, "quickCheck": None}
    return unknown("explicit-manifest-required")


def single_file(stream):
    first = stream.readline(LIMIT + 1)
    if len(first) > LIMIT:
        raise OverflowError
    if first.startswith(LEGACY) and first.endswith(b"\n"):
        encoded = first[len(LEGACY):-1]
        header = read_object(base64.b64decode(
            encoded + b"=" * (-len(encoded) % 4), altchars=b"-_", validate=True))
        version = 1
    elif first in (b"/* @mgread-source-v1\n", b"/* @mgread-source-v1\r\n", b"/* @mgread-plugin-v2\n"):
        body = bytearray()
        while True:
            line = stream.readline(LIMIT + 1 - stream.tell())
            if stream.tell() > LIMIT:
                raise OverflowError
            if not line:
                raise ValueError
            if line in (b"*/\n", b"*/\r\n"):
                break
            body.extend(line)
        header = read_object(body)
        if first.startswith(b"/* @mgread-source-v1"):
            return describe("source-v1", header)
        version = 2
    else:
        return unknown("unrecognized-header")
    if header.get("formatVersion") != version:
        return unknown("inconsistent-header")
    return describe(f"plugin-v{version}", header["descriptor"]["mgread"])


class MetadataReader(io.BufferedReader):
    """Cap even the ZIP central directory read before zipfile parses its contents."""

    def read(self, size=-1):
        if size > LIMIT:
            raise OverflowError
        data = super().read(LIMIT + 1 if size < 0 else size)
        if len(data) > LIMIT:
            raise OverflowError
        return data


def inspect_source(path):
    try:
        path = Path(path)
        if path.drive.startswith("\\\\"):
            return unknown("local-path-required")
        names = ("package.json", "manifest.json")
        if path.is_dir():
            files = [path / name for name in names if (path / name).is_file()]
            if not files and (path / "Cargo.toml").is_file():
                files = [path / "Cargo.toml"]
            if len(files) != 1:
                return unknown("ambiguous-metadata" if files else "explicit-manifest-required")
            path = files[0]
        if not path.is_file():
            return unknown("not-a-file")
        if path.name.endswith(".mgplugin"):
            with MetadataReader(io.FileIO(path)) as stream, zipfile.ZipFile(stream) as archive:
                entries = [item for item in archive.infolist() if item.filename in names]
                if len(entries) != 1:
                    return unknown("missing-or-ambiguous-root-metadata")
                item = entries[0]
                if item.file_size > LIMIT or item.compress_size > LIMIT:
                    raise OverflowError
                if item.compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED):
                    return unknown("unsupported-compression")
                return manifest(item.filename, archive.read(item), archived=True)
        with path.open("rb") as stream:
            if path.name == "Cargo.toml":
                return native_project(stream)
            if path.name.endswith(".mgplugin.js"):
                return single_file(stream)
            if path.name in names:
                result = manifest(path.name, stream.read(LIMIT + 1))
                # --source is a selector over the repository's discovered projects,
                # never a general path to an arbitrary package or unpacked archive.
                if result["form"] == "node-project" and path.resolve().parent.parent == SOURCES:
                    result["quickCheck"] = "--source"
                return result
        return unknown("unsupported-input")
    except OverflowError:
        return unknown("metadata-too-large")
    except (OSError, ValueError, KeyError, TypeError, AttributeError, EOFError,
            RuntimeError, zipfile.BadZipFile, zlib.error):
        return unknown("unreadable-metadata")


if __name__ == "__main__":
    result = inspect_source(sys.argv[1]) if len(sys.argv) == 2 else unknown("one-target-required")
    print(json.dumps(result, separators=(",", ":")))
    sys.exit(int(result["form"] == "unknown"))

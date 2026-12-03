#!/usr/bin/env python3
"""Build a deterministic MgRead collection from built Node source artifacts.

Standalone sources use their original JS bytes. For projects, the script
requires the exact id/version artifact produced by pack:plugin.
--artifact-root supports fixtures/local prebuilt project outputs.
Collection and catalog rows carry validated contentKinds/r18 from mgread metadata
so the app can filter before downloading or selecting any plugin payload.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import stat
import sys
import zlib
import zipfile
from pathlib import Path, PurePosixPath

MAX_PLUGIN_BYTES = 32 * 1024 * 1024
MAX_TOTAL_BYTES = 512 * 1024 * 1024
MAX_ARCHIVE_BYTES = 512 * 1024 * 1024
MAX_MANIFEST_BYTES = 1024 * 1024
MAX_PLUGINS = 256
SOURCE_HEADER = re.compile(rb"\A/\* @mgread-source-v1\r?\n(.*?)\r?\n\*/\r?\n", re.DOTALL)
SINGLE_FILE_PREFIXES = (b"/* @mgread-plugin-v2\n", b"// @mgread-plugin-v1 ",
                        b"/* @mgread-source-v1\n", b"/* @mgread-source-v1\r\n")
ZIP_TIME = (2020, 1, 1, 0, 0, 0)
SAFE_ID = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$")
SAFE_VERSION = re.compile(r"^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$")


def eligible_packages(sources: Path) -> list[tuple[Path, dict]]:
    found = []
    if not sources.is_dir():
        raise ValueError(f"Source directory does not exist: {sources}")
    for package_path in sorted(sources.glob("*/package.json"), key=lambda p: p.parent.name):
        try:
            package = json.loads(package_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as exc:
            raise ValueError(f"Invalid package metadata {package_path}: {exc}") from exc
        meta = package.get("mgread")
        scripts = package.get("scripts", {})
        if not isinstance(meta, dict):
            continue
        engine = meta.get("engine", "node")
        if engine == "native":
            continue
        if engine != "node":
            raise ValueError(f"Unsupported mgread.engine {engine!r} in {package_path}")
        if not isinstance(scripts, dict) or "pack:plugin" not in scripts:
            raise ValueError(f"Missing scripts.pack:plugin in {package_path}")
        package_mode = meta.get("packageMode", "single-file")
        if package_mode not in ("single-file", "archive"):
            raise ValueError(f"Unsupported mgread.packageMode {package_mode!r} in {package_path}")
        validate_catalog_metadata(meta, package.get("version"), package_path)
        found.append((package_path.parent, package))
    for source_file in sources.glob("*.mgplugin.js"):
        if source_file.is_symlink() or not source_file.is_file():
            raise ValueError(f"Missing regular source file: {source_file}")
        with source_file.open("rb") as stream:
            header = SOURCE_HEADER.match(stream.read(512 * 1024))
        if header is None or b"*/" in header[1]:
            raise ValueError(f"Missing or invalid direct source header in {source_file}")
        try:
            meta = json.loads(header[1].decode("utf-8"))
        except (UnicodeError, json.JSONDecodeError) as exc:
            raise ValueError(f"Invalid direct source metadata in {source_file}: {exc}") from exc
        if not isinstance(meta, dict) or meta.get("pluginApi") != 1:
            raise ValueError(f"Invalid plugin API in {source_file}")
        version = meta.get("version")
        validate_catalog_metadata(meta, version, source_file)
        found.append((source_file, {"version": version, "mgread": {**meta, "packageMode": "single-file"}}))
    return sorted(found, key=lambda item: item[0].name)


def validate_catalog_metadata(meta: dict, version: object, path: Path) -> None:
    plugin_id, name = meta.get("id"), meta.get("displayName")
    if not isinstance(plugin_id, str) or not SAFE_ID.fullmatch(plugin_id):
        raise ValueError(f"Unsafe or missing mgread.id in {path}")
    if not isinstance(name, str) or not name.strip() or len(name) > 200:
        raise ValueError(f"Missing mgread.displayName in {path}")
    if not isinstance(version, str) or not SAFE_VERSION.fullmatch(version):
        raise ValueError(f"Unsafe or missing package.version in {path}")
    kinds = meta.get("contentKinds")
    if (not isinstance(kinds, list) or not kinds
            or any(not isinstance(kind, str) or kind not in ("novel", "manga", "video", "audio") for kind in kinds)
            or len(set(kinds)) != len(kinds)):
        raise ValueError(f"Invalid mgread.contentKinds in {path}")
    if not isinstance(meta.get("r18", False), bool):
        raise ValueError(f"Invalid mgread.r18 in {path}")


def resolve_source_artifact(project: Path, filename: str, artifact_root: Path | None) -> Path:
    if project.is_file():
        artifact_dir, artifact = project.parent, project
    else:
        artifact_dir = (artifact_root / project.name / "artifacts") if artifact_root else (project / "artifacts")
        artifact = artifact_dir / filename
    if artifact.is_symlink() or not artifact.is_file():
        raise ValueError(f"Missing regular artifact file: {artifact}")
    if artifact_dir.resolve() not in artifact.resolve().parents:
        raise ValueError(f"Artifact path escapes its source directory: {artifact}")
    return artifact


def select_packages(packages: list[tuple[Path, dict]], include_names: set[str] | None) -> list[tuple[Path, dict]]:
    if include_names is None:
        return packages
    available_names = {project.name for project, _ in packages}
    unknown_names = include_names - available_names
    if unknown_names:
        raise ValueError(f"Package selection contains unknown source directories: {', '.join(sorted(unknown_names))}")
    selected = [(project, package) for project, package in packages if project.name in include_names]
    if not selected:
        raise ValueError("No successfully packaged Node source packages were selected")
    return selected


def build_collection(sources: Path, output: Path, artifact_root: Path | None = None,
                     include_names: set[str] | None = None) -> list[dict]:
    packages = eligible_packages(sources)
    if not packages:
        raise ValueError("No eligible Node source packages were found")
    packages = select_packages(packages, include_names)
    if len(packages) > MAX_PLUGINS:
        raise ValueError(f"Collection exceeds {MAX_PLUGINS} Node source packages")
    ids: set[str] = set()
    filenames: set[str] = set()
    entries: list[dict] = []
    payloads: list[tuple[str, bytes]] = []
    total = 0
    for project, package in packages:
        meta = package["mgread"]
        plugin_id, version = meta["id"], package["version"]
        if plugin_id in ids:
            raise ValueError(f"Duplicate source id: {plugin_id}")
        ids.add(plugin_id)
        package_mode = meta.get("packageMode", "single-file")
        filename = f"{plugin_id}-{version}.mgplugin.js" if package_mode == "single-file" else f"{plugin_id}-{version}.mgplugin"
        if filename in filenames:
            raise ValueError(f"Duplicate artifact filename: {filename}")
        filenames.add(filename)
        artifact = resolve_source_artifact(project, filename, artifact_root)
        size = artifact.stat().st_size
        if size <= 0:
            raise ValueError(f"Artifact is empty: {artifact}")
        if size > MAX_PLUGIN_BYTES:
            raise ValueError(f"Artifact exceeds 32 MiB: {artifact} ({size} bytes)")
        total += size
        if total > MAX_TOTAL_BYTES:
            raise ValueError(f"Combined raw artifacts exceed 512 MiB ({total} bytes)")
        data = artifact.read_bytes()
        relpath = PurePosixPath("plugins", filename).as_posix()
        entries.append({"id": plugin_id, "name": meta["displayName"], "version": version,
                        "contentKinds": meta["contentKinds"], "r18": meta.get("r18", False),
                        "format": "singleFile" if package_mode == "single-file" else "archive",
                        "path": relpath, "bytes": len(data),
                        "sha256": hashlib.sha256(data).hexdigest()})
        payloads.append((relpath, data))

    order = sorted(range(len(entries)), key=lambda i: (entries[i]["id"], entries[i]["path"]))
    entries = [entries[i] for i in order]
    payloads = [payloads[i] for i in order]
    manifest = {"format": "mgread-source-collection", "schemaVersion": 2, "plugins": entries}
    manifest_bytes = (json.dumps(manifest, ensure_ascii=False, separators=(",", ":")) + "\n").encode("utf-8")
    if len(manifest_bytes) > MAX_MANIFEST_BYTES:
        raise ValueError("Collection manifest exceeds 1 MiB")
    output.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9, strict_timestamps=True) as archive:
        _write_entry(archive, "manifest.json", manifest_bytes)
        for path, data in payloads:
            _write_entry(archive, path, data)
    if output.stat().st_size > MAX_ARCHIVE_BYTES:
        output.unlink()
        raise ValueError("Collection ZIP exceeds 512 MiB")
    return entries


def build_online_catalog(sources: Path, output_dir: Path, release_base_url: str,
                         artifact_root: Path | None = None,
                         include_names: set[str] | None = None) -> list[dict]:
    """Create a static GitHub-hosted catalog and independently downloadable plugins."""
    packages = eligible_packages(sources)
    if not packages:
        raise ValueError("No eligible Node source packages were found")
    packages = select_packages(packages, include_names)
    if len(packages) > MAX_PLUGINS:
        raise ValueError(f"Online catalog exceeds {MAX_PLUGINS} Node source packages")
    base_url = release_base_url.rstrip("/")
    if not base_url.startswith("https://"):
        raise ValueError("Online catalog release base URL must use HTTPS")

    entries: list[dict] = []
    ids: set[str] = set()
    total = 0
    plugins_dir = output_dir / "plugins"
    plugins_dir.mkdir(parents=True, exist_ok=True)
    for project, package in packages:
        meta = package["mgread"]
        plugin_id, version = meta["id"], package["version"]
        if plugin_id in ids:
            raise ValueError(f"Duplicate source id: {plugin_id}")
        ids.add(plugin_id)
        if meta.get("packageMode", "single-file") != "single-file":
            # The online repository serves standalone JS files. Archives remain
            # available through the existing offline collection download.
            continue
        filename = f"{plugin_id}.mgplugin.js"
        artifact = resolve_source_artifact(project, f"{plugin_id}-{version}.mgplugin.js", artifact_root)
        data = artifact.read_bytes()
        if not data.startswith(SINGLE_FILE_PREFIXES):
            raise ValueError(f"Artifact is missing the MgRead online plugin tag: {artifact}")
        if not data or len(data) > MAX_PLUGIN_BYTES:
            raise ValueError(f"Artifact is empty or exceeds 32 MiB: {artifact}")
        total += len(data)
        if total > MAX_TOTAL_BYTES:
            raise ValueError(f"Online catalog artifacts exceed 512 MiB ({total} bytes)")
        (plugins_dir / filename).write_bytes(data)
        entries.append({
            "id": plugin_id,
            "name": meta["displayName"],
            "version": version,
            "contentKinds": meta["contentKinds"],
            "r18": meta.get("r18", False),
            "format": "singleFile",
            "path": f"plugins/{filename}",
            "url": f"{base_url}/{filename}",
            "bytes": len(data),
            "crc32": f"{zlib.crc32(data) & 0xffffffff:08x}",
            "sha256": hashlib.sha256(data).hexdigest(),
        })
    if not entries:
        raise ValueError("No single-file Node sources are available for the online catalog")
    entries.sort(key=lambda item: item["id"])
    manifest = {"format": "mgread-online-plugin-catalog", "schemaVersion": 2, "plugins": entries}
    manifest_bytes = (json.dumps(manifest, ensure_ascii=False, separators=(",", ":")) + "\n").encode("utf-8")
    if len(manifest_bytes) > MAX_MANIFEST_BYTES:
        raise ValueError("Online catalog manifest exceeds 1 MiB")
    output_dir.mkdir(parents=True, exist_ok=True)
    (output_dir / "catalog-v2.json").write_bytes(manifest_bytes)
    # Existing clients reject unknown row fields, so retain their schema-1 asset.
    legacy_entries = [{key: value for key, value in entry.items() if key not in ("contentKinds", "r18")}
                      for entry in entries]
    legacy = {"format": "mgread-online-plugin-catalog", "schemaVersion": 1, "plugins": legacy_entries}
    (output_dir / "catalog.json").write_bytes(
        (json.dumps(legacy, ensure_ascii=False, separators=(",", ":")) + "\n").encode("utf-8"))
    return entries


def _write_entry(archive: zipfile.ZipFile, name: str, data: bytes) -> None:
    info = zipfile.ZipInfo(name, date_time=ZIP_TIME)
    info.compress_type = zipfile.ZIP_DEFLATED
    info.create_system = 3
    info.external_attr = (stat.S_IFREG | 0o644) << 16
    info.flag_bits |= 0x800
    archive.writestr(info, data, compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sources", type=Path, required=True, help="plugins/sources directory")
    parser.add_argument("--output", type=Path, help="output .mgplugins ZIP")
    parser.add_argument("--artifact-root", type=Path, help="optional root containing <source>/artifacts")
    parser.add_argument("--online-output", type=Path, help="write standalone plugins and versioned catalogs for a static repository")
    parser.add_argument("--release-base-url", help="HTTPS GitHub Release download URL used by --online-output")
    parser.add_argument("--include-packages-file", type=Path,
                        help="newline-delimited source directory names to include in release artifacts")
    parser.add_argument("--list-packages", action="store_true", help="print eligible package directories")
    args = parser.parse_args(argv)
    try:
        if args.list_packages:
            for project, _ in eligible_packages(args.sources):
                print(project.as_posix())
            return 0
        if args.output is None and args.online_output is None:
            parser.error("--output or --online-output is required unless --list-packages is used")
        include_names = None
        if args.include_packages_file is not None:
            include_names = {line.strip() for line in args.include_packages_file.read_text(encoding="utf-8").splitlines()
                             if line.strip()}
            if not include_names:
                raise ValueError("Package selection file is empty")
        if args.output is not None:
            entries = build_collection(args.sources, args.output, args.artifact_root, include_names)
            print(f"Created {args.output} with {len(entries)} plugins")
        if args.online_output is not None:
            if args.release_base_url is None:
                parser.error("--release-base-url is required with --online-output")
            online_entries = build_online_catalog(
                args.sources, args.online_output, args.release_base_url, args.artifact_root, include_names,
            )
            print(f"Created online catalog in {args.online_output} with {len(online_entries)} standalone plugins")
        return 0
    except (OSError, ValueError, zipfile.BadZipFile) as exc:
        print(f"source collection: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())

#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Builds the release archive of this package: <id>-<version>.zip (ADR 0015 form).

Usage: tools/build_release.py [--tag vX.Y.Z] [--out DIR]

The zip root is the package root (package.toml at the top, no wrapping folder). It holds
only package files, as regular files: package.toml, the definition, the model, scripts/*.lua,
textures/*.{png,jpg,jpeg,webp}, LICENSE, LICENSES/*.txt, README.md, CREDITS.md. The archive
is reproducible (sorted entries, fixed timestamps and permissions), so the same commit always
gives the same sha256.
With --tag the tag must be "v" + the manifest version. Prints the zip path and its sha256.
Needs Python 3.11+ (tomllib).
"""

from __future__ import annotations

import argparse
import hashlib
import sys
import tomllib
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FIXED_TIME = (1980, 1, 1, 0, 0, 0)  # earliest zip timestamp
TOP_LEVEL = ("package.toml", "LICENSE", "README.md", "CREDITS.md")
# Textures: only what the game loads (no KTX2; contract bus-linz-ag v1.3).
DIRECTORIES = {
	"scripts": (".lua",),
	"textures": (".png", ".jpg", ".jpeg", ".webp"),
	"LICENSES": (".txt",),
}


def fail(message: str) -> None:
	print(f"build_release: ERROR: {message}", file=sys.stderr)
	sys.exit(1)


def package_files(manifest: dict) -> list[str]:
	names = set(TOP_LEVEL)
	names.add(manifest["definition"])
	if "model" in manifest:
		names.add(manifest["model"])
	for directory, suffixes in DIRECTORIES.items():
		base = ROOT / directory
		if not base.is_dir():
			continue
		for path in base.rglob("*"):
			if path.is_dir() and not path.is_symlink():
				continue
			if path.suffix.lower() in suffixes or path.is_symlink():
				names.add(path.relative_to(ROOT).as_posix())
	for name in names:
		path = ROOT / name
		if path.is_symlink() or not path.is_file():
			fail(f"{name}: not a regular file")
	return sorted(names)


def main() -> None:
	parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
	parser.add_argument("--tag", help="release tag; must be v<manifest version>")
	parser.add_argument("--out", type=Path, default=ROOT / "dist", help="output directory (default: dist/)")
	args = parser.parse_args()

	with open(ROOT / "package.toml", "rb") as f:
		manifest = tomllib.load(f)
	package_id, version = manifest["id"], manifest["version"]
	if args.tag is not None and args.tag != f"v{version}":
		fail(f"tag {args.tag!r} does not match the manifest version {version!r} (expected 'v{version}')")

	model = manifest.get("model")
	if model is not None:
		with open(ROOT / model, "rb") as f:
			if f.read(4) != b"glTF":
				fail(f"{model}: not a binary glTF file (a Git LFS pointer? check out with LFS)")

	files = package_files(manifest)
	args.out.mkdir(parents=True, exist_ok=True)
	archive = args.out / f"{package_id}-{version}.zip"
	with zipfile.ZipFile(archive, "w") as zf:
		for name in files:
			info = zipfile.ZipInfo(name, FIXED_TIME)
			info.compress_type = zipfile.ZIP_DEFLATED
			info.external_attr = 0o100644 << 16  # regular file, rw-r--r--
			info.create_system = 3  # Unix, so the attributes are read as such
			zf.writestr(info, (ROOT / name).read_bytes(), compresslevel=9)

	digest = hashlib.sha256(archive.read_bytes()).hexdigest()
	print(f"archive: {archive}")
	for name in files:
		print(f"  {name}")
	print(f"sha256: {digest}")


if __name__ == "__main__":
	main()

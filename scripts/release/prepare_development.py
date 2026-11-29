#!/usr/bin/env python3
"""Prepare a local development ZIP without replacing existing release artifacts."""
import argparse
import json
import os
from pathlib import Path, PurePosixPath
import posixpath
import stat
import subprocess
import sys
import tempfile
import zipfile

from inspect_app import command, digest, inspect


def validate_zip(path):
    with zipfile.ZipFile(path) as archive:
        entries = archive.infolist()
        if len(entries) > 100_000 or sum(item.file_size for item in entries) > 1024 ** 3:
            raise ValueError('Development archive exceeds the verification budget')
        links, names = set(), set()
        for item in entries:
            name = PurePosixPath(item.filename)
            if (name.is_absolute() or '..' in name.parts or not name.parts
                    or name.parts[0] not in ['MacExplorer.app', '__MACOSX'] or str(name) in names):
                raise ValueError('Unsafe or duplicate archive path')
            names.add(str(name))
            if stat.S_ISLNK(item.external_attr >> 16):
                if item.file_size > 4096:
                    raise ValueError('Oversized archive link')
                target = archive.read(item).decode('utf-8')
                resolved = posixpath.normpath(posixpath.join(str(name.parent), target))
                if target.startswith('/') or not resolved.startswith('MacExplorer.app/'):
                    raise ValueError('Archive link escapes the app')
                links.add(name)
        for item in entries:
            if any(parent in links for parent in PurePosixPath(item.filename).parents):
                raise ValueError('Archive writes through a symlink')
        if archive.testzip() is not None:
            raise ValueError('Archive CRC verification failed')


def prepare(app, output_root, run=command):
    app, output_root = Path(app).absolute(), Path(output_root).absolute()
    original = inspect(app, run=run)
    final = output_root / original['version']
    if final.exists() or final.is_symlink():
        raise FileExistsError(f'{final} already exists; choose a new --output-root')
    output_root.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='.MacExplorer-prepare-', dir=output_root) as temporary:
        work = Path(temporary)
        copied = work / 'payload/MacExplorer.app'
        copied.parent.mkdir()
        run(['ditto', str(app), str(copied)])
        checked = inspect(copied, run=run)
        if checked['contentManifestSHA256'] != original['contentManifestSHA256']:
            raise ValueError('App changed while preparing the archive')
        publish = work / 'publish'; publish.mkdir()
        archive = publish / f'MacExplorer-{original["version"]}-development-macos-universal.zip'
        run(['ditto', '-c', '-k', '--keepParent', str(copied), str(archive)])
        validate_zip(archive)
        unpacked = work / 'unpacked'; unpacked.mkdir()
        run(['ditto', '-x', '-k', str(archive), str(unpacked)])
        unpacked_report = inspect(unpacked / 'MacExplorer.app', run=run)
        if unpacked_report['contentManifestSHA256'] != original['contentManifestSHA256']:
            raise ValueError('Extracted archive differs from the verified app')
        if inspect(app, run=run)['contentManifestSHA256'] != original['contentManifestSHA256']:
            raise ValueError('Source app changed during packaging')
        sha = digest(archive)
        (publish / 'checksums.txt').write_text(f'{sha}  {archive.name}\n')
        report = dict(unpacked_report, artifactKind='development-only', publicDistributionApproved=False,
                      archive=archive.name, archiveSHA256=sha, archiveBytes=archive.stat().st_size)
        (publish / 'verification.json').write_text(json.dumps(report, indent=2) + '\n')
        # Reserve a new directory atomically. Never overwrite an earlier artifact.
        final.mkdir()
        for name in [archive.name, 'checksums.txt', 'verification.json']:
            os.link(publish / name, final / name)
    return final


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app', type=Path, required=True)
    parser.add_argument('--output-root', type=Path, required=True)
    args = parser.parse_args()
    try:
        result = prepare(args.app, args.output_root)
        print(f'Prepared local DEVELOPMENT ONLY artifact: {result}')
    except (ValueError, OSError, subprocess.SubprocessError, zipfile.BadZipFile) as error:
        print(f'Development packaging failed: {error}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    raise SystemExit(main())

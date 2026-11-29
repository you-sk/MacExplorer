#!/usr/bin/env python3
"""Read-only artifact checks; a passing report is not runtime compatibility evidence."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import stat
import subprocess
import sys

from config import app_info

MACHO = {bytes.fromhex(value) for value in ['feedface', 'cefaedfe', 'feedfacf', 'cffaedfe', 'cafebabe', 'bebafeca', 'cafebabf', 'bfbafeca']}


def command(args):
    result = subprocess.run(args, capture_output=True, text=True, timeout=60)
    if result.returncode:
        raise ValueError(f'{args[0]} failed: {(result.stderr or result.stdout).strip()}')
    return result.stdout, result.stderr


def digest(path):
    with open(path, 'rb') as stream:
        value = hashlib.sha256()
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            value.update(chunk)
        return value.hexdigest()


def contents(app):
    """Include signed resources/permissions and internal links, without following links."""
    app = Path(app)
    base = app.resolve(strict=True)
    result = {}
    for folder, directories, files in os.walk(app, followlinks=False):
        for name in directories + files:
            item = Path(folder) / name
            relative = item.relative_to(app).as_posix()
            mode = item.lstat().st_mode
            if stat.S_ISLNK(mode):
                try:
                    valid = not os.path.isabs(os.readlink(item)) and item.resolve().is_relative_to(base)
                except (OSError, RuntimeError) as error:
                    raise ValueError(f'Invalid bundle link: {relative}') from error
                if not valid:
                    raise ValueError(f'Bundle link escapes the app: {relative}')
                result[relative] = ['link', os.readlink(item)]
            elif stat.S_ISREG(mode):
                result[relative] = ['file', stat.S_IMODE(mode), digest(item)]
            elif stat.S_ISDIR(mode):
                result[relative] = ['directory', stat.S_IMODE(mode)]
            else:
                raise ValueError(f'Unsupported bundle entry: {relative}')
    return result


def version(value):
    if not isinstance(value, str) or not re.fullmatch(r'\d+(\.\d+){1,2}', value):
        raise ValueError('Invalid minimum macOS version')
    parts = list(map(int, value.split('.')))
    return tuple(parts + [0] * (3 - len(parts)))


def inspect(app, mode='development', team=None, run=command):
    app = Path(app).absolute()
    if app.is_symlink() or not app.is_dir():
        raise ValueError('Expected a real app directory')
    before = contents(app)
    try:
        info = app_info(app / 'Contents/Info.plist')
    except (KeyError, TypeError, plistlib.InvalidFileException) as error:
        raise ValueError('Invalid app metadata') from error
    for key, expected in [('CFBundleName', 'MacExplorer'), ('CFBundleExecutable', 'Explorer'), ('CFBundlePackageType', 'APPL'),
                          ('SUAutomaticallyUpdate', False), ('SUEnableSystemProfiling', False)]:
        if info.get(key) != expected or (isinstance(expected, bool) and info.get(key) is not expected):
            raise ValueError(f'Unexpected {key}')
    if info.get('ExplorerDemo'):
        raise ValueError('A demo bundle is not a release artifact')
    minimum = info.get('LSMinimumSystemVersion')
    if version(minimum) != (14, 0, 0):
        raise ValueError('Declared minimum OS differs from the macOS 14 candidate baseline')
    for relative in ['Contents/Resources/LICENSE.txt', 'Contents/Resources/Licenses/Sparkle.txt']:
        if not (app / relative).is_file() or not (app / relative).stat().st_size:
            raise ValueError(f'Missing license: {relative}')
    required = [
        'Contents/Frameworks/Sparkle.framework/Versions/B/Sparkle',
        'Contents/Frameworks/Sparkle.framework/Versions/B/Autoupdate',
        'Contents/Frameworks/Sparkle.framework/Versions/B/Updater.app/Contents/MacOS/Updater',
        'Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices/Downloader.xpc/Contents/MacOS/Downloader',
        'Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices/Installer.xpc/Contents/MacOS/Installer',
    ]
    for relative in required:
        if relative not in before or before[relative][0] != 'file' or not (app / relative).stat().st_size:
            raise ValueError(f'Missing runtime payload: {relative}')
    # SwiftPM and Xcode can emit flat and Contents/Resources bundle layouts.
    resource_bundle = 'Contents/Resources/Explorer_ExplorerApp.bundle/'
    layouts = [[resource_bundle + base + language + '.lproj/Localizable.strings'
                for language in ['en', 'ja']] for base in ['', 'Contents/Resources/']]
    if not any(all(path in before and before[path][0] == 'file' and (app / path).stat().st_size
                   for path in layout) for layout in layouts):
        raise ValueError('Missing English or Japanese app resources')
    executable = 'Contents/MacOS/Explorer'
    if executable not in before or before[executable][0] != 'file':
        raise ValueError('Missing main executable')
    run(['codesign', '--verify', '--deep', '--strict', str(app)])
    code = []
    for relative, entry in sorted(before.items()):
        if entry[0] != 'file':
            continue
        path = app / relative
        with path.open('rb') as stream:
            magic = stream.read(4)
        if magic not in MACHO:
            continue
        architectures = run(['lipo', '-archs', str(path)])[0].split()
        if set(architectures) != {'arm64', 'x86_64'}:
            raise ValueError(f'Expected universal code: {relative}')
        metadata = run(['xcrun', 'vtool', '-show-build', str(path)])[0]
        targets = []
        for block in re.split(r'Load command \d+\n', metadata):
            if re.search(r'^\s*cmd LC_BUILD_VERSION$', block, re.M):
                targets += re.findall(r'^\s*minos\s+(\S+)', block, re.M)
            elif re.search(r'^\s*cmd LC_VERSION_MIN_MACOSX$', block, re.M):
                targets += re.findall(r'^\s*version\s+(\S+)', block, re.M)
        if len(targets) != len(architectures) or any(version(value) > version(minimum) for value in targets):
            raise ValueError(f'Code requires a newer or unrecognized OS: {relative}')
        code.append({'path': relative, 'architectures': architectures, 'minimumOSValues': targets, 'sha256': entry[2]})
    if not any(item['path'] == executable for item in code):
        raise ValueError('Main executable is not recognized Mach-O code')
    detail = ''.join(run(['codesign', '-dv', '--verbose=4', str(app)]))
    ad_hoc = 'adhoc' in detail.lower()
    if mode not in ['development', 'distribution']:
        raise ValueError('Unknown verification mode')
    if mode == 'distribution':
        if not team or not re.fullmatch(r'[A-Z0-9]{10}', team):
            raise ValueError('Distribution requires the expected Apple team ID')
        for item in code:
            signature = ''.join(run(['codesign', '-dv', '--verbose=4', str(app / item['path'])]))
            if ('adhoc' in signature.lower() or 'Authority=Developer ID Application:' not in signature
                    or f'TeamIdentifier={team}\n' not in signature + '\n'
                    or not re.search(r'^Timestamp=.+', signature, re.M) or '(runtime)' not in signature):
                raise ValueError(f'Developer ID, team, runtime or timestamp check failed: {item["path"]}')
            entitlements = run(['codesign', '-d', '--xml', '--entitlements', '-', str(app / item['path'])])[0]
            if entitlements.strip():
                values = plistlib.loads(entitlements)
                if not isinstance(values, dict) or values.get('com.apple.security.get-task-allow'):
                    raise ValueError('Distribution must not enable get-task-allow')
        run(['xcrun', 'stapler', 'validate', str(app)])
        run(['spctl', '--assess', '--type', 'execute', '--verbose=4', str(app)])
    after = contents(app)
    if before != after:
        raise ValueError('App changed during verification; no successful report was issued')
    fingerprint = hashlib.sha256(json.dumps(before, sort_keys=True).encode()).hexdigest()
    return {'schema': 1, 'verificationMode': mode, 'bundleID': info['CFBundleIdentifier'],
            'version': info['CFBundleShortVersionString'], 'build': str(info['CFBundleVersion']),
            'declaredMinimumOS': minimum, 'adHoc': ad_hoc, 'updatesEnabled': False,
            'notarization': 'ticket-and-gatekeeper-checked' if mode == 'distribution' else 'not-checked',
            'runtimeCompatibility': 'not-tested-by-this-tool', 'contentManifestSHA256': fingerprint, 'code': code}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('app', type=Path)
    parser.add_argument('--mode', choices=['development', 'distribution'], default='development')
    parser.add_argument('--team-id', default=os.environ.get('MACEXPLORER_TEAM_ID'))
    args = parser.parse_args()
    try:
        print(json.dumps(inspect(args.app, args.mode, args.team_id), indent=2))
    except (ValueError, OSError, subprocess.SubprocessError) as error:
        print(f'Artifact verification failed: {error}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    raise SystemExit(main())

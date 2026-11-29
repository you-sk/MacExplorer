import json
import os
from pathlib import Path
import plistlib
import shutil
import stat
import sys
import tempfile
import unittest
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'scripts/release'))
from inspect_app import contents, digest, inspect
from prepare_development import prepare, validate_zip

ROOT = Path(__file__).resolve().parents[2]


class ArtifactTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='macexplorer-artifact-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.app = self.root / 'MacExplorer.app'
        for relative in ['Contents/MacOS', 'Contents/Resources/Licenses']:
            (self.app / relative).mkdir(parents=True)
        self.info = plistlib.loads((ROOT / 'Support/Info.plist').read_bytes())
        self.write_info()
        (self.app / 'Contents/MacOS/Explorer').write_bytes(bytes.fromhex('cafebabe') + b'fixture only')
        (self.app / 'Contents/Resources/LICENSE.txt').write_text('test license')
        (self.app / 'Contents/Resources/Licenses/Sparkle.txt').write_text('test third-party license')
        for relative in ['Sparkle', 'Autoupdate', 'Updater.app/Contents/MacOS/Updater',
                         'XPCServices/Downloader.xpc/Contents/MacOS/Downloader', 'XPCServices/Installer.xpc/Contents/MacOS/Installer']:
            path = self.app / 'Contents/Frameworks/Sparkle.framework/Versions/B' / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(bytes.fromhex('cafebabe') + b'helper fixture')
        bundle = self.app / 'Contents/Resources/Explorer_ExplorerApp.bundle/Contents'
        bundle.mkdir(parents=True); (bundle / 'Info.plist').write_bytes(plistlib.dumps({}))
        for language in ['en', 'ja']:
            path = bundle / 'Resources' / (language + '.lproj') / 'Localizable.strings'
            path.parent.mkdir(parents=True); path.write_text('"Name" = "Name";')
        self.archs = 'x86_64 arm64'
        self.minimum = '14.0'
        self.signature = 'Signature=adhoc\nTeamIdentifier=not set\n'
        self.entitlements = {}
        self.fail = None
        self.calls = []

    def write_info(self):
        (self.app / 'Contents/Info.plist').write_bytes(plistlib.dumps(self.info))

    def tool(self, args):
        self.calls.append(args)
        if self.fail and self.fail in args:
            raise ValueError('injected verification failure')
        if args[0] == 'lipo':
            return self.archs, ''
        if args[:3] == ['xcrun', 'vtool', '-show-build']:
            return ''.join(f'Load command {index}\n cmd LC_BUILD_VERSION\n minos {self.minimum}\n sdk 27.2\n tool LD\n version 27106.1\n' for index in [1, 2]), ''
        if '-dv' in args:
            return '', self.signature
        if '--entitlements' in args:
            return plistlib.dumps(self.entitlements).decode(), ''
        return '', ''

    def signed(self):
        self.signature = 'Authority=Developer ID Application: Fixture\nTeamIdentifier=ABCDEF1234\nTimestamp=fixture\nflags=0x10000(runtime)\n'

    def test_development_report_does_not_claim_distribution_or_runtime(self):
        value = inspect(self.app, run=self.tool)
        self.assertTrue(value['adHoc'])
        self.assertEqual(value['notarization'], 'not-checked')
        self.assertEqual(value['runtimeCompatibility'], 'not-tested-by-this-tool')
        self.assertFalse(any('spctl' in command or 'stapler' in command for command in self.calls))
        self.assertEqual(value['code'][0]['minimumOSValues'], ['14.0', '14.0'])

    def test_wrong_identity_updater_and_demo_metadata_are_rejected(self):
        original = dict(self.info)
        for key, value in [('CFBundleIdentifier', 'io.bquick.explorer'), ('ExplorerUpdatesEnabled', True),
                           ('SUFeedURL', 'https://example.com/feed'), ('SUPublicEDKey', 'inherited'),
                           ('SUAutomaticallyUpdate', True), ('SURequireSignedFeed', False),
                           ('ExplorerDemo', True), ('LSMinimumSystemVersion', '15.0')]:
            with self.subTest(key=key):
                self.info = dict(original, **{key: value}); self.write_info()
                with self.assertRaises(ValueError): inspect(self.app, run=self.tool)

    def test_thin_binary_and_newer_helper_cannot_pass(self):
        self.archs = 'arm64'
        with self.assertRaises(ValueError): inspect(self.app, run=self.tool)
        self.archs = 'arm64 x86_64'; self.minimum = '15.0'
        with self.assertRaises(ValueError): inspect(self.app, run=self.tool)

    def test_missing_license_or_invalid_signature_is_not_success(self):
        path = self.app / 'Contents/Resources/LICENSE.txt'; path.unlink()
        with self.assertRaises(ValueError): inspect(self.app, run=self.tool)
        path.write_text('restored fixture'); self.fail = '--verify'
        with self.assertRaises(ValueError): inspect(self.app, run=self.tool)

    def test_missing_runtime_or_japanese_resources_cannot_pass(self):
        path = self.app / 'Contents/Frameworks/Sparkle.framework/Versions/B/Autoupdate'
        path.unlink()
        with self.assertRaises(ValueError): inspect(self.app, run=self.tool)
        path.write_bytes(bytes.fromhex('cafebabe'))
        strings = self.app / 'Contents/Resources/Explorer_ExplorerApp.bundle/Contents/Resources/ja.lproj/Localizable.strings'
        strings.unlink()
        with self.assertRaises(ValueError): inspect(self.app, run=self.tool)

    def test_flat_swiftpm_resource_bundle_is_also_verified(self):
        bundle = self.app / 'Contents/Resources/Explorer_ExplorerApp.bundle'
        for language in ['en', 'ja']:
            shutil.move(str(bundle / 'Contents/Resources' / (language + '.lproj')), str(bundle / (language + '.lproj')))
        self.assertEqual(inspect(self.app, run=self.tool)['verificationMode'], 'development')
        (bundle / 'ja.lproj/Localizable.strings').unlink()
        with self.assertRaises(ValueError): inspect(self.app, run=self.tool)

    def test_distribution_refuses_ad_hoc_before_ticket_or_gatekeeper_checks(self):
        with self.assertRaises(ValueError): inspect(self.app, 'distribution', 'ABCDEF1234', run=self.tool)
        self.assertFalse(any('stapler' in command or 'spctl' in command for command in self.calls))

    def test_expected_team_runtime_timestamp_ticket_and_gatekeeper_are_required(self):
        self.signed(); self.assertEqual(inspect(self.app, 'distribution', 'ABCDEF1234', run=self.tool)['notarization'], 'ticket-and-gatekeeper-checked')
        for altered in [self.signature.replace('ABCDEF1234', 'XXXXXXXXXX'), self.signature.replace('(runtime)', ''), self.signature.replace('Timestamp=fixture\n', '')]:
            self.signature = altered
            with self.assertRaises(ValueError): inspect(self.app, 'distribution', 'ABCDEF1234', run=self.tool)
            self.signed()
        for failure in ['stapler', 'spctl']:
            self.fail = failure
            with self.assertRaises(ValueError): inspect(self.app, 'distribution', 'ABCDEF1234', run=self.tool)
        self.fail = None; self.entitlements = {'com.apple.security.get-task-allow': True}
        with self.assertRaises(ValueError): inspect(self.app, 'distribution', 'ABCDEF1234', run=self.tool)

    def test_nested_code_must_also_use_the_expected_distribution_signature(self):
        self.signed()
        helper = self.app / 'Contents/Resources/Unsafe'
        helper.write_bytes(bytes.fromhex('cafebabe') + b'helper fixture')
        def unsigned_helper(args):
            if '-dv' in args and args[-1].endswith('/Unsafe'):
                return '', 'Signature=adhoc\n'
            return self.tool(args)
        with self.assertRaises(ValueError): inspect(self.app, 'distribution', 'ABCDEF1234', run=unsigned_helper)

    def test_external_links_and_changes_during_check_are_retained_and_rejected(self):
        outside = self.root / 'outside'; outside.write_text('keep external data')
        link = self.app / 'Contents/Resources/link'; link.symlink_to(outside)
        with self.assertRaises(ValueError): inspect(self.app, run=self.tool)
        self.assertEqual(outside.read_text(), 'keep external data'); link.unlink()
        def changing(args):
            if '-dv' in args: (self.app / 'Contents/Resources/changed').write_text('outside writer')
            return self.tool(args)
        with self.assertRaises(ValueError): inspect(self.app, run=changing)
        self.assertEqual((self.app / 'Contents/Resources/changed').read_text(), 'outside writer')

    def test_preexisting_output_is_never_overwritten(self):
        final = self.root / 'out' / self.info['CFBundleShortVersionString']; final.mkdir(parents=True)
        existing = final / 'checksums.txt'; existing.write_text('original checksums')
        before = contents(self.app)
        with self.assertRaises(FileExistsError): prepare(self.app, final.parent, run=self.tool)
        self.assertEqual(existing.read_text(), 'original checksums'); self.assertEqual(contents(self.app), before)
        self.assertFalse(any(command[0] == 'ditto' for command in self.calls))

    def test_packaging_copy_failure_does_not_change_source_or_publish_success(self):
        original = contents(self.app)
        def fail_copy(args):
            if args[0] == 'ditto':
                raise OSError(28, 'Injected ENOSPC')
            return self.tool(args)
        output = self.root / 'failure-output'
        with self.assertRaises(OSError): prepare(self.app, output, run=fail_copy)
        self.assertEqual(contents(self.app), original)
        self.assertFalse((output / self.info['CFBundleShortVersionString']).exists())

    def test_zip_rejects_traversal_escaping_links_duplicate_paths_and_link_children(self):
        for entries in [[('../escape', b'bad', False)], [('MacExplorer.app/link', b'/tmp/outside', True)],
                        [('MacExplorer.app/a', b'a', False), ('MacExplorer.app/./a', b'b', False)],
                        [('MacExplorer.app/link', b'destination', True), ('MacExplorer.app/link/child', b'bad', False)]]:
            archive = self.root / 'fixture.zip'
            with zipfile.ZipFile(archive, 'w') as output:
                for name, data, link in entries:
                    item = zipfile.ZipInfo(name); item.create_system = 3
                    item.external_attr = ((stat.S_IFLNK if link else stat.S_IFREG) | 0o755) << 16
                    output.writestr(item, data)
            with self.assertRaises(ValueError): validate_zip(archive)

    def test_legacy_load_command_is_parsed_without_treating_linker_version_as_minimum(self):
        def legacy(args):
            if 'vtool' in args:
                return 'Load command 1\n cmd LC_VERSION_MIN_MACOSX\n version 10.13\n sdk 14.0\nLoad command 2\n cmd LC_BUILD_VERSION\n minos 12.0\n tool LD\n version 1267.0\n', ''
            return self.tool(args)
        self.assertEqual(inspect(self.app, run=legacy)['code'][0]['minimumOSValues'], ['10.13', '12.0'])

    @unittest.skipUnless(sys.platform == 'darwin' and os.environ.get('MACEXPLORER_ARTIFACT_INTEGRATION') == '1', 'Opt in to package the owned local development app')
    def test_real_development_zip_roundtrip_and_existing_output_preservation(self):
        source = ROOT / 'build/MacExplorer.app'; before = contents(source)
        output = prepare(source, self.root / 'real-output')
        report = json.loads((output / 'verification.json').read_text())
        self.assertEqual(report['artifactKind'], 'development-only'); self.assertFalse(report['publicDistributionApproved'])
        self.assertEqual(digest(output / report['archive']), report['archiveSHA256'])
        self.assertEqual(contents(source), before)
        old = (output / 'checksums.txt').read_bytes()
        with self.assertRaises(FileExistsError): prepare(source, output.parent)
        self.assertEqual((output / 'checksums.txt').read_bytes(), old)
        print('ARTIFACT_ROUNDTRIP source=unchanged extraction=verified existingOutput=preserved bytes=' + str(report['archiveBytes']))

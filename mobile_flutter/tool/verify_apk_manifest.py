"""Check the built release APK, not the source that was supposed to produce it.

    python3 tool/verify_apk_manifest.py build/app/outputs/flutter-apk/app-release.apk

Everything here is a fact about the bytes that would ship, read from the merged
manifest and the binaries inside the APK:

  * the application is not debuggable;
  * cleartext HTTP is refused;
  * app data is excluded from backups;
  * a network security config is present, so the Java and native TLS stacks have
    a cleartext rule too;
  * our launcher activity is still exported, the nine dynamic-icon aliases
    are exported with only the default one enabled, and our own package
    exports nothing else;
  * the launch check survived obfuscation: the release digest is still in the
    Dart snapshot and in the dex, and the integrity channel is in the dex;
  * no service-role key or private key was baked into the package.

Third-party exported components are listed but do not fail the build: Firebase
messaging, Google sign-in and the profile installer each export one by design,
and their names move with their versions. A new one showing up in the log is
worth reading, which is why they are printed.

The manifest is read with androguard rather than aapt2. aapt2's `dump xmltree`
takes its options before the file, and getting that order wrong makes it print
nothing and exit 0, which once made this check report that a hardened build had
no hardening at all. A real XML tree cannot fail that way.
"""

import hashlib
import logging
import sys
import zipfile
from pathlib import Path
import xml.etree.ElementTree as ET

ANDROID = '{http://schemas.android.com/apk/res/android}'
LAUNCHER_ACTIVITY = 'com.quizspace.badawy.MainActivity'
# The dynamic launcher icons: one exported activity-alias per variant,
# only the default enabled in the shipped manifest (the app switches the
# enabled alias at runtime; the state survives updates).
ICON_ALIASES = {
    'com.quizspace.badawy.icon.Default',
    'com.quizspace.badawy.icon.Winter',
    'com.quizspace.badawy.icon.Spring',
    'com.quizspace.badawy.icon.Summer',
    'com.quizspace.badawy.icon.Autumn',
    'com.quizspace.badawy.icon.Ramadan',
    'com.quizspace.badawy.icon.EidFitr',
    'com.quizspace.badawy.icon.EidAdha',
    'com.quizspace.badawy.icon.NewYear',
}
OUR_PACKAGE = 'com.quizspace.badawy.'
COMPONENTS = ('activity', 'activity-alias', 'service', 'receiver', 'provider')
INTEGRITY_CHANNEL = b'io.quizspace.mobile/integrity'
RELEASE_DIGEST = b'f2a1d8d7baad1954579ead3a52454e957cc1523053f16749c7e71b5fe0d6cc68'
RELEASE_CERT_SHA256 = 'f2a1d8d7baad1954579ead3a52454e957cc1523053f16749c7e71b5fe0d6cc68'
SECRET_MARKERS = (
    b'service_role',
    b'SUPABASE_SERVICE',
    b'-----BEGIN PRIVATE KEY-----',
    b'-----BEGIN RSA PRIVATE KEY-----',
)


def manifest_root(apk):
    logging.disable(logging.CRITICAL)
    # androguard logs through loguru, which ignores the stdlib switch.
    try:
        from loguru import logger

        logger.remove()
    except Exception:
        pass
    try:
        from androguard.core.apk import APK
        from androguard.core.axml import AXMLPrinter
    except ImportError:
        raise SystemExit('androguard is missing: pip install androguard==4.1.4 before this check')
    archive = APK(str(apk))
    xml = AXMLPrinter(archive.get_file('AndroidManifest.xml')).get_xml()
    return ET.fromstring(xml)


def flag(element, name):
    value = element.get(ANDROID + name)
    if value is None:
        return None
    return value.strip().lower() == 'true'


def exported_components(application):
    names = []
    for component in application:
        if component.tag in COMPONENTS and flag(component, 'exported'):
            names.append((component.tag, component.get(ANDROID + 'name') or ''))
    return names


def signing_certificates(apk):
    """SHA-256 of every certificate the APK is actually signed with.

    This is the check the app runs at launch, applied to the bytes that would
    ship: the same certificate the package manager reports to the app is the one
    read out of the APK here, so a green run proves the launch check passes on
    this exact APK rather than only that the source compiles.
    """
    logging.disable(logging.CRITICAL)
    try:
        from loguru import logger

        logger.remove()
    except Exception:
        pass
    try:
        from androguard.core.apk import APK
    except ImportError:
        raise SystemExit('androguard is missing: pip install androguard==4.1.4 before this check')
    archive = APK(str(apk))
    return sorted({hashlib.sha256(cert.dump()).hexdigest() for cert in archive.get_certificates()})


def integrity_markers(apk):
    """Where the launch check survived into the shipped binaries."""
    found = {'dart_digest': False, 'dex_digest': False, 'dex_channel': False}
    with zipfile.ZipFile(apk) as archive:
        for entry in archive.namelist():
            if entry.endswith('libapp.so'):
                data = archive.read(entry)
                found['dart_digest'] = found['dart_digest'] or RELEASE_DIGEST in data
            elif entry.endswith('.dex'):
                data = archive.read(entry)
                found['dex_digest'] = found['dex_digest'] or RELEASE_DIGEST in data
                found['dex_channel'] = found['dex_channel'] or INTEGRITY_CHANNEL in data
    return found


def secrets_in(apk):
    hits = []
    with zipfile.ZipFile(apk) as archive:
        for entry in archive.namelist():
            if not entry.endswith(('.dex', '.so', '.json', '.xml', '.txt')):
                continue
            data = archive.read(entry)
            for marker in SECRET_MARKERS:
                if marker in data:
                    hits.append(f'{entry}: {marker.decode(errors="replace")}')
    return hits


def main():
    if len(sys.argv) < 2:
        raise SystemExit('usage: verify_apk_manifest.py <apk>')
    apk = Path(sys.argv[1])
    if not apk.exists():
        raise SystemExit(f'{apk} does not exist')

    root = manifest_root(apk)
    application = root.find('application')
    if application is None:
        raise SystemExit('the merged manifest has no application element')

    problems = []
    debuggable = flag(application, 'debuggable')
    if debuggable:
        problems.append('the application is debuggable')

    cleartext = flag(application, 'usesCleartextTraffic')
    if cleartext is not False:
        problems.append('usesCleartextTraffic is not false, so http:// is allowed')

    backups = flag(application, 'allowBackup')
    if backups is not False:
        problems.append('allowBackup is not false, so app data can leave the device in a backup')

    if not application.get(ANDROID + 'networkSecurityConfig'):
        problems.append('no networkSecurityConfig, so the platform TLS stack has no cleartext rule')

    exported = exported_components(application)
    # Merged-manifest names may be relative ('.icon.Default'); expand them
    # against our package before comparing.
    def expand(name):
        return OUR_PACKAGE[:-1] + name if name.startswith('.') else name
    exported_names = [expand(name) for _, name in exported]
    if LAUNCHER_ACTIVITY not in exported_names:
        problems.append(f'the launcher activity is not exported: {LAUNCHER_ACTIVITY}')
    aliases = {name for kind, name in zip([k for k, _ in exported], exported_names)
               if kind == 'activity-alias' and name in ICON_ALIASES}
    if aliases != ICON_ALIASES:
        problems.append(f'dynamic icon aliases missing or unexpected: {sorted(ICON_ALIASES ^ aliases)}')
    for component in application:
        if component.tag != 'activity-alias':
            continue
        name = expand(component.get(ANDROID + 'name') or '')
        if name in ICON_ALIASES and flag(component, 'enabled') is not (name.endswith('.Default')):
            problems.append(f'icon alias {name} has the wrong shipped enabled state')
    ours = [name for name in exported_names
            if name.startswith(OUR_PACKAGE) and name != LAUNCHER_ACTIVITY and name not in ICON_ALIASES]
    if ours:
        problems.append(f'our own package exports more than the launcher and icon aliases: {sorted(ours)}')

    markers = integrity_markers(apk)
    if not markers['dart_digest']:
        problems.append('the release digest is not in the Dart snapshot: the launch check did not make it into the build')
    if not markers['dex_digest']:
        problems.append('the release digest is not in the dex: the native verdict is missing')
    if not markers['dex_channel']:
        problems.append('the integrity channel is not in the dex: the platform side cannot be asked')

    certificates = signing_certificates(apk)
    if certificates != [RELEASE_CERT_SHA256]:
        problems.append(
            'the APK is not signed with the release certificate, so the launch check would stop it: '
            + (', '.join(certificates) if certificates else 'no signing certificate found')
        )

    for hit in secrets_in(apk):
        problems.append(f'a secret marker is inside the package: {hit}')

    print(f'manifest: debuggable={debuggable} cleartext={cleartext} allowBackup={backups} '
          f'networkSecurityConfig={bool(application.get(ANDROID + "networkSecurityConfig"))}')
    print(f'integrity markers: {markers}')
    print(f'signing certificate sha256: {certificates}')
    print('exported components:')
    for kind, name in exported:
        expanded = expand(name)
        marker = 'ours' if expanded == LAUNCHER_ACTIVITY else ('icon alias' if expanded in ICON_ALIASES else ('our package' if expanded.startswith(OUR_PACKAGE) else 'third party'))
        print(f'  {kind}: {name} ({marker})')

    if problems:
        for problem in problems:
            print(f'FAIL: {problem}', file=sys.stderr)
        return 1
    print('release package checks passed')
    return 0


if __name__ == '__main__':
    sys.exit(main())

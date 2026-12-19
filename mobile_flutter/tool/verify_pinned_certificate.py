"""Compare a signing certificate fingerprint with the one the app trusts.

The app refuses to talk to the backend unless the APK is signed with
releaseSigningCertificateSha256 (lib/security/app_integrity.dart). If that
constant and the keystore ever disagree, every real user would be locked out, so
CI checks the constant against the keystore and against the built APK before
anything is published.

Usage:
    python3 tool/verify_pinned_certificate.py --digest-file /tmp/apk-cert.txt
    python3 tool/verify_pinned_certificate.py --digest 46:CB:D9:...

The digest file is the output of `apksigner verify --print-certs` (SHA-256
digest line) or `keytool -list -v` (SHA256 line), piped through awk; the raw
digest can also be passed directly.
"""

import argparse
import re
import sys
from pathlib import Path

PINNED = re.compile(r"releaseSigningCertificateSha256\s*=\s*'([0-9a-fA-F]{64})'")


def normalize(value: str) -> str:
    cleaned = re.sub(r'[^0-9a-fA-F]', '', value)
    if len(cleaned) != 64:
        raise SystemExit(f'Not a SHA-256 certificate digest: {value.strip()!r}')
    return cleaned.lower()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('--digest')
    parser.add_argument('--digest-file')
    parser.add_argument('--source', default='certificate')
    args = parser.parse_args()

    if not args.digest and not args.digest_file:
        parser.error('pass --digest or --digest-file')

    source = Path(__file__).resolve().parents[1] / 'lib' / 'security' / 'app_integrity.dart'
    match = PINNED.search(source.read_text(encoding='utf-8'))
    if not match:
        raise SystemExit('releaseSigningCertificateSha256 not found in app_integrity.dart')
    expected = match.group(1).lower()

    raw = args.digest
    if raw is None:
        text = Path(args.digest_file).read_text(encoding='utf-8').strip()
        if not text:
            raise SystemExit(f'The {args.source} fingerprint file is empty')
        raw = text.splitlines()[0]

    actual = normalize(raw)
    # Always show both numbers: a check that fails without them costs a whole
    # release run to diagnose. Both sides are stripped of colons and lowercased
    # by normalize(), so formatting never decides the outcome.
    print(f'{args.source} certificate digest: found {actual}, expected {expected}')
    if actual != expected:
        print(f'The {args.source} certificate does not match the pinned release certificate.', file=sys.stderr)
        print(f'  pinned : {expected}', file=sys.stderr)
        print(f'  actual : {actual}', file=sys.stderr)
        print('Refusing to continue: an APK signed with this certificate would be refused by the app.', file=sys.stderr)
        return 1

    print(f'{args.source} certificate matches the pinned release certificate.')
    return 0


if __name__ == '__main__':
    sys.exit(main())

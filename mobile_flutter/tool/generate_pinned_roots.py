"""Rebuild lib/security/pinned_roots.dart from the certificates the hosts serve.

Run this when a host changes CA, or on a schedule to check that nothing moved:

    python3 tool/generate_pinned_roots.py          # rewrite the bundle
    python3 tool/generate_pinned_roots.py --check  # fail if the bundle is stale

Every host the app talks to is fetched with `openssl s_client`, its chain is
verified against the bundle this script would write, and the result is only
written when every host validates. Existing anchors are kept and new ones are
added, so a CA change shows up as an extra anchor rather than a silent swap.

A served chain sometimes stops at a cross-signed copy of a CA rather than at the
CA's own root: GitHub's edges hand out Sectigo E46 signed by USERTrust ECC, for
instance. A bundle holding only the cross-signed copy validates under `openssl
verify` but not under every TLS stack, so the chain is completed to the real
self-signed root from the machine's CA store before it is trusted, and every host
is then re-checked with a full `s_client` handshake.

Rotation, in order: run this, review the diff, ship a release. Users on the old
build keep working as long as their anchors still validate; that is why the old
anchor is kept instead of replaced.
"""

import argparse
import re
import subprocess
import sys
from pathlib import Path

HOSTS = [
    'quiz-space.live',
    'eqfrxrsstatryaetgerw.supabase.co',
    'api.github.com',
    'objects.githubusercontent.com',
]

ROOT = Path(__file__).resolve().parents[1]
TARGET = ROOT / 'lib' / 'security' / 'pinned_roots.dart'
CERT = re.compile(r'-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----', re.S)

HEADER = '''// GENERATED FILE - do not hand-edit.
//
// The certificate authorities this app trusts, and nothing else. Every HTTPS
// call the app makes goes through a client built from this bundle
// (see lib/security/pinned_http.dart), so a certificate from any other CA,
// including a proxy CA installed on the phone, is refused.
//
// Regenerate after a CA change with:
//   python3 tool/generate_pinned_roots.py
// Rotation rules: mobile_flutter/docs/SECURITY.md.

/// PEM bundle holding the pinned trust anchors.
const String pinnedCertificateAuthorities = r\'\'\'
'''


def fetch_chain(host):
    result = subprocess.run(
        ['openssl', 's_client', '-connect', f'{host}:443', '-servername', host, '-showcerts'],
        capture_output=True,
        text=True,
        input='',
        timeout=60,
    )
    chain = CERT.findall(result.stdout)
    if not chain:
        raise SystemExit(f'No certificate chain returned for {host}')
    return chain


def verify(host, chain, anchors):
    import tempfile

    with tempfile.TemporaryDirectory() as tmp:
        ca = Path(tmp) / 'ca.pem'
        leaf = Path(tmp) / 'leaf.pem'
        untrusted = Path(tmp) / 'untrusted.pem'
        ca.write_text('\n'.join(anchors) + '\n', encoding='utf-8')
        leaf.write_text(chain[0] + '\n', encoding='utf-8')
        untrusted.write_text('\n'.join(chain[1:]) + '\n', encoding='utf-8')
        command = ['openssl', 'verify', '-CAfile', str(ca), str(leaf)]
        if len(chain) > 1:
            command = ['openssl', 'verify', '-CAfile', str(ca), '-untrusted', str(untrusted), str(leaf)]
        result = subprocess.run(command, capture_output=True, text=True)
        if result.returncode != 0:
            raise SystemExit(f'{host} does not validate against the pinned bundle:\n{result.stdout}{result.stderr}')

def s_client_verifies(host, anchors):
    """A full handshake, the same question a phone's TLS stack asks.

    `openssl verify` alone is not enough: it accepts a cross-signed copy of a CA
    as a trust anchor, while a real handshake needs the chain to reach a root.
    """
    import tempfile

    with tempfile.TemporaryDirectory() as tmp:
        ca = Path(tmp) / 'ca.pem'
        ca.write_text('\n'.join(anchors) + '\n', encoding='utf-8')
        result = subprocess.run(
            ['openssl', 's_client', '-connect', f'{host}:443', '-servername', host,
             '-CAfile', str(ca), '-verify_return_error'],
            capture_output=True, text=True, input='', timeout=60,
        )
    output = result.stdout + result.stderr
    if result.returncode != 0 or 'Verify return code: 0 (ok)' not in output:
        line = next((row for row in output.splitlines() if 'Verify return code' in row), 'no verification line')
        raise SystemExit(f'{host} fails a real handshake against the pinned bundle: {line}')


def local_root_certificates():
    """The machine's CA store, used only to complete a chain to its real root."""
    paths = []
    try:
        import certifi  # noqa: PLC0415

        paths.append(certifi.where())
    except Exception:
        pass
    paths.append('/etc/ssl/certs/ca-certificates.crt')
    pems = []
    for path in paths:
        try:
            pems.extend(CERT.findall(Path(path).read_text(encoding='utf-8', errors='ignore')))
        except Exception:
            continue
    return pems


def _name(pem, field):
    import tempfile

    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / 'cert.pem'
        path.write_text(pem + '\n', encoding='utf-8')
        result = subprocess.run(
            ['openssl', 'x509', '-in', str(path), '-noout', f'-{field}'],
            capture_output=True, text=True,
        )
    text = result.stdout.strip()
    # openssl prints 'subject=...' / 'issuer=...'; compare the names themselves.
    return text.split('=', 1)[1].strip() if '=' in text else text


def complete_to_root(chain, anchors, roots):
    """Add the real self-signed root when a chain stops at a cross-signed CA."""
    top = chain[-1]
    for _ in range(3):
        if _name(top, 'subject') == _name(top, 'issuer'):
            return
        issuer = _name(top, 'issuer')
        match = next((root for root in roots if _name(root, 'subject') == issuer), None)
        if match is None:
            return
        if match not in anchors:
            anchors.append(match)
        top = match


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--check', action='store_true', help='fail instead of writing when the bundle would change')
    args = parser.parse_args()

    existing = CERT.findall(TARGET.read_text(encoding='utf-8')) if TARGET.exists() else []
    anchors = list(existing)
    roots = local_root_certificates()

    for host in HOSTS:
        chain = fetch_chain(host)
        top = chain[-1]
        if top not in anchors:
            anchors.append(top)
        complete_to_root(chain, anchors, roots)
        verify(host, chain, anchors)
        s_client_verifies(host, anchors)

    body = HEADER + '\n'.join(anchors) + '\n\'\'\';\n'
    current = TARGET.read_text(encoding='utf-8') if TARGET.exists() else ''
    if current == body:
        print(f'{TARGET} is current ({len(anchors)} anchors, {len(HOSTS)} hosts verified).')
        return 0
    if args.check:
        print('The pinned bundle is stale: run python3 tool/generate_pinned_roots.py', file=sys.stderr)
        return 1
    TARGET.write_text(body, encoding='utf-8')
    print(f'Wrote {TARGET} with {len(anchors)} anchors; {len(HOSTS)} hosts verified.')
    return 0


if __name__ == '__main__':
    sys.exit(main())

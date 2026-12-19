"""Prove the pinned bundle works for every host the app talks to, and that a
proxy certificate is refused.

Run before a release, and on every native CI run:

    python3 tool/verify_pinned_hosts.py quiz-space.live api.github.com
    python3 tool/verify_pinned_hosts.py --from-env AI_WORKER_URL --from-env SUPABASE_URL

Each host is checked twice, with a real TLS handshake rather than a certificate
comparison:

  1. against the bundle in lib/security/pinned_roots.dart, which must succeed;
  2. against a throwaway CA generated here, which must fail. That second check is
     the point: it is the same situation as a phone with mitmproxy's CA installed
     or a VPN that terminates TLS, and a bundle that passes it would be pinning
     nothing.

`--from-env NAME` takes the host from an environment variable so a build-time
secret (the AI worker URL) is checked without its value being printed: the log
names the variable, never the host.
"""

import argparse
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path
from urllib.parse import urlparse

ROOT = Path(__file__).resolve().parents[1]
BUNDLE_SOURCE = ROOT / 'lib' / 'security' / 'pinned_roots.dart'
CERT = re.compile(r'-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----', re.S)


def write_bundle(path):
    source = BUNDLE_SOURCE.read_text(encoding='utf-8')
    pems = CERT.findall(source)
    if not pems:
        raise SystemExit(f'No certificates found in {BUNDLE_SOURCE}')
    path.write_text('\n'.join(pems) + '\n', encoding='utf-8')
    return len(pems)


def handshake(host, cafile):
    """One real TLS handshake. Returns (verified, detail)."""
    result = subprocess.run(
        ['openssl', 's_client', '-connect', f'{host}:443', '-servername', host,
         '-CAfile', str(cafile), '-verify_return_error'],
        capture_output=True, text=True, input='', timeout=60,
    )
    output = result.stdout + result.stderr
    verified = result.returncode == 0 and 'Verify return code: 0 (ok)' in output
    detail = next((row.strip() for row in output.splitlines() if 'Verify return code' in row), 'no verification line')
    return verified, detail


def throwaway_ca(directory):
    """A stand-in for a proxy or VPN certificate authority."""
    key = Path(directory) / 'proxy.key'
    cert = Path(directory) / 'proxy.pem'
    subprocess.run(
        ['openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1',
         '-keyout', str(key), '-out', str(cert), '-subj', '/CN=Proxy Interception Test CA'],
        capture_output=True, text=True, check=True,
    )
    return cert


def host_from_url(value):
    parsed = urlparse(value if '//' in value else f'https://{value}')
    return parsed.hostname or ''


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('hosts', nargs='*', help='hosts to check, printed as given')
    parser.add_argument('--from-env', action='append', default=[],
                        help='read a URL from this environment variable; only the variable name is printed')
    parser.add_argument('--allow-failure', action='store_true',
                        help='report failures without failing the run')
    args = parser.parse_args()

    targets = [(host, host) for host in args.hosts]
    for name in args.from_env:
        value = os.environ.get(name, '').strip()
        if not value:
            print(f'{name}: not set, skipped')
            continue
        host = host_from_url(value)
        if not host:
            raise SystemExit(f'{name} is set but does not contain a host')
        targets.append((name, host))

    if not targets:
        raise SystemExit('Nothing to check: pass hosts or --from-env NAME')

    failures = []
    with tempfile.TemporaryDirectory() as tmp:
        tmpdir = Path(tmp)
        pinned = tmpdir / 'pinned.pem'
        count = write_bundle(pinned)
        proxy = throwaway_ca(tmp)

        for label, host in targets:
            verified, detail = handshake(host, pinned)
            if not verified:
                failures.append(f'{label}: the pinned bundle refuses this host ({detail}). '
                                f'Run python3 tool/generate_pinned_roots.py and ship a release.')
                print(f'{label}: FAIL against the pinned bundle ({detail})')
                continue

            intercepted, _ = handshake(host, proxy)
            if intercepted:
                failures.append(f'{label}: a proxy certificate was accepted, so pinning is not working.')
                print(f'{label}: FAIL, a proxy CA was accepted')
                continue

            print(f'{label}: ok, pinned bundle accepted and a proxy CA refused')

    print(f'{len(targets)} host(s) checked against a {count}-anchor bundle.')
    if failures:
        for failure in failures:
            print(failure, file=sys.stderr)
        return 0 if args.allow_failure else 1
    return 0


if __name__ == '__main__':
    sys.exit(main())

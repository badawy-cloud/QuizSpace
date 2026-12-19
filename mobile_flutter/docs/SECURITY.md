# Native app security

What the Flutter app does to resist tampering, what it does not do, and how to
change it without locking people out. The web app is a separate surface and is
not covered here.

## What the app checks at launch

The APK's signing certificate is read from Android's package manager, not from
anything bundled in the app, and compared with the release certificate pinned in
`lib/security/app_integrity.dart`:

- `CN=QuizSpace, O=QuizSpace, C=EG`
- SHA-256 `f2a1d8d7baad1954579ead3a52454e957cc1523053f16749c7e71b5fe0d6cc68`

A release build whose certificate does not match, or that runs as a different
package, shows a screen saying the copy was modified and offers the official
releases page. It never reaches Firebase, Supabase or the worker, and it does not
crash or exit silently.

The verdict is computed twice, once in Dart and once in the generated Kotlin
(`tool/prepare_native_permissions.py`), and either side saying "modified" is
enough to block. Patching the check out of one of them leaves the other standing,
so it takes edits in both the dex and the Dart snapshot rather than one function.

Two deliberate choices:

- **Debug and profile builds skip the check.** They are signed with the debug
  key; enforcing it there would break development and device testing.
- **A missing answer is not a failure.** If the platform reports no certificate,
  the app carries on. Locking out a phone whose package manager answers oddly is
  the failure we refuse to cause.

## What this stops, and what it does not

It stops the common case: someone unpacks the APK, changes something, rebuilds
and signs with their own key, then hands it out as Quiz Space. That build cannot
talk to the backend.

It does **not** stop someone who patches the Dart or native check out of the
binary. There is no Play Integrity here (the app ships as an APK from GitHub
releases, not through Play), so the app cannot prove to the server that it is
genuine. The real protection for accounts remains server-side: Firebase ID token
verification, RLS, the session function's own checks and rate limits. Treat the
client check as a raised bar, not a wall.

## Transport pinning

Every HTTPS call the app makes goes through a client built from
`lib/security/pinned_roots.dart`, which holds only the certificate authorities
that serve the app's hosts:

| Host | Serves |
| --- | --- |
| `quiz-space.live` | Cloudflare, Google Trust Services |
| `<project>.supabase.co` | Supabase, Google Trust Services |
| `api.github.com` | Sectigo |
| `objects.githubusercontent.com` | Let's Encrypt (ISRG) |

A certificate from any other authority is refused, including a proxy CA
installed on the phone (Charles, mitmproxy, Burp, a school or corporate
interception profile), so API traffic and tokens cannot be read or rewritten
that way.

**What is pinned is the root set, not intermediates and not leaf certificates.**
Every anchor in the bundle is a CA root certificate (four distinct roots, plus
the cross-signed forms the hosts serve). That is the defensible form: a leaf
renewal, which happens every few months, changes nothing here, because the new
leaf still chains to a pinned root. Only a change of certificate authority
touches the bundle, and that is what the kill switch below exists for.

### The AI worker is pinned too

Cosmo and the whiteboard talk to the AI worker, whose URL arrives as a build-time
secret rather than something the source can name. That used to be the reason to
leave those calls on the platform trust store. It no longer is: the pinned client
is built from a bundle of certificate authorities, not of host names, so pinning
those calls names nothing and leaks nothing. The worker's chain terminates in GTS
Root R4, which the bundle already holds for `quiz-space.live`, and
`tool/verify_pinned_hosts.py` proves it on every CI run.

This matters more than the rest of the API surface, not less: Cosmo carries the
player's own questions and uploaded files, which is the last traffic that should
be readable through a proxy CA on the phone.

The trade-off is real and is covered by the kill switch below. If the worker ever
moves to an authority outside the bundle, those calls refuse to connect and the
fix is `config/security.json`, not a release.

`tool/generate_pinned_roots.py` rebuilds the bundle: it fetches each host's
chain, verifies it against the bundle it would write, and only writes when every
host validates. Run it with `--check` to test whether the bundle is stale.

One detail that bit once: a host can serve a chain that stops at a *cross-signed*
copy of a CA rather than at its own root. GitHub's edges hand out Sectigo E46
signed by USERTrust ECC, so a bundle holding only E46 validates under
`openssl verify` but fails a real handshake, which is what a phone does. The
script now completes such a chain to the self-signed root and then re-checks every
host with a full `s_client` handshake before writing.

`tool/verify_pinned_hosts.py` is the gate in CI. For every host it does two
handshakes: one against the bundle, which must succeed, and one against a
throwaway CA generated on the spot, which must fail. The second is the one that
proves pinning works at all: it is exactly the mitmproxy or VPN-termination case,
and a bundle that accepted it would be pinning nothing.

### The kill switch

Pinning can be turned off without shipping a build. The app reads
`mobile_flutter/config/security.json` from the repository
(`raw.githubusercontent.com`, plain client, 4 second timeout) in the background
and looks at `pinning`:

The read never holds up the first frame. The app renders, and the answer applies
to every request made after it arrives; until then the app is pinned. The
Supabase SDK gets a client that picks pinned or plain per request for exactly
that reason, so a switch that lands after startup still takes effect.

- `true` (the committed value): pinning is enforced.
- `false`: the app connects with the platform trust store for that run.
- unreadable, timed out, 404 or unparsable: **the app connects unpinned**. Failing
  open is deliberate. A theoretical man in the middle on a phone app costs less
  than the product being unreachable for everyone with no way to fix it from here.

So a CA change or a bad pin is recovered by editing one file, not by a release.
The honest cost: an attacker who can intercept traffic can also block that one
request and get an unpinned session. Pinning here defends against a proxy or a
rogue authority installed on the phone; it does not defend against an attacker
who owns the network path, and this switch trades a little of that for never
being able to brick the app.

### Rotating a pin

A pinned app with a stale bundle cannot connect, so rotation is a release, not a
server change.

1. Run `python3 tool/generate_pinned_roots.py`. It keeps existing anchors and
   adds the new one, so old and new builds both validate.
2. Review the diff. A new certificate that is not a CA the hosts should use is a
   reason to stop and look, not to commit.
3. Ship a release. The old anchor stays in the bundle until no supported build
   needs it; removing it is a separate, later change.

If a host is added (a new API domain), add it to `HOSTS` in that script and
regenerate. A host the bundle does not cover fails its handshake, which the app
reports as a stopped secure connection rather than "no internet" - and the kill
switch is the way out if that ever happens in the field.

## The package itself

The merged manifest is checked after the build, from the APK
(`tool/verify_apk_manifest.py`), because a check on the generated source would
pass even if a plugin merged in something else:

- `android:debuggable` must be false.
- `android:usesCleartextTraffic="false"`, so no `http://` call works anywhere in
  the app, whatever a plugin tries.
- `android:allowBackup="false"`, so app data and preferences do not travel to
  another phone through a backup nobody asked for.
- `android:networkSecurityConfig` points at a config that refuses cleartext for
  every domain and trusts only system certificates. This is the layer that covers
  the Java and native TLS stacks (Firebase, DownloadManager) which the Dart-side
  pinning cannot reach.
- The only exported components must be ours. The launcher activity has to be
  exported for the app to have an icon to tap; anything else exported is a door
  opened by a plugin and is reported by name.
- No service-role key or private key may appear inside the package. The Supabase
  anon key is public by design and is expected there; a service-role key never is.

All of that is set by `tool/patch_android_manifest.py` on every CI run, since
`android/` is generated rather than committed.

## Signing

The release APK is signed with the v2 and v3 schemes from the same keystore
(`tool/prepare_android_signing.py` asks for v1, v2 and v3 explicitly, and the
build that CI produced on 9 Dec reports v2 true, v3 true, v1 false: at minSdk 24
v1 is not needed, and the build drops it). The certificate never changes, so
updates install over the previous APK.

CI refuses to publish when the keystore certificate, the built APK certificate
and `releaseSigningCertificateSha256` do not all agree
(`tool/verify_pinned_certificate.py`), and refuses an APK that is not both v2 and
v3 signed. A certificate change would lock every installed app out, so it must
ship as a new package or not at all.

## Storage and logs

- The Supabase session is kept in the Android keystore through
  `flutter_secure_storage` (`lib/security/secure_session_storage.dart`), not in
  plain SharedPreferences. If the keystore is unavailable the session is kept in
  memory for the run instead of the app failing to start.
- Firebase's own token storage is managed by the Firebase SDK.
- No credentials are compiled into the app. The Supabase URL and publishable key
  arrive through `--dart-define`; the publishable key is public by design. The
  worker URL is a build-time define too.
- Release builds write no app logs: the push service's `debugPrint` calls are
  behind `kDebugMode` and the Supabase SDK's debug logging is turned off.

## Shrinking

R8 minification and resource shrinking are on for release, with keep rules
written by `tool/prepare_android_proguard.py` for everything reached
reflectively or from native code (Flutter engine and plugins, the app's Android
classes, JNI methods, `@JavascriptInterface`, `Parcelable.Creator`, enums).

**Dart obfuscation is deliberately not enabled yet.** `--obfuscate` without
working symbol upload turns every Dart stack trace in crash reports into
unreadable frames, which is worse than the current state. When the Crashlytics
symbol upload is live, add to both `mobile-native-ci.yml` and
`mobile-release.yml` on the release build step:

```yaml
        run: >-
          flutter build apk --release
          --obfuscate
          --split-debug-info=build/symbols
          --build-name=... --build-number=...
          --dart-define=...
```

and upload `build/symbols` as an artifact in the same job, then upload those
symbols to Crashlytics. Keep the symbols for the life of the release: without
them a trace cannot be read back.

## Root, emulator and hook signals

`MainActivity` reports emulator fingerprints, `test-keys`, common `su` paths and
Frida gadget paths. They are **evidence only**: nothing blocks a person because
of them, because a rooted phone is a normal phone for many people and an
emulator is where we test. If a stronger response is ever wanted, it belongs in a
server-side decision with a real signal behind it, not in a client check.

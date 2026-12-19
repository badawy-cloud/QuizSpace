# Working on the Quiz Space Flutter app

Read this before changing anything under `mobile_flutter/`. It describes the app
as it is today, not as a template says it should be.

## What this is

The native Android app for Quiz Space, shipped as an APK through GitHub releases
(`native-uat-<N>` tags). Arabic-first and RTL. It talks to the same Supabase
project and Cloudflare worker as the web app.

## The stack, as it actually is

| Concern | What the app uses | Not used |
|---|---|---|
| State | `StatefulWidget` + `setState`, screen-owned | Riverpod, Bloc, Provider, GetX |
| Data | `lib/data/quizspace_repository.dart` (one repository) | generated clients, Drift |
| Navigation | `lib/screens/native_app_shell.dart` (hybrid: floating bottom bar + grouped drawer + contextual top bar), `Navigator` | go_router |
| Session | Firebase ID token -> edge function `mobile-firebase-session-v2` | Supabase client sessions |
| Storage | `shared_preferences`, `flutter_secure_storage` | Drift, Hive, Isar |
| Strings | Arabic written inline in the widget | ARB files, gen-l10n |
| Transport | `lib/security/pinned_http.dart` (certificate pinning) | plain `http` calls |
| Auth | `firebase_auth` + `google_sign_in` | Supabase auth UI |
| Push | `firebase_messaging` + `lib/services/push_service.dart` | FCM HTTP v1 (blocked: no service account yet) |

Two consequences worth stating plainly:

- **Do not introduce Riverpod, Bloc, Provider, go_router or Drift to "improve"
  the structure.** The app has its own structure and it works. A state-management
  rewrite is a product decision, not a code-style fix.
- **Do not add gen-l10n/ARB** unless asked. Every string is Arabic today, in the
  widget, next to the thing it labels.

## House rules

- `const` wherever it is legal; `StatelessWidget` unless the screen owns state.
- Extract a small `Widget` class instead of a `Widget _buildX()` method.
- No I/O, formatting or `DateTime.now()` inside `build()`.
- Dispose every controller, timer and subscription.
- Every `await` in a `State` is followed by a `mounted` check before `setState`.
- Colours and text styles come from `lib/design/qs_tokens.dart`, never a literal hex.
- Errors the user can see are Arabic, short, and say what to do next.

## RTL and Arabic

- Use `EdgeInsetsDirectional`, `AlignmentDirectional`, `TextAlign.start`. Never
  `left`/`right` in layout. (The codebase has one `EdgeInsetsDirectional` today;
  new code should not add more hardcoded sides.)
- Mirror direction-carrying icons (back, forward, chevron).
- Mixed Arabic + Latin in one line ("QuizSpace", URLs, scores) needs bidi
  isolation or it renders in the wrong order. Check it on the device, not in a
  preview.
- Test Arabic text at the longest string you expect, not the shortest.

## Tests and CI

- `test/` holds `flutter_test` unit and widget tests. Run `flutter test`.
- `integration_test/` holds device tests that run on an Android emulator in
  GitHub Actions through `flutter drive`: launch, the Arabic sign-in screen, a
  quiz run.
- `patrol_test/` holds the device tests that need the OS itself — the
  notification-permission dialog and the notification shade, which are native
  windows and not widgets. Run them with `patrol test` on a device or emulator.
- `flutter analyze` must be clean. There is no `analysis_options.yaml` in this
  package, so only the default lints run.
- `.github/workflows/mobile-native-ci.yml` gates every push that touches
  `mobile_flutter/`. The emulator workflow is dispatch and release only.

## Navigation

The drawer, the bottom bar and the top bar are designed for mobile and are
not mirrored from the web sidebar. Youssef decided this on 2026-12-13 —
Flutter is the original, better than web — explicitly overriding the old
"do not touch the sidebar and the top bar" rule, which was removed in the
same commit as the hybrid navigation (floating bottom bar for الرئيسية /
استكشاف / المكافآت والألعاب / حسابي, grouped drawer carrying every
destination, contextual top bar). Do not revert to web parity. The
notification bell stands only because a real notifications inbox
(«الإشعارات», with its unread count) stands behind it.

## Do not touch

- The `.agents/` folder at the repo root (the owner's own skills).
- Release numbering, release tags, or any published APK.
- The quiz generate/extract button in the web app.

## Guidance that applies here

`docs/agent-guidance/` holds the Flutter rules and skills that were checked
against this app and kept. Read the one that matches the task:

| Task | Read |
|---|---|
| Any Flutter or Dart code | `docs/agent-guidance/skills/flutter-best-practices/SKILL.md` |
| Naming, style, doc comments, imports | `docs/agent-guidance/skills/effective-dart/SKILL.md` |
| Overflow, unbounded constraints, layout errors | `docs/agent-guidance/skills/flutter-errors/SKILL.md` |
| Sign-in, auth state, auth errors | `docs/agent-guidance/skills/firebase-auth/SKILL.md` |
| Push notifications, tokens, notification taps | `docs/agent-guidance/skills/firebase-messaging/SKILL.md` |
| Writing an end-to-end or native-UI test | `docs/agent-guidance/skills/patrol-e2e-testing/SKILL.md` |
| Async code, futures, `mounted`, disposal | `docs/agent-guidance/skills/async-safety/SKILL.md` |

`docs/agent-guidance/README.md` says where each one came from and what was
deliberately left out.

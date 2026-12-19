# Agent guidance for the Flutter app

Seven rules files, picked from two open-source collections and checked against
this app. They live here so an agent working in `mobile_flutter/` reads them
without installing anything.

## Where they came from

| Upstream | Commit | Licence |
|---|---|---|
| [evanca/flutter-ai-rules](https://github.com/evanca/flutter-ai-rules) | `50217df7cb7e4da404b2ed4707c3a8411eec3769` | MIT |
| [zakariaf/Flutter-Skills](https://github.com/zakariaf/Flutter-Skills) | `e073e5ea10c963d2c52ab1e423bd314c28a56154` | MIT |

Each file is the upstream `SKILL.md` unchanged, with a short header naming its
source. Upstream `references/` and `scripts/` are **not** copied here. Install
the full set into an agent with `npx skills add evanca/flutter-ai-rules` or
`npx skills add zakariaf/Flutter-Skills` if you want those.

## Kept, and why

| Skill | Source | Why it fits this app |
|---|---|---|
| `flutter-best-practices` | evanca | Broad, official-docs-derived rules for screens, widgets, layers and tests. It says to follow the surrounding code rather than rewrite it, so it does not argue for a restructure. |
| `effective-dart` | evanca | Naming, style, doc comments. Pure Dart, no stack assumptions. |
| `flutter-errors` | evanca | Overflow and unbounded-constraint fixes. This app has dense Arabic layouts, RTL text and long strings, which is exactly where these come from. |
| `firebase-auth` | evanca | The app signs in with `firebase_auth` and `google_sign_in` and exchanges the ID token for a mobile session. |
| `firebase-messaging` | evanca | Push is live work: `push_service.dart`, token registration through the edge function, tap-to-deep-link. |
| `patrol-e2e-testing` | evanca | The device tests run on an emulator and need native UI (permission dialogs, notification shade). This is the framework used for that. |
| `async-safety` | Flutter-Skills | The app is a stack of async service calls. This covers the `mounted` guard after every `await`, the dropped-`Future` callback hole, and disposal. |

## Left out, and why

| Not kept | Why |
|---|---|
| `state-management-riverpod`, `provider`, `bloc`, `flutter-change-notifier` | The app has none of these. It uses `StatefulWidget` and one repository. |
| `persistence-drift`, `run-migration` | Storage is `shared_preferences` and `flutter_secure_storage`. No database. |
| `navigation-and-routing` | The app uses its own shell and `Navigator`, not go_router. |
| `i18n-rtl-l10n` | Written for a gen-l10n/ARB pipeline. Every string here is inline Arabic. Its RTL layout rules are summarised in `AGENTS.md` instead. |
| `flutter-architecture`, `architecture-feature-first`, `project-structure-and-packages` | They prescribe a folder layout for a new app. This one already has a structure. |
| `widget-composition`, `testing-strategy`, `widget-golden-and-a11y-testing`, `custom-canvas-and-gestures`, `motion-and-haptics`, `ui-states-and-feedback`, `dart3-idioms-and-coding-standards` | Good material, but their core rules assume Riverpod/Drift view models. Pulling them in would push a stack change through the back door. Install the upstream set if you want to read them. |
| `ads-and-iap-monetization`, `release-and-store-shipping` | Subscriptions are sold on the web, and releases here are custom `native-uat-<N>` tags with their own policy. |
| `lint-and-style-config` | It adds `very_good_analysis`. Worth considering, but that is a decision about this repo's lint gate, not a rules file to drop in. |

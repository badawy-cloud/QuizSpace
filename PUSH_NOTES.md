# Push notifications for the Flutter app, state at 2026-12-13 (first written 2026-12-09)

## What exists on the web side
- supabase/functions/dispatch-notification-push sends **Web Push** (web-push + VAPID) to public.push_subscriptions rows (endpoint, p256dh, auth).
- send-promotion-push and send-daily-engagement-reminders feed it.
- supabase/migrations/20261128230000_push_notification_pipeline.sql builds the notification table, push_emit_notification() and the trigger.
- src/lib/pushManager.ts, src/lib/pushConfig.ts are the browser side.
- No FCM anywhere: no firebase_messaging, no device token table, no FCM send.

## Done on 2026-12-09 (Flutter side, uncommitted)
- mobile_flutter/pubspec.yaml: firebase_messaging ^16.7.1 added.
- Supabase: table public.device_tokens created (id, user_id -> users(id), token unique, platform, app_version, created_at, last_seen_at) with RLS policies for authenticated own-row access and an index on user_id. Empty.

## The constraint that decides the design
The app never holds a Supabase session. Every call goes through the edge function
mobile-firebase-session-v2 authenticated with a **Firebase ID token** (see
QuizSpaceRepository._invokeMobileSession). So the client cannot write
device_tokens directly with auth.uid(); the write must happen server-side.

## Done later the same evening
- Table recreated with the right key shape: device_tokens.user_id is TEXT referencing
  public.users(uid) (the app identity is users.uid TEXT, not users.id), token unique,
  RLS on, index on user_id. Empty.
- supabase/functions/mobile-firebase-session-v2 now has register_device_token and
  unregister_device_token actions (upsert on token, delete scoped to the resolved
  app uid). DEPLOYED and live.
- Client: mobile_flutter/lib/services/push_service.dart (permission, token, register on
  sign-in and on token refresh, unregister on sign out, tap -> DeepLinkService.deliver),
  QuizSpaceRepository.registerDeviceToken/unregisterDeviceToken, DeepLinkService.deliver,
  and _AuthGate in main.dart starts and stops it with the auth state. flutter analyze clean.
- The credential question is answered: PUSH_SERVICE_ROLE_KEY is a 219-character JWT,
  not a Google service account JSON. It is not an FCM credential. FCM HTTP v1 sending
  is BLOCKED until a Firebase service account (project_id, client_email, private_key)
  is added to the project's secrets. The web push pipeline does not need it.

# Chest render, state at 2026-12-09 21:13

The chest is the web's own GLB, rendered to a transparent PNG sequence and played in Flutter.

- Source: public/box/chest.glb (meshes chest + lid, clips open/close/open-close, material colormap,
  texture public/box/Textures/colormap.png).
- Renderer: tool/chest_viewer.html (three.js + GLTFLoader + RoomEnvironment) driven by
  tool/render_chest.mjs (puppeteer, static file server on 127.0.0.1, one fresh page per rig).
  Run: node tool/render_chest.mjs /tmp/qs /tmp/chest_frames 12   (~30s for both themes)
  Chrome flags that actually give WebGL here: --no-sandbox --use-gl=angle --use-angle=swiftshader
  --enable-unsafe-swiftshader --ignore-gpu-blocklist. The old --use-gl=swiftshader loses the context.
- Look: stylised, not photoreal. NoToneMapping, one key + teal rim, environment intensity 0.3-0.45,
  roughness 0.34, metalness 0.95 with a metalness map built from the texture's coral pixels, the
  coral darkened toward bronze, a dim teal bounce inside the lid, a baked contact pool plus a soft
  directional shadow.
- Output: /tmp/chest_frames/chest-{light,dark}-closed.png and -open-01..12.png at 960,
  copied and downscaled to 600 into mobile_flutter/assets/chest/chest-{light,dark}-00..12.png
  (26 files, 3.4 MB), registered in pubspec as assets/chest/.
- App: lib/design/qs_chest_frames.dart (QsChestFrames, plays 01..12 when open, holds frame 00 when
  closed, picks the rig from the theme) wired into MysteryBoxScreen in place of the drawn QsChestArt.
- The latch in the OPEN state is still bright orange and the parent called it out. Two
  approaches failed and should not be repeated: darkening the texture's coral pixels toward
  bronze, and a much harder darkening applied only to the open frames. Both left the latch
  unchanged, so it is not driven by the pixels the hue test catches. The model has one
  material, one texture, no vertex colours (POSITION/NORMAL/TANGENT/TEXCOORD_0 only).
  Next route: find the latch faces in the lid mesh and hide them for the open frames, or
  paint that UV region in the texture directly. Open frames use window.setFittingsDark(true)
  as the hook for whichever approach wins.
- Known: the contact pool is dark on transparency, so it grounds the chest on the light card and
  nearly disappears on the dark one. A dark-only pool variant is the fix if the parent asks.

## Next steps
1. Extend supabase/functions/mobile-firebase-session-v2 with actions
   `register_device_token` (token, platform, app_version) and `unregister_device_token`,
   resolving the user from the verified Firebase token, then upserting on token.
2. Client: lib/data/push_service.dart, request permission, read the FCM token,
   call the new action on sign-in and on token refresh, unregister on sign out.
3. Tap routing: FirebaseMessaging.onMessageOpenedApp + getInitialMessage ->
   navigate to the payload's screen, notification detail as the fallback.
4. Send path: WRITTEN but NOT DEPLOYED. supabase/functions/dispatch-notification-push
   now carries an FCM HTTP v1 branch (service account JWT -> OAuth token -> per-device
   send, prunes UNREGISTERED tokens, isolates its own failures so web push never depends
   on it) and no longer bails out when a user has no web subscriptions. It reads the
   credential from FCM_SERVICE_ACCOUNT_JSON, which does not exist yet. Bundles clean
   (checked by deploying a copy under a throwaway name, then deleting it). Deploy it the
   day the service account lands, then send one real notification and watch a phone.
   Note: dispatch-notification-push was last deployed 2026-12-09 18:49 by something that
   is not this thread, so re-read the live version before deploying over it.
   Credential: CHECKED, and it does not exist. On 2026-12-13 the deploy lane
   scanned all 13 edge-function secrets in the project, including every value for
   the strings `service_account` and `private_key` under any name. What is
   actually stored:
   - PUSH_SERVICE_ROLE_KEY: a 64-character non-JSON shared secret. Not a Google
     credential, whatever its name suggests.
   - PUSH_DISPATCH_SECRET: the same shape.
   - No FCM_SERVICE_ACCOUNT_JSON, and no FIREBASE_* secret of any kind.
   Nothing in the repo reads either of the two that exist, so they are dead weight
   until someone says otherwise. Do not rotate or reuse them.
   An earlier version of this note described PUSH_SERVICE_ROLE_KEY as a
   219-character JWT. That was wrong; the value is a 64-character opaque string.

## Blocked on one thing: a Firebase service-account key
Both the FCM send path above and the custom-token bridge (an app sign-in for a
member whose account was born on the website, which needs to mint a Firebase
custom token server-side) read a Google service-account JSON with `project_id`,
`client_email` and `private_key`. No such credential exists in the project, so
both are blocked, and no amount of code work unblocks them.

To unblock: Firebase console, project quiz--space, Project settings, Service
accounts, Generate new private key. Store the JSON as the secret
FCM_SERVICE_ACCOUNT_JSON. Then deploy dispatch-notification-push and send one
real notification to a phone before anyone promises push works.
5. Android config already ships: android/ is generated in CI by
   `flutter create --platforms=android`, prepare_android_firebase.py writes
   config/google-services.json from secrets.FIREBASE_ANDROID_CONFIG_JSON, and
   patch_android_manifest.py already declares POST_NOTIFICATIONS.

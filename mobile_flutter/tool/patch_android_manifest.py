from pathlib import Path
import re
import sys

path = Path(sys.argv[1]) if len(sys.argv) > 1 else Path('android/app/src/main/AndroidManifest.xml')
text = path.read_text(encoding='utf-8')

application_start = text.find('<application')
application_end = text.find('>', application_start)
if application_start == -1 or application_end == -1:
    raise SystemExit('The application entry was not found in AndroidManifest.xml')
application_tag = text[application_start:application_end + 1]
application_tag = re.sub(r'android:label="[^"]*"', 'android:label="QuizSpace"', application_tag, count=1)

# Hardening that belongs on the application element itself:
#
#   usesCleartextTraffic=false - no http:// anywhere in the app, whatever a
#     plugin tries. The release manifest is generated fresh on every CI run, so
#     this is the only place it can be stated once and stay true.
#   allowBackup=false - account data stays on the device. The session lives in
#     the keystore already, but preferences and cached quiz content would
#     otherwise travel to a new phone through a backup nobody asked for.
#   networkSecurityConfig - states the same rule for the Java/native TLS stack
#     (Firebase, DownloadManager) that the Dart-side pinning does not cover.
for attribute, value in (
    ('android:usesCleartextTraffic', 'false'),
    ('android:allowBackup', 'false'),
    ('android:networkSecurityConfig', '@xml/network_security_config'),
):
    if attribute not in application_tag:
        closing = '/>' if application_tag.endswith('/>') else '>'
        body = application_tag[:-len(closing)].rstrip()
        application_tag = f'{body}\n        {attribute}="{value}"{closing}'

text = text[:application_start] + application_tag + text[application_end + 1:]

# The network security config the attribute points at: cleartext refused for
# every domain, with no user-added CA trusted. A proxy CA installed on the phone
# is a user certificate, and this is what stops the platform TLS stack from
# accepting one for our hosts.
res_xml = path.parent / 'res' / 'xml'
res_xml.mkdir(parents=True, exist_ok=True)
(res_xml / 'network_security_config.xml').write_text(
    '''<?xml version="1.0" encoding="utf-8"?>
<network-security-config>
    <base-config cleartextTrafficPermitted="false">
        <trust-anchors>
            <certificates src="system" />
        </trust-anchors>
    </base-config>
</network-security-config>
''',
    encoding='utf-8',
)

permissions = (
    'android.permission.POST_NOTIFICATIONS',
    'android.permission.CAMERA',
    'android.permission.READ_MEDIA_IMAGES',
    'android.permission.READ_EXTERNAL_STORAGE',
    'android.permission.REQUEST_INSTALL_PACKAGES',
    # Cosmo dictation (speech_to_text). INTERNET is declared here as well because
    # the recognizer may be a network service and the release manifest is the one
    # that ships: flutter create only adds it to the debug and profile manifests.
    'android.permission.RECORD_AUDIO',
    'android.permission.INTERNET',
    'android.permission.BLUETOOTH',
    'android.permission.BLUETOOTH_ADMIN',
    'android.permission.BLUETOOTH_CONNECT',
)
for permission in permissions:
    declaration = f'    <uses-permission android:name="{permission}" />\n'
    if permission not in text:
        application_marker = '<application'
        marker_index = text.find(application_marker)
        if marker_index == -1:
            raise SystemExit('The application entry was not found in AndroidManifest.xml')
        text = text[:marker_index] + declaration + text[marker_index:]

# speech_to_text looks the device's recognizer up through a package-visibility
# query. Android 11 and later hide installed services from an app that does not
# declare this, and recognition then reports itself unavailable even with the
# microphone permission granted.
if 'android.speech.RecognitionService' not in text:
    queries = '''    <queries>
        <intent>
            <action android:name="android.speech.RecognitionService" />
        </intent>
    </queries>
'''
    application_marker = '<application'
    marker_index = text.find(application_marker)
    if marker_index == -1:
        raise SystemExit('The application entry was not found in AndroidManifest.xml')
    text = text[:marker_index] + queries + text[marker_index:]

# Keep Android App Links limited to quiz-sharing routes. The website host must not
# capture OAuth callbacks or ordinary website navigation.
text = re.sub(
    r'(<data\s+android:scheme="https"\s+android:host="quiz-space-app\.pages\.dev")(?!\s+android:pathPrefix)(\s*/>)',
    r'\1 android:pathPrefix="/share/quiz"\2',
    text,
)
text = re.sub(
    r'(<data\s+android:scheme="https"\s+android:host="quiz-space-share\.pages\.dev")(?!\s+android:pathPrefix)(\s*/>)',
    r'\1 android:pathPrefix="/share/quiz"\2',
    text,
)

if 'android:host="quiz-space.live"' not in text:
    activity_marker = '<activity'
    activity_index = text.find(activity_marker)
    if activity_index == -1:
        raise SystemExit('The main activity entry was not found in AndroidManifest.xml')
    activity_end = text.find('>', activity_index)
    if activity_end == -1:
        raise SystemExit('The main activity opening tag is malformed')
    activity_opening = text[activity_index:activity_end + 1]
    if 'android:launchMode=' not in activity_opening:
        activity_opening = activity_opening[:-1] + ' android:launchMode="singleTop">'
        text = text[:activity_index] + activity_opening + text[activity_end + 1:]
        activity_end = activity_index + len(activity_opening) - 1
    intent_filter = '''
            <intent-filter android:autoVerify="true">
                <action android:name="android.intent.action.VIEW" />
                <category android:name="android.intent.category.DEFAULT" />
                <category android:name="android.intent.category.BROWSABLE" />
                <data
                    android:scheme="https"
                    android:host="quiz-space.live"
                    android:pathPrefix="/share/quiz" />
                <data
                    android:scheme="https"
                    android:host="www.quiz-space.live"
                    android:pathPrefix="/share/quiz" />
                <data
                    android:scheme="https"
                    android:host="quiz-space-app.pages.dev"
                    android:pathPrefix="/share/quiz" />
            </intent-filter>'''
    text = text[:activity_end + 1] + intent_filter + text[activity_end + 1:]

if 'android:host="quiz-space-share.pages.dev"' not in text:
    activity_marker = '<activity'
    activity_index = text.find(activity_marker)
    if activity_index == -1:
        raise SystemExit('The main activity entry was not found in AndroidManifest.xml')
    activity_end = text.find('>', activity_index)
    if activity_end == -1:
        raise SystemExit('The main activity opening tag is malformed')
    intent_filter = '''
            <intent-filter android:autoVerify="true">
                <action android:name="android.intent.action.VIEW" />
                <category android:name="android.intent.category.DEFAULT" />
                <category android:name="android.intent.category.BROWSABLE" />
                <data
                    android:scheme="https"
                    android:host="quiz-space-share.pages.dev"
                    android:pathPrefix="/share/quiz" />
            </intent-filter>'''
    text = text[:activity_end + 1] + intent_filter + text[activity_end + 1:]

if 'android:scheme="io.quizspace.mobile"' not in text:
    activity_marker = '<activity'
    activity_index = text.find(activity_marker)
    if activity_index == -1:
        raise SystemExit('The main activity entry was not found in AndroidManifest.xml')
    activity_end = text.find('>', activity_index)
    if activity_end == -1:
        raise SystemExit('The main activity opening tag is malformed')
    intent_filter = '''
            <intent-filter>
                <action android:name="android.intent.action.VIEW" />
                <category android:name="android.intent.category.DEFAULT" />
                <category android:name="android.intent.category.BROWSABLE" />
                <data
                    android:scheme="io.quizspace.mobile"
                    android:host="login-callback" />
            </intent-filter>'''
    text = text[:activity_end + 1] + intent_filter + text[activity_end + 1:]

# Dynamic launcher icons: one activity-alias per variant, all targeting
# MainActivity, exactly one enabled at a time (the app-icon channel in
# MainActivity switches them with DONT_KILL_APP; the enabled state
# survives updates). MainActivity stops being the launcher entry but
# keeps every deep-link filter above, so links and FCM taps land exactly
# as before whichever alias is enabled. The default alias points at the
# original ic_launcher, so a fresh install and an update both start from
# the icon people already have. The variant resources are drawn by
# tool/generate_app_icons.py.
if '.icon.Default' not in text:
    # Remove MainActivity's own MAIN/LAUNCHER filter; the aliases carry it.
    text, removed = re.subn(
        r'\s*<intent-filter>\s*'
        r'<action android:name="android\.intent\.action\.MAIN"\s*/>\s*'
        r'<category android:name="android\.intent\.category\.LAUNCHER"\s*/>\s*'
        r'</intent-filter>',
        '',
        text,
        count=1,
    )
    if removed != 1:
        raise SystemExit('The MAIN/LAUNCHER intent filter was not found to move to the icon aliases')
    aliases = '''
        <!-- Dynamic launcher icons: one activity-alias per variant, all
             targeting MainActivity, exactly one enabled at a time. -->
'''
    for name, icon, enabled in (
        ('Default', 'ic_launcher', 'true'),
        ('Winter', 'ic_launcher_winter', 'false'),
        ('Spring', 'ic_launcher_spring', 'false'),
        ('Summer', 'ic_launcher_summer', 'false'),
        ('Autumn', 'ic_launcher_autumn', 'false'),
        ('Ramadan', 'ic_launcher_ramadan', 'false'),
        ('EidFitr', 'ic_launcher_eid_fitr', 'false'),
        ('EidAdha', 'ic_launcher_eid_adha', 'false'),
        ('NewYear', 'ic_launcher_new_year', 'false'),
    ):
        aliases += f'''        <activity-alias
            android:name=".icon.{name}"
            android:targetActivity=".MainActivity"
            android:exported="true"
            android:enabled="{enabled}"
            android:label="QuizSpace"
            android:icon="@mipmap/{icon}">
            <intent-filter>
                <action android:name="android.intent.action.MAIN"/>
                <category android:name="android.intent.category.LAUNCHER"/>
            </intent-filter>
        </activity-alias>
'''
    marker = "        <!-- Don't delete the meta-data below."
    if marker in text:
        text = text.replace(marker, aliases + marker, 1)
    elif '</application>' in text:
        text = text.replace('</application>', aliases + '    </application>', 1)
    else:
        raise SystemExit('No place to insert the icon aliases in AndroidManifest.xml')

# FCM's own defaults, so a push the app is not showing is drawn by the system
# with the app's small icon and into the channel the server already names.
# Without the icon meta-data Android 8 and later drops a notification that has
# none, and without the channel meta-data the SDK invents its own low-importance
# channel, which is a silent notification on a phone set to anything but loud.
for fcm_name, fcm_attribute in (
    ('com.google.firebase.messaging.default_notification_icon', 'android:resource="@drawable/ic_stat_quizspace"'),
    ('com.google.firebase.messaging.default_notification_channel_id', 'android:value="quizspace_default"'),
):
    if fcm_name not in text:
        meta = f'        <meta-data\n            android:name="{fcm_name}"\n            {fcm_attribute} />\n'
        if '</application>' in text:
            text = text.replace('</application>', meta + '    </application>', 1)
        else:
            raise SystemExit('No place to insert the FCM notification defaults in AndroidManifest.xml')

# UAT only: the drives photograph the Flutter surface, and on Android that
# capture needs the surface converted to an image view. Under Impeller on the
# software renderer a headless emulator uses, that conversion is what the drives
# were waiting on when they hung. The release build never sets UAT_MANIFEST, so
# what ships keeps Impeller and this file's production output is unchanged.
import os

if os.environ.get('UAT_MANIFEST') == '1' and 'EnableImpeller' not in text:
    impeller = ('        <meta-data\n'
                '            android:name="io.flutter.embedding.android.EnableImpeller"\n'
                '            android:value="false" />\n')
    if '</application>' in text:
        text = text.replace('</application>', impeller + '    </application>', 1)
    else:
        raise SystemExit('No place to insert the UAT Impeller switch in AndroidManifest.xml')

path.write_text(text, encoding='utf-8')
print(f'Configured Android permissions and deep link in {path}')

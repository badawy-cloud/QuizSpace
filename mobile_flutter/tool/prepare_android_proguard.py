"""Write the R8 keep rules used by the release build.

`flutter create` regenerates android/ on every CI run, so the rules live here and
are written into the generated project before Gradle runs. Called by
.github/workflows/mobile-native-ci.yml and mobile-release.yml right after
tool/prepare_android_signing.py.

Why these rules exist: shrinking is only worth having if the shrunk build still
runs. R8 keeps classes it can see being used; everything below is reached
reflectively or from native code, where it cannot see the use.
"""

from pathlib import Path

root = Path(__file__).resolve().parents[1]
app = root / 'android' / 'app'
if not app.is_dir():
    raise SystemExit('Run flutter create --platforms=android before this script')

rules = '''# QuizSpace release keep rules.
#
# Written by tool/prepare_android_proguard.py on every CI run; edit that file,
# not this one. These are deliberately generous: a release that shrinks hard and
# crashes on a device is worse than a release that shrinks less.

# Annotations, generic signatures and line numbers. Line numbers are what makes
# a Java or Kotlin frame in a crash report point at a real line.
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod,SourceFile,LineNumberTable,RuntimeVisibleAnnotations,AnnotationDefault

# The Flutter engine, the embedding and every plugin. Plugins are registered by
# generated code and reached through the engine's binary messenger.
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class io.flutter.plugin.** { *; }

# This app's own Android code: the activity is named in the manifest and the
# channels it registers are called by name from Dart.
-keep class com.quizspace.badawy.** { *; }

# JNI entry points and anything the native side calls back into.
-keepclasseswithmembernames class * {
    native <methods>;
}
-keepclassmembers class * {
    @androidx.annotation.Keep <methods>;
}
-keepclassmembers class * {
    @androidx.annotation.Keep <fields>;
}
-keep @androidx.annotation.Keep class * { *; }

# JavascriptInterface methods are called from the WebView by name.
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}

# Parcelable CREATOR fields are looked up by name by the framework.
-keepclassmembers class * implements android.os.Parcelable {
    static ** CREATOR;
}

# Enum valueOf/values are reached reflectively.
-keepclassmembers enum * {
    public static **[] values();
    public static ** valueOf(java.lang.String);
}

# Deferred components and Play Core are referenced by the embedding but absent
# from an APK built without the Play split feature; without this R8 fails the
# build on missing classes instead of ignoring them.
-dontwarn com.google.android.play.core.**
-dontwarn io.flutter.embedding.engine.deferredcomponents.**
-dontwarn io.flutter.embedding.android.FlutterPlayStoreSplitApplication
'''

target = app / 'proguard-rules.pro'
target.write_text(rules, encoding='utf-8')
print(f'Wrote R8 keep rules to {target}')

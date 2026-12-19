@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0mobile_flutter"

rem ===== عدّل القيم دي قبل البناء (قيم عامة، مش أسرار) =====
set SUPABASE_URL=https://YOUR-PROJECT.supabase.co
set SUPABASE_ANON_KEY=YOUR-PUBLIC-PUBLISHABLE-KEY
set AI_WORKER_URL=https://YOUR-WORKER.workers.dev
set GOOGLE_SERVER_CLIENT_ID=YOUR-WEB-CLIENT-ID.apps.googleusercontent.com
rem =========================================================

if not exist "android\key.properties" (
  echo [خطأ] ملف android\key.properties مش موجود.
  echo فك نسخة التوقيع الاحتياطية المشفرة اللي معاك، وحط ملف الـjks في مكان آمن،
  echo وبعدين اعمل android\key.properties فيه:
  echo   storeFile=مسار ملف الـjks
  echo   storePassword=كلمة سر الـkeystore
  echo   keyAlias=quizspace
  echo   keyPassword=كلمة سر المفتاح
  pause
  exit /b 1
)

where flutter >nul 2>nul
if errorlevel 1 (
  echo [خطأ] Flutter مش موجود في PATH. ثبّت Flutter وضيفه للـPATH الأول.
  pause
  exit /b 1
)

echo جاري تحميل الحزم...
call flutter pub get
if errorlevel 1 goto :fail

echo جاري بناء APK نسخة 3.4.0...
call flutter build apk --release --build-name=3.4.0 --build-number=3001600 --dart-define=SUPABASE_URL=%SUPABASE_URL% --dart-define=SUPABASE_ANON_KEY=%SUPABASE_ANON_KEY% --dart-define=AI_WORKER_URL=%AI_WORKER_URL% --dart-define=GOOGLE_SERVER_CLIENT_ID=%GOOGLE_SERVER_CLIENT_ID% --obfuscate --split-debug-info=build\symbols
if errorlevel 1 goto :fail

echo.
echo تمام، الـAPK جاهز:
echo   %CD%\build\app\outputs\flutter-apk\app-release.apk
pause
exit /b 0

:fail
echo.
echo [خطأ] البناء فشل، شوف الرسالة اللي فوق.
pause
exit /b 1

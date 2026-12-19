# Shorebird — تحديثات فورية لكود Dart

Shorebird بيبعت إصلاحات كود Dart للمستخدمين من غير إصدار جديد ومن غير
مراجعة متجر: التطبيق بينزّل الباتش في الخلفية وبيطبّقه مع أول إعادة
تشغيل. الملف `shorebird.yaml` موجود في جذر `mobile_flutter/` ومسجّل في
`pubspec.yaml` كـ asset، لكن الـ `app_id` اللي فيه **placeholder** —
Shorebird مش شغّال فعليًا لحد ما الخطوات اليدوية تحت تتعمل بحساب
المالك. البناء العادي بـ `flutter build` بيتجاهل الملف تمامًا.

## الخطوات اليدوية (مرة واحدة، بحساب يوسف)

دي خطوات لازم صاحب الحساب يعملها بنفسه؛ محدش يقدر يسجّل دخول مكانه.

1. ثبّت Shorebird CLI:
   ```bash
   curl --proto '=https' --tlsv1.2 https://raw.githubusercontent.com/shorebirdtech/install/main/install.sh -sSf | bash
   shorebird --version
   ```
2. سجّل دخول بحسابك (هيفتح المتصفح):
   ```bash
   shorebird login
   ```
3. من جذر `mobile_flutter/` سجّل التطبيق. ده بيستبدل الـ placeholder
   في `shorebird.yaml` بالـ `app_id` الحقيقي (مش سرّي، يتعملّه commit):
   ```bash
   cd mobile_flutter
   shorebird init
   ```
4. أول إصدار Shorebird — **لازم** بنفس التوقيع ونفس الـ dart-defines
   بتاعة إصدارات الإنتاج الحالية، عشان يتثبّت فوق النسخة الموجودة
   عند المستخدمين وعشان مفاتيح الاتصال تبقى هي هي:
   ```bash
   shorebird release android -- \
     --dart-define=SUPABASE_URL="..." \
     --dart-define=SUPABASE_ANON_KEY="..." \
     --dart-define=AI_WORKER_URL="..." \
     --dart-define=GOOGLE_SERVER_CLIENT_ID="..."
   ```
   التوقيع بييجي من `android/key.properties` زي أي بناء release حالي؛
   Shorebird مش بيوقّع مكانك. لو التوقيع اختلف، التحديث مش هيتثبّت فوق
   النسخة القديمة والمستخدم هيضطر يمسح ويثبّت من جديد.
5. وزّع الـ APK اللي طلع من الخطوة 4 بنفس طريقة التوزيع الحالية
   (GitHub Release / التحديث داخل التطبيق). **الباتشات بتشتغل بس على
   النسخ اللي اتبنت بـ `shorebird release`** — النسخ القديمة المبنية
   بـ `flutter build` العادي مش هتستقبل أي باتش.

## بعد كده: إرسال باتش

بعد أي إصلاح Dart على نفس إصدار الـ release:

```bash
shorebird patch android --release-version <version+build>
```

الباتش بيوصل للمستخدمين تلقائيًا (`auto_update: true`) وبيتطبّق مع
أول إعادة تشغيل للتطبيق. للتجربة قبل النشر العام استخدم
`--track=staging` وبعدين انقل الباتش لـ stable من لوحة Shorebird أو
بـ `shorebird patches set-track`.

## حدود مهمة

- **Dart بس.** الباتش بيغيّر كود Dart فقط. أي تغيير native
  (Kotlin/AndroidManifest/أيقونات/صلاحيات) أو plugin جديد أو assets
  جديدة محتاج إصدار كامل جديد بـ `shorebird release android` وتوزيع
  APK جديد — الباتش مش هيوصّله.
- **الخطة المجانية (Hobby): 5,000 تثبيت باتش في الشهر.** التثبيت =
  جهاز واحد نزّل باتش واحد. لو الحد خلص، الباتشات الجديدة بتقف لحد
  الشهر اللي بعده ومفيش فاتورة. Pro بـ 20 دولار/شهر مقابل 25,000.
- **التراجع:** باتش وحش ممكن يتلغي من لوحة Shorebird (تعطيل الباتش)،
  أو يتبعت باتش تصحيحي فوقه. الأجهزة اللي طبّقت الباتش الوحش هترجع
  مع أول باتش/إصدار سليم يوصلها؛ مفيش تراجع فوري على الجهاز نفسه.
- **إصدار Flutter مثبّت** في `shorebird.yaml` على 3.35.3، نفس إصدار
  التطوير والاختبار. تحديث Flutter محتاج تحديث الرقم ده وإصدار
  release جديد.
- الباتش مربوط بإصدار release معيّن (`version+build` من
  `pubspec.yaml`)؛ كل إصدار جديد محتاج باتشاته لوحده.

# Shorebird — تحديثات فورية لكود Dart

Shorebird بيوصّل إصلاحات كود Dart للمستخدمين من غير APK جديد: التطبيق بينزّل
الباتش في الخلفية مع التشغيل، وبيطبّقه مع التشغيل اللي بعده. الـAPK بيفضل
قناة التغييرات الكبيرة (كود native، أيقونات، صلاحيات، ترقية Flutter).

## الحالة الحالية

- التطبيق متسجّل في org **QuizSpace** (id `66613`) باسم QuizSpace، والـ`app_id`
  في `shorebird.yaml` هو `9e6a16d4-8efe-4955-ac27-1c1c8b0bbf57`.
- الخطة Hobby: 5,000 تثبيت باتش في الشهر، 5 تطبيقات، ومن غير كارت.
  (Pro بـ20 دولار/شهر لو الحد ده اتعدّى.)
- المفتاح اللي الـworkflow بيستخدمه هو API key لـservice account اسمه
  `GitHub Actions` بدور **App manager**، محفوظ في GitHub Actions secrets باسم
  `SHOREBIRD_TOKEN`. **المفتاح بينتهي 21 ديسمبر 2027** — لازم يتجدد قبل التاريخ
  ده وإلا الباتشات هتقف من غير ما حد ياخد باله.
- الـApp manager بيسمح كمان بإنشاء التطبيقات وحذفها. أول ما الـbase يشتغل،
  ينفع الدور ينزل لـDeveloper (اللي بيعمل releases وpatches بس).

## إصدار base جديد (APK)

من GitHub Actions شغّل **Mobile Flutter Release** وحدد `shorebird = true`، مع
tag جديد (مثال `flutter-v3.4.4`). الـworkflow بيبني بـ
`shorebird release android --artifact apk`، وبنفس الـkeystore ونفس
الـ`--dart-define` بتاعة الإصدارات القديمة، عشان يتثبّت فوق النسخة الموجودة.
رقم الـversionCode بيفضل `3002000 + رقم التشغيل` بتاع نفس الـworkflow، فكل
إصدار أعلى من اللي قبله.

**مهم:** الإصدار اللي اتبنى بـ`flutter build` مش بيستقبل باتشات. الباتشات
بتشتغل بس على النسخ اللي اتبنت بـ`shorebird release`.

## باتش (تغيير Dart بس)

شغّل **Mobile Shorebird Patch** وحدد:

- `release_version` بالظبط زي ما اتنشر (مثال `3.4.4+3003001`).
- `track`: `staging` الأول دايمًا.
- `patch_ref`: التاج أو الكوميت اللي فيه التغيير، لو مش على main.

الباتش بيتبني بنفس الـFlutter بتاع الإصدار، والـobfuscation بتتقرأ من
الإصدار أوتوماتيك، فمش بتتمرر هنا.

## البوابة قبل أي حاجة توصل حد

**Shorebird Upgrade Gate** هو اللي بيقرر إذا كان الـbase مسموح له يوصل للناس:

1. **الترقية:** بيتركّب آخر APK منشور على emulator، بيسجّل دخول بحساب الـQA،
   وبعدين بيتركّب الـbase فوقه. لازم نفس الـpackage ونفس شهادة التوقيع،
   versionCode أعلى، و`firstInstallTime` ما يتغيّرش، والتطبيق يفتح **وهو
   مسجّل دخول**. تثبيت جديد من الأول مش دليل على حاجة، وعشان كده مش بيتقبل.
2. **الباتش:** الـbase بيتثبت من الأول على track الـstaging، أول تشغيل بينزّل
   الباتش ولسه بيشغّل الكود القديم، والتشغيل البارد اللي بعده بيشغّل الكود
   الجديد. الدليل من logcat عن طريق marker بيطبعه كوميت الباتش، مش من شكل
   الشاشة.

الاسكرين شوتس والـUI dumps وlogcat بيتحفظوا كـartifact لكل تشغيل.

## حدود لازم تفضل في الحسبان

- **Dart بس.** أي تغيير native أو أيقونات أو صلاحيات أو ترقية Flutter محتاج
  base جديد وAPK جديد.
- الباتش مربوط بإصدار معيّن (`version+build`)، فكل إصدار جديد محتاج باتشاته.
- `staging` مش بتوصل للمستخدمين: التطبيق بيسأل على `stable` إلا لو اتضاف
  `package:shorebird_code_push`، فالتجربة على الـstaging بتحصل بـ
  `shorebird preview --track staging` (و`preview` بيمسح التطبيق ويثبّته من
  الأول، فمش بيصلح كدليل على الترقية).
- التراجع: تعطيل الباتش من الـconsole، أو باتش تصحيحي فوقه. مفيش تراجع فوري
  على الجهاز نفسه.
- `shorebird init` بيعيد كتابة `shorebird.yaml` وبيمسح `flutter_version` و
  `auto_update` — راجعهم بعده.

## مصايد اتقابلت فعلًا

- **`shorebird init` بيمسح `flutter_version` و`auto_update`** من الملف، لأن
  بيكتبه من template بتاعه. لو مرّت من غير مراجعة، الإصدارات هتتبني بـFlutter
  الافتراضي لـShorebird (مش 3.35.7) والباتشات هتتولد على إنجن تاني.
- **مثبّت Shorebird بيحط `flutter` و`dart` بتوعه على الـPATH** من إصدار
  1.6.155، وبيدوّروا على Flutter المشروع عن طريق
  `shorebird flutter path --install`. على الـrunner ده بيرجع مسار فاضي،
  و`flutter create` بيفشل. عشان كده خطوة `Set up Shorebird` بتيجي بعد كل
  شغل الـFlutter، قبل البناء بالظبط.
- **حوار "New service account" بيسجّل الدور Developer** حتى لو اخترت
  App manager؛ الـpill بتاعت الاختيار بتفضل مكتوبة App manager. الدور لازم
  يتظبط تاني من صفحة الحساب نفسه ويتأكد بعد reload.
- **الـPAT بتاع GitHub يتقرأ من الـvault بـ`write-file`، مش بـpage fill.**
  الـfill في صفحة ويب طلّع قيمة 86 حرف من غير `ghp_` وGitHub رفضها بـ401،
  ونفس الـentry مكتوب في ملف طلّع التوكن الصح (93 حرف).
- **الحساب اللي في org 66613 اتعمل بالغلط** لأنه اتسجّل بمفتاح تابع لـ66613
  وقت ما مفتاح الـCI كان في 66614. مش بيستهلك حاجة على الخطة المجانية
  (5 تطبيقات) لكنه موجود؛ يتشال من الـconsole لما حد يفتكر.
- **الخطة Hobby**: 5,000 تثبيت باتش في الفترة، 5 تطبيقات، ومفيش طريقة تدّي
  حد تاني صلاحية كتابة على الـorg. لو حد غير يوسف هيبعت باتش، ده هيحتاج
  ترقية خطة.

## حسابات الاختبار اللي البوابة بتستخدمها

- **`QA_TEST_EMAIL` و`UAT_EMAIL` هما نفس الحساب** (qa.agent.test.20260903@gmail.com)،
  وكذلك `QA_TEST_PASSWORD` و`UAT_PASSWORD`. أي تغيير لكلمة السر لازم يتعمل
  للاتنين، وإلا واحد منهم يفضل قديم والباسورد الجديد مش هيتقبل.
- ده حساب **موقع**، والتطبيق بيرفضه بنفسه: «لو حسابك اتعمل على الموقع، كلمة
  السر بتاعته مش بتشتغل هنا». بوابة الترقية بتسجّل دخول بحساب
  `UAT_SIGNUP_EMAIL`، وهو العضو اللي اتعمل جوه التطبيق.

### تصحيح مهم: العنوانين دول مش صناديق بريد حقيقية

- `qa.agent.test.20260903@gmail.com` و`qa.agent.test.b.20260903@gmail.com`
  **مش حسابات Google**. جوجل بترد على الأول بـ«Couldn't find this account».
  يعني الاتنين عمرهم ما استقبلوا رسالة، والـFirebase بيبعت رسالة التفعيل
  لحد ما حد يفتحها.
- وده معناه إن أي مسار UAT بيعتمد على الحسابين دول كان مستحيل يعدّي خطوة
  التحقق: دالة `mobile-firebase-session-v2` بترفض أي جلسة
  `email_verified !== true`. المشكلة مش في Shorebird ولا في الـemulator.
- حساب البوابة بقى صندوق بريد حقيقي: `qsgate65614f4e@guerrillamailblock.com`،
  متسجّل في الـvault باسم **«Quiz Space Shorebird gate mailbox»**، ومكتوب
  في `UAT_SIGNUP_EMAIL` و`UAT_SIGNUP_PASSWORD`. عضو Firebase بتاعه متأكّد
  (`emailVerified: true`).
- **لو احتاج تأكيد تاني** (عضو جديد، أو الحساب اتفصل): اعمل يوزر بـ
  `accounts:signUp` على `identitytoolkit.googleapis.com` بمفتاح التطبيق
  العام، وبعده `accounts:sendOobCode` بـ`requestType: VERIFY_EMAIL`،
  اقرا الرسالة من API المزوّد، وبعدين `accounts:update` بالـ`oobCode`.
  مفتاح التطبيق العام موجود في الـAPK المنشور، ومش محتاج service account
  ولا صلاحية admin على المشروع.
- عنوان Guerrilla Mail بيموت لو مفيش استخدام، لكن عضو Firebase بيفضل
  متأكّد، فالبوابة بتكمل شغل بعد ما الصندوق يموت. اللي محتاج صندوق جديد
  هو التحقق نفسه بس.

## مصايد كلّفت دورة كاملة في 22 ديسمبر

- **علامة البوابة (الـtag اللي فيه `print('QS_GATE_MARKER_V2')`) لازم تتقطع من
  نفس الشجرة اللي الـrelease اتبنى منها.** أول مرة اتقطعت من commit قديم،
  فكان الـpatch هيعمل فرق أصول (الأصل `working-poster.webp` مش موجود فيه)،
  وشوربيرد رفض ينشره: `Not publishing: assets changed since the release`.
  الصح: `git checkout -B marker origin/main` ثم ضيف سطر الـprint، وبعدين
  tag وpush، وبعدين ابنِ الـpatch بـ`patch_ref` على العلامة دي.
- **الـpatch بيتطبق على الـrelease اللي اتبنى له بالظبط، مش على أي إصدار
  بنفس الاسم.** patch اتعمل لـ`3.4.4+3002010` مش هيتطبق على `3.4.4+3002013`،
  والبوابة هتقول `marker on the next cold launch: 0` وتفشل في gate 2. كل
  release جديد محتاج patch جديد على الـtrack.
- **`mobile-release` بيرفض tag محدد إلا لو `publish_native=true`**، حتى لو
  `hold_publish=true` هو اللي بيمنع النشر فعليًا. من غير الاتنين مع بعض
  الـworkflow بيقف في خطوة `Calculate release version` برسالة
  «Native release publishing is intentionally disabled».
- **`mobile-publish-held` بقى بيقرا الـversionCode من الـAPK نفسه** (خطوة
  `Read the version code out of the held APK`) ويكتبه في جسم الإصدار، بعد ما
  إصدار 3.4.4 اتنشر بجسم من غير السطر ده واتصلّح بالإيد. لو عدّلت جسم إصدار
  منشور، سيب `versionCode: <الرقم>` موجود.

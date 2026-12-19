// «الكلمة الناقصة» level data: thirty authored levels, five words each.
//
// The ladder is data, not code, so the difficulty promise can be read
// and audited in one place (guarded by missing_letters_levels_test):
// L1-5 four letters, one blank never first, category only on screen;
// L6-10 four to five letters, one blank anywhere, clue shown; L11-15
// five letters, two non-adjacent blanks; L16-20 five to six letters,
// two blanks, 150 seconds; L21-25 six letters, confusable distractors
// only, 120 seconds; L26-30 six to seven letters, three blanks,
// 90 seconds. Words are common Arabic with no tashkeel; every clue is
// one short line that never contains the word or its letters in order.
// A clue is authored for every word, but the screen only shows it from
// level 6, where the ladder starts asking for it.

/// One authored word: the answer, its category, a short clue and the
/// rune indices left blank for the player to fill, in reading order.
class MissingLettersWord {
  const MissingLettersWord({
    required this.word,
    required this.category,
    required this.clue,
    required this.missing,
  });

  final String word;
  final String category;
  final String clue;

  /// Blank positions as rune indices into [word], ascending.
  final List<int> missing;

  /// The letters the player must supply, in blank order.
  List<String> get answers => [
        for (final index in missing)
          String.fromCharCode(word.runes.elementAt(index)),
      ];
}

/// One level: five words, the letter-bank size and the optional clock.
class MissingLettersLevel {
  const MissingLettersLevel({
    required this.number,
    required this.words,
    required this.bankSize,
    this.seconds,
  });

  final int number;
  final List<MissingLettersWord> words;

  /// Tiles in the letter bank: the answers plus the distractors.
  final int bankSize;

  /// Per-level clock in seconds, or null while the ladder is untimed
  /// (levels 1-15). Timeout fails the level with no payout.
  final int? seconds;
}

/// The thirty levels, in order. Level numbers are 1-based and match
/// the star-ledger level the payout claims against.
const List<MissingLettersLevel> missingLettersLevels = [
  MissingLettersLevel(number: 1, bankSize: 4, words: [
    MissingLettersWord(
        word: 'حصان',
        category: 'حيوانات',
        clue: 'يركب عليه الفارس ويسرع في السباق',
        missing: [1]),
    MissingLettersWord(
        word: 'أرنب',
        category: 'حيوانات',
        clue: 'يقفز بسرعة ويحب الجزر',
        missing: [2]),
    MissingLettersWord(
        word: 'تفاح',
        category: 'فواكه',
        clue: 'فاكهة حمراء أو خضراء تقرمش عند أكلها',
        missing: [1]),
    MissingLettersWord(
        word: 'موزة',
        category: 'فواكه',
        clue: 'فاكهة صفراء طويلة يحبها القرد',
        missing: [1]),
    MissingLettersWord(
        word: 'كتاب',
        category: 'مدرسة',
        clue: 'صفحات تقرأ منها الدروس',
        missing: [1]),
  ]),
  MissingLettersLevel(number: 2, bankSize: 4, words: [
    MissingLettersWord(
        word: 'مكتب',
        category: 'مدرسة',
        clue: 'تجلس عليه وتكتب دروسك',
        missing: [2]),
    MissingLettersWord(
        word: 'كرسي',
        category: 'أثاث',
        clue: 'تجلس عليه حول الطاولة',
        missing: [1]),
    MissingLettersWord(
        word: 'سرير',
        category: 'أثاث',
        clue: 'تنام عليه في غرفتك ليلا',
        missing: [2]),
    MissingLettersWord(
        word: 'شباك',
        category: 'أثاث',
        clue: 'تفتحه ليدخل الهواء والنور',
        missing: [1]),
    MissingLettersWord(
        word: 'شمعة',
        category: 'أدوات',
        clue: 'تشعلها فتنير الظلام',
        missing: [1]),
  ]),
  MissingLettersLevel(number: 3, bankSize: 4, words: [
    MissingLettersWord(
        word: 'شجرة',
        category: 'طبيعة',
        clue: 'لها جذع وأغصان وأوراق خضراء',
        missing: [2]),
    MissingLettersWord(
        word: 'غيمة',
        category: 'طبيعة',
        clue: 'بيضاء في السماء تحمل المطر',
        missing: [1]),
    MissingLettersWord(
        word: 'نجوم',
        category: 'طبيعة',
        clue: 'تلمع في السماء ليلا',
        missing: [2]),
    MissingLettersWord(
        word: 'رياح',
        category: 'طبيعة',
        clue: 'هواء يتحرك ويحرك الأغصان',
        missing: [2]),
    MissingLettersWord(
        word: 'وادي',
        category: 'طبيعة',
        clue: 'أرض منخفضة بين الجبال',
        missing: [1]),
  ]),
  MissingLettersLevel(number: 4, bankSize: 4, words: [
    MissingLettersWord(
        word: 'طبيب',
        category: 'مهن',
        clue: 'يعالج المرضى في المستشفى',
        missing: [2]),
    MissingLettersWord(
        word: 'معلم',
        category: 'مهن',
        clue: 'يشرح الدروس للتلاميذ',
        missing: [2]),
    MissingLettersWord(
        word: 'خباز',
        category: 'مهن',
        clue: 'يوقد الفرن قبل الفجر ليجهز الرغيف',
        missing: [1]),
    MissingLettersWord(
        word: 'نجار',
        category: 'مهن',
        clue: 'يصنع الأبواب من الخشب',
        missing: [2]),
    MissingLettersWord(
        word: 'رسام',
        category: 'مهن',
        clue: 'يلون اللوحات بالفرشاة',
        missing: [2]),
  ]),
  MissingLettersLevel(number: 5, bankSize: 4, words: [
    MissingLettersWord(
        word: 'قطار',
        category: 'مواصلات',
        clue: 'يسير على قضبان حديدية',
        missing: [2]),
    MissingLettersWord(
        word: 'مركب',
        category: 'مواصلات',
        clue: 'يبحر فوق الماء بهدوء',
        missing: [2]),
    MissingLettersWord(
        word: 'عجلة',
        category: 'مواصلات',
        clue: 'تدور وتساعد على الحركة',
        missing: [1]),
    MissingLettersWord(
        word: 'قميص',
        category: 'ملابس',
        clue: 'تلبسه في الجزء العلوي من جسمك',
        missing: [2]),
    MissingLettersWord(
        word: 'حذاء',
        category: 'ملابس',
        clue: 'تلبسه في قدميك قبل الخروج',
        missing: [2]),
  ]),
  MissingLettersLevel(number: 6, bankSize: 5, words: [
    MissingLettersWord(
        word: 'أسنان',
        category: 'جسم الإنسان',
        clue: 'تمضغ بها الطعام في فمك',
        missing: [2]),
    MissingLettersWord(
        word: 'عيون',
        category: 'جسم الإنسان',
        clue: 'ترى بها كل ما حولك',
        missing: [0]),
    MissingLettersWord(
        word: 'قلوب',
        category: 'جسم الإنسان',
        clue: 'تنبض داخل الصدور بلا توقف',
        missing: [1]),
    MissingLettersWord(
        word: 'أصابع',
        category: 'جسم الإنسان',
        clue: 'في نهاية كفك تساعدك على الإمساك',
        missing: [3]),
    MissingLettersWord(
        word: 'شفاه',
        category: 'جسم الإنسان',
        clue: 'حول فمك وتتحرك عند الكلام',
        missing: [2]),
  ]),
  MissingLettersLevel(number: 7, bankSize: 5, words: [
    MissingLettersWord(
        word: 'مانجو',
        category: 'فواكه',
        clue: 'فاكهة استوائية صفراء حلوة',
        missing: [0]),
    MissingLettersWord(
        word: 'رمان',
        category: 'فواكه',
        clue: 'حبات حمراء صغيرة داخل قشرة',
        missing: [2]),
    MissingLettersWord(
        word: 'ليمون',
        category: 'فواكه',
        clue: 'حامض أصفر يعصر على الطعام',
        missing: [1]),
    MissingLettersWord(
        word: 'خيار',
        category: 'خضار',
        clue: 'أخضر طويل يؤكل في السلطة',
        missing: [1]),
    MissingLettersWord(
        word: 'طماطم',
        category: 'خضار',
        clue: 'حمراء تدخل في السلطة والصلصة',
        missing: [2]),
  ]),
  MissingLettersLevel(number: 8, bankSize: 5, words: [
    MissingLettersWord(
        word: 'زرافة',
        category: 'حيوانات',
        clue: 'رقبتها طويلة تأكل أوراق الشجر العالية',
        missing: [1]),
    MissingLettersWord(
        word: 'ثعلب',
        category: 'حيوانات',
        clue: 'ماكر يعيش في البرية',
        missing: [0]),
    MissingLettersWord(
        word: 'بطريق',
        category: 'حيوانات',
        clue: 'طائر لا يطير يعيش في الثلج',
        missing: [2]),
    MissingLettersWord(
        word: 'ضفدع',
        category: 'حيوانات',
        clue: 'يقفز قرب الماء ويصدر نقيقا',
        missing: [1]),
    MissingLettersWord(
        word: 'بومة',
        category: 'حيوانات',
        clue: 'طائر ليلي عيناه واسعتان',
        missing: [0]),
  ]),
  MissingLettersLevel(number: 9, bankSize: 5, words: [
    MissingLettersWord(
        word: 'مطبخ',
        category: 'أماكن',
        clue: 'تطبخ فيه الطعام كل يوم',
        missing: [0]),
    MissingLettersWord(
        word: 'حديقة',
        category: 'أماكن',
        clue: 'خضراء فيها أزهار ومقاعد',
        missing: [2]),
    MissingLettersWord(
        word: 'مكتبة',
        category: 'أماكن',
        clue: 'رفوف كثيرة للقراءة والاستعارة',
        missing: [3]),
    MissingLettersWord(
        word: 'متجر',
        category: 'أماكن',
        clue: 'تشتري منه حاجاتك اليومية',
        missing: [1]),
    MissingLettersWord(
        word: 'مطار',
        category: 'أماكن',
        clue: 'ساحة واسعة لإقلاع الطائرات وهبوطها',
        missing: [2]),
  ]),
  MissingLettersLevel(number: 10, bankSize: 5, words: [
    MissingLettersWord(
        word: 'ساعة',
        category: 'أدوات',
        clue: 'تعرف بها الوقت على الحائط',
        missing: [0]),
    MissingLettersWord(
        word: 'مفتاح',
        category: 'أدوات',
        clue: 'تفتح به الباب المقفل',
        missing: [2]),
    MissingLettersWord(
        word: 'مرآة',
        category: 'أدوات',
        clue: 'تنظر فيها لترى وجهك',
        missing: [1]),
    MissingLettersWord(
        word: 'هاتف',
        category: 'أدوات',
        clue: 'تتكلم به مع أصدقائك عن بعد',
        missing: [2]),
    MissingLettersWord(
        word: 'مصباح',
        category: 'أدوات',
        clue: 'يضيء الغرفة عند الظلام',
        missing: [0]),
  ]),
  MissingLettersLevel(number: 11, bankSize: 6, words: [
    MissingLettersWord(
        word: 'فراشة',
        category: 'حيوانات',
        clue: 'حشرة ملونة تطير بين الأزهار',
        missing: [1, 3]),
    MissingLettersWord(
        word: 'جرادة',
        category: 'حيوانات',
        clue: 'حشرة تقفز في الحقول الخضراء',
        missing: [1, 3]),
    MissingLettersWord(
        word: 'سرطان',
        category: 'حيوانات',
        clue: 'بحري له مخالب ويمشي جانبا',
        missing: [1, 3]),
    MissingLettersWord(
        word: 'حمامة',
        category: 'حيوانات',
        clue: 'طائر أبيض يرمز للسلام',
        missing: [0, 2]),
    MissingLettersWord(
        word: 'غزالة',
        category: 'حيوانات',
        clue: 'سريعة رشيقة تعيش في البراري',
        missing: [1, 3]),
  ]),
  MissingLettersLevel(number: 12, bankSize: 6, words: [
    MissingLettersWord(
        word: 'بطاطس',
        category: 'خضار',
        clue: 'تقلى وتؤكل مقرمشة ذهبية',
        missing: [0, 2]),
    MissingLettersWord(
        word: 'سبانخ',
        category: 'خضار',
        clue: 'أوراق خضراء غنية بالحديد',
        missing: [1, 3]),
    MissingLettersWord(
        word: 'برقوق',
        category: 'فواكه',
        clue: 'صغيرة بنفسجية حلوة المذاق',
        missing: [0, 2]),
    MissingLettersWord(
        word: 'سفرجل',
        category: 'فواكه',
        clue: 'صفراء عطرية تؤكل مطبوخة غالبا',
        missing: [1, 3]),
    MissingLettersWord(
        word: 'أجبان',
        category: 'طعام',
        clue: 'تصنع من الحليب بأنواع كثيرة',
        missing: [1, 3]),
  ]),
  MissingLettersLevel(number: 13, bankSize: 6, words: [
    MissingLettersWord(
        word: 'خريطة',
        category: 'مدرسة',
        clue: 'رسم يوضح الأماكن والطرق',
        missing: [0, 2]),
    MissingLettersWord(
        word: 'مسطرة',
        category: 'مدرسة',
        clue: 'ترسم بها خطا مستقيما',
        missing: [1, 3]),
    MissingLettersWord(
        word: 'ممحاة',
        category: 'مدرسة',
        clue: 'تمحو بها أخطاء القلم الرصاص',
        missing: [0, 2]),
    MissingLettersWord(
        word: 'حقيبة',
        category: 'مدرسة',
        clue: 'تحمل فيها كتبك وأدواتك',
        missing: [1, 3]),
    MissingLettersWord(
        word: 'كراسة',
        category: 'مدرسة',
        clue: 'تكتب فيها واجباتك ودروسك',
        missing: [0, 2]),
  ]),
  MissingLettersLevel(number: 14, bankSize: 6, words: [
    MissingLettersWord(
        word: 'مهندس',
        category: 'مهن',
        clue: 'يصمم المباني والجسور',
        missing: [1, 3]),
    MissingLettersWord(
        word: 'مزارع',
        category: 'مهن',
        clue: 'يزرع الأرض ويحصد المحصول',
        missing: [0, 2]),
    MissingLettersWord(
        word: 'محامي',
        category: 'مهن',
        clue: 'يدافع عن الناس أمام المحكمة',
        missing: [1, 3]),
    MissingLettersWord(
        word: 'ممرضة',
        category: 'مهن',
        clue: 'تساعد الطبيب وترعى المرضى',
        missing: [0, 2]),
    MissingLettersWord(
        word: 'أستاذ',
        category: 'مهن',
        clue: 'يعلم الطلاب في الجامعة',
        missing: [1, 3]),
  ]),
  MissingLettersLevel(number: 15, bankSize: 6, words: [
    MissingLettersWord(
        word: 'كنيسة',
        category: 'أماكن',
        clue: 'يصلي فيها المسيحيون',
        missing: [0, 2]),
    MissingLettersWord(
        word: 'جزيرة',
        category: 'طبيعة',
        clue: 'أرض تحيط بها المياه من كل جانب',
        missing: [1, 3]),
    MissingLettersWord(
        word: 'صحراء',
        category: 'طبيعة',
        clue: 'رمال واسعة قليلة المطر',
        missing: [0, 2]),
    MissingLettersWord(
        word: 'بحيرة',
        category: 'طبيعة',
        clue: 'مياه هادئة تحيط بها اليابسة',
        missing: [1, 3]),
    MissingLettersWord(
        word: 'بركان',
        category: 'طبيعة',
        clue: 'جبل يقذف الحمم النارية',
        missing: [0, 2]),
  ]),
  MissingLettersLevel(number: 16, bankSize: 7, seconds: 150, words: [
    MissingLettersWord(
        word: 'تمساح',
        category: 'حيوانات',
        clue: 'زاحف قوي يعيش قرب الأنهار',
        missing: [1, 3]),
    MissingLettersWord(
        word: 'غوريلا',
        category: 'حيوانات',
        clue: 'قرد ضخم قوي يعيش في الغابات',
        missing: [0, 2]),
    MissingLettersWord(
        word: 'كركدن',
        category: 'حيوانات',
        clue: 'ضخم له قرن على أنفه',
        missing: [1, 3]),
    MissingLettersWord(
        word: 'دجاجة',
        category: 'حيوانات',
        clue: 'تبيض وتصيح في المزرعة',
        missing: [0, 2]),
    MissingLettersWord(
        word: 'نعامة',
        category: 'حيوانات',
        clue: 'أكبر طائر لا يطير ويركض بسرعة',
        missing: [1, 3]),
  ]),
  MissingLettersLevel(number: 17, bankSize: 7, seconds: 150, words: [
    MissingLettersWord(
        word: 'برتقال',
        category: 'فواكه',
        clue: 'حمضية غنية بفيتامين سي ولونها معروف',
        missing: [0, 3]),
    MissingLettersWord(
        word: 'أناناس',
        category: 'فواكه',
        clue: 'استوائية لها تاج أخضر وقشرة خشنة',
        missing: [1, 4]),
    MissingLettersWord(
        word: 'فراولة',
        category: 'فواكه',
        clue: 'حمراء صغيرة على سطحها بذور',
        missing: [0, 2]),
    MissingLettersWord(
        word: 'بابايا',
        category: 'فواكه',
        clue: 'استوائية برتقالية من الداخل',
        missing: [1, 4]),
    MissingLettersWord(
        word: 'زيتون',
        category: 'طعام',
        clue: 'ثمار صغيرة يستخرج منها الزيت',
        missing: [0, 2]),
  ]),
  MissingLettersLevel(number: 18, bankSize: 7, seconds: 150, words: [
    MissingLettersWord(
        word: 'تلفاز',
        category: 'أدوات',
        clue: 'تشاهد عليه البرامج والأخبار',
        missing: [1, 3]),
    MissingLettersWord(
        word: 'ثلاجة',
        category: 'أدوات',
        clue: 'تحفظ الطعام باردا في المطبخ',
        missing: [0, 2]),
    MissingLettersWord(
        word: 'غسالة',
        category: 'أدوات',
        clue: 'تنظف الملابس بالماء والصابون',
        missing: [1, 3]),
    MissingLettersWord(
        word: 'مكواة',
        category: 'أدوات',
        clue: 'تزيل تجاعيد الملابس بالحرارة',
        missing: [0, 2]),
    MissingLettersWord(
        word: 'مروحة',
        category: 'أدوات',
        clue: 'تحرك الهواء لتبريد الغرفة',
        missing: [0, 3]),
  ]),
  MissingLettersLevel(number: 19, bankSize: 7, seconds: 150, words: [
    MissingLettersWord(
        word: 'مستشفى',
        category: 'أماكن',
        clue: 'يعالج فيه المرضى وتجرى العمليات',
        missing: [0, 3]),
    MissingLettersWord(
        word: 'صيدلية',
        category: 'أماكن',
        clue: 'تشتري منه الدواء بوصفة الطبيب',
        missing: [0, 2]),
    MissingLettersWord(
        word: 'جامعة',
        category: 'أماكن',
        clue: 'يدرس فيها الطلاب بعد المدرسة',
        missing: [1, 3]),
    MissingLettersWord(
        word: 'سينما',
        category: 'أماكن',
        clue: 'تشاهد فيها الأفلام على شاشة كبيرة',
        missing: [0, 2]),
    MissingLettersWord(
        word: 'استاد',
        category: 'أماكن',
        clue: 'تقام فيه مباريات كرة القدم',
        missing: [1, 3]),
  ]),
  MissingLettersLevel(number: 20, bankSize: 7, seconds: 150, words: [
    MissingLettersWord(
        word: 'حاسوب',
        category: 'أدوات',
        clue: 'جهاز إلكتروني للكتابة والبحث',
        missing: [0, 2]),
    MissingLettersWord(
        word: 'طابعة',
        category: 'أدوات',
        clue: 'تطبع الأوراق من الحاسوب',
        missing: [1, 3]),
    MissingLettersWord(
        word: 'كاميرا',
        category: 'أدوات',
        clue: 'تلتقط بها الصور والذكريات',
        missing: [0, 2]),
    MissingLettersWord(
        word: 'سماعة',
        category: 'أدوات',
        clue: 'تضعها على أذنيك لسماع الصوت',
        missing: [1, 3]),
    MissingLettersWord(
        word: 'بطارية',
        category: 'أدوات',
        clue: 'تمد الأجهزة بالطاقة لتعمل',
        missing: [0, 3]),
  ]),
  MissingLettersLevel(number: 21, bankSize: 7, seconds: 120, words: [
    MissingLettersWord(
        word: 'إطفائي',
        category: 'مهن',
        clue: 'يطفئ الحرائق وينقذ الناس',
        missing: [2, 5]),
    MissingLettersWord(
        word: 'سلحفاة',
        category: 'حيوانات',
        clue: 'بطيئة تحمل بيتها على ظهرها',
        missing: [2, 4]),
    MissingLettersWord(
        word: 'حلويات',
        category: 'طعام',
        clue: 'سكرية تقدم في المناسبات',
        missing: [0, 3]),
    MissingLettersWord(
        word: 'جلابية',
        category: 'ملابس',
        clue: 'ثوب واسع طويل يلبس في البيت',
        missing: [0, 3]),
    MissingLettersWord(
        word: 'شلالات',
        category: 'طبيعة',
        clue: 'مياه تسقط من مكان عال بقوة',
        missing: [0, 5]),
  ]),
  MissingLettersLevel(number: 22, bankSize: 7, seconds: 120, words: [
    MissingLettersWord(
        word: 'أخطبوط',
        category: 'حيوانات',
        clue: 'بحري له ثمانية أذرع',
        missing: [1, 3]),
    MissingLettersWord(
        word: 'معجنات',
        category: 'طعام',
        clue: 'عجين يخبز محشوا بالجبن أو اللحم',
        missing: [2, 3]),
    MissingLettersWord(
        word: 'بازلاء',
        category: 'خضار',
        clue: 'حبات خضراء صغيرة في قرون',
        missing: [0, 2]),
    MissingLettersWord(
        word: 'خنفساء',
        category: 'حيوانات',
        clue: 'حشرة صلبة الظهر تزحف على الأرض',
        missing: [0, 1]),
    MissingLettersWord(
        word: 'محافظة',
        category: 'أماكن',
        clue: 'منطقة كبيرة تضم مدنا وقرى',
        missing: [1, 2]),
  ]),
  MissingLettersLevel(number: 23, bankSize: 7, seconds: 120, words: [
    MissingLettersWord(
        word: 'مستودع',
        category: 'أماكن',
        clue: 'مكان واسع تحفظ فيه البضائع',
        missing: [1, 2]),
    MissingLettersWord(
        word: 'مغارات',
        category: 'طبيعة',
        clue: 'تجاويف عميقة داخل الجبال',
        missing: [1, 5]),
    MissingLettersWord(
        word: 'أعاصير',
        category: 'طبيعة',
        clue: 'رياح دوارة عنيفة تدمر ما حولها',
        missing: [1, 4]),
    MissingLettersWord(
        word: 'مكسرات',
        category: 'طعام',
        clue: 'لوز وبندق وفستق تؤكل للتسلية',
        missing: [2, 5]),
    MissingLettersWord(
        word: 'بيجامة',
        category: 'ملابس',
        clue: 'ثوب النوم المريح في البيت',
        missing: [0, 2]),
  ]),
  MissingLettersLevel(number: 24, bankSize: 7, seconds: 120, words: [
    MissingLettersWord(
        word: 'حافلات',
        category: 'مواصلات',
        clue: 'مركبات كبيرة تنقل الركاب داخل المدينة',
        missing: [0, 5]),
    MissingLettersWord(
        word: 'طائرات',
        category: 'مواصلات',
        clue: 'تحلق في السماء وتنقل المسافرين',
        missing: [0, 5]),
    MissingLettersWord(
        word: 'صواريخ',
        category: 'فضاء',
        clue: 'تنطلق إلى الفضاء بسرعة هائلة',
        missing: [0, 4]),
    MissingLettersWord(
        word: 'طواويس',
        category: 'حيوانات',
        clue: 'طيور زاهية تنشر ذيولها الملونة',
        missing: [0, 4]),
    MissingLettersWord(
        word: 'فراشات',
        category: 'حيوانات',
        clue: 'ملونة تطير بين الأزهار في الربيع',
        missing: [3, 5]),
  ]),
  MissingLettersLevel(number: 25, bankSize: 7, seconds: 120, words: [
    MissingLettersWord(
        word: 'جواميس',
        category: 'حيوانات',
        clue: 'أبقار مائية قوية تعيش قرب الأنهار',
        missing: [0, 4]),
    MissingLettersWord(
        word: 'صراصير',
        category: 'حيوانات',
        clue: 'حشرات سريعة تختبئ في الزوايا المظلمة',
        missing: [0, 4]),
    MissingLettersWord(
        word: 'ملوخية',
        category: 'طعام',
        clue: 'أوراق خضراء تطبخ حساء لزجا شهيا',
        missing: [3, 4]),
    MissingLettersWord(
        word: 'مسامير',
        category: 'أدوات',
        clue: 'حديدية صغيرة تثبت الخشب بالدق',
        missing: [1, 4]),
    MissingLettersWord(
        word: 'جاذبية',
        category: 'طبيعة',
        clue: 'قوة تشد الأشياء نحو الأرض',
        missing: [0, 3]),
  ]),
  MissingLettersLevel(number: 26, bankSize: 8, seconds: 90, words: [
    MissingLettersWord(
        word: 'عنكبوت',
        category: 'حيوانات',
        clue: 'ينسج شبكة لاصطياد الحشرات',
        missing: [0, 2, 4]),
    MissingLettersWord(
        word: 'كهربائي',
        category: 'مهن',
        clue: 'يتعامل مع الأسلاك بحذر شديد',
        missing: [0, 2, 4]),
    MissingLettersWord(
        word: 'معكرونة',
        category: 'طعام',
        clue: 'عجين إيطالي يسلق ويقدم بالصلصة',
        missing: [1, 3, 5]),
    MissingLettersWord(
        word: 'باذنجان',
        category: 'خضار',
        clue: 'بنفسجي يطهى محشوا أو مقليا',
        missing: [0, 2, 5]),
    MissingLettersWord(
        word: 'تلسكوب',
        category: 'أدوات',
        clue: 'يقرب النجوم والكواكب البعيدة',
        missing: [1, 3, 5]),
  ]),
  MissingLettersLevel(number: 27, bankSize: 8, seconds: 90, words: [
    MissingLettersWord(
        word: 'شمبانزي',
        category: 'حيوانات',
        clue: 'قرد ذكي يعيش في الغابات',
        missing: [0, 2, 4]),
    MissingLettersWord(
        word: 'مهندسون',
        category: 'مهن',
        clue: 'يصممون المباني والجسور والطرق',
        missing: [0, 2, 4]),
    MissingLettersWord(
        word: 'مشروبات',
        category: 'طعام',
        clue: 'عصائر وماء وقهوة تقدم للضيوف',
        missing: [1, 3, 5]),
    MissingLettersWord(
        word: 'فاصوليا',
        category: 'خضار',
        clue: 'حبات داخل قرون خضراء طويلة',
        missing: [1, 3, 5]),
    MissingLettersWord(
        word: 'موسوعة',
        category: 'مدرسة',
        clue: 'كتاب ضخم يجمع معلومات كثيرة',
        missing: [0, 2, 5]),
  ]),
  MissingLettersLevel(number: 28, bankSize: 8, seconds: 90, words: [
    MissingLettersWord(
        word: 'ببغاوات',
        category: 'حيوانات',
        clue: 'طيور ملونة تقلد الكلام',
        missing: [0, 2, 4]),
    MissingLettersWord(
        word: 'مزارعون',
        category: 'مهن',
        clue: 'يزرعون الأرض ويحصدون المحاصيل',
        missing: [1, 3, 5]),
    MissingLettersWord(
        word: 'مخللات',
        category: 'طعام',
        clue: 'خضار محفوظة في ماء وملح وخل',
        missing: [1, 3, 5]),
    MissingLettersWord(
        word: 'خضروات',
        category: 'خضار',
        clue: 'ألوانها كثيرة وتفيد الجسم',
        missing: [0, 2, 4]),
    MissingLettersWord(
        word: 'قواميس',
        category: 'مدرسة',
        clue: 'كتب تشرح معاني الكلمات مرتبة',
        missing: [1, 3, 5]),
  ]),
  MissingLettersLevel(number: 29, bankSize: 8, seconds: 90, words: [
    MissingLettersWord(
        word: 'فلامنجو',
        category: 'حيوانات',
        clue: 'طائر وردي يقف على ساق واحدة',
        missing: [0, 2, 4]),
    MissingLettersWord(
        word: 'محامون',
        category: 'مهن',
        clue: 'يدافعون عن الناس أمام المحاكم',
        missing: [0, 2, 4]),
    MissingLettersWord(
        word: 'مقبلات',
        category: 'طعام',
        clue: 'أطباق صغيرة تفتح الشهية قبل الوجبة',
        missing: [0, 2, 4]),
    MissingLettersWord(
        word: 'براكين',
        category: 'طبيعة',
        clue: 'جبال تقذف الحمم والرماد',
        missing: [1, 3, 5]),
    MissingLettersWord(
        word: 'كراسات',
        category: 'مدرسة',
        clue: 'أوراق مخططة للكتابة والواجبات',
        missing: [1, 3, 5]),
  ]),
  MissingLettersLevel(number: 30, bankSize: 8, seconds: 90, words: [
    MissingLettersWord(
        word: 'ثعابين',
        category: 'حيوانات',
        clue: 'زواحف طويلة بلا أرجل تنزلق على الأرض',
        missing: [1, 3, 5]),
    MissingLettersWord(
        word: 'معلمون',
        category: 'مهن',
        clue: 'يشرحون الدروس للتلاميذ في الفصول',
        missing: [0, 2, 4]),
    MissingLettersWord(
        word: 'شوربات',
        category: 'طعام',
        clue: 'حساء ساخن يقدم في أطباق عميقة',
        missing: [0, 2, 4]),
    MissingLettersWord(
        word: 'بحيرات',
        category: 'طبيعة',
        clue: 'مياه هادئة واسعة تحيط بها اليابسة',
        missing: [1, 3, 5]),
    MissingLettersWord(
        word: 'صيدليات',
        category: 'أماكن',
        clue: 'تشتري منها الدواء بوصفة الطبيب',
        missing: [1, 3, 5]),
  ]),
];

/// Every authored word, for solvability checks: no pattern plus
/// category may match two of these, and no distractor substitution
/// may land on one.
const Set<String> missingLettersBank = {
  'حصان',
  'أرنب',
  'تفاح',
  'موزة',
  'كتاب',
  'مكتب',
  'كرسي',
  'سرير',
  'شباك',
  'شمعة',
  'شجرة',
  'غيمة',
  'نجوم',
  'رياح',
  'وادي',
  'طبيب',
  'معلم',
  'خباز',
  'نجار',
  'رسام',
  'قطار',
  'مركب',
  'عجلة',
  'قميص',
  'حذاء',
  'أسنان',
  'عيون',
  'قلوب',
  'أصابع',
  'شفاه',
  'مانجو',
  'رمان',
  'ليمون',
  'خيار',
  'طماطم',
  'زرافة',
  'ثعلب',
  'بطريق',
  'ضفدع',
  'بومة',
  'مطبخ',
  'حديقة',
  'مكتبة',
  'متجر',
  'مطار',
  'ساعة',
  'مفتاح',
  'مرآة',
  'هاتف',
  'مصباح',
  'فراشة',
  'جرادة',
  'سرطان',
  'حمامة',
  'غزالة',
  'بطاطس',
  'سبانخ',
  'برقوق',
  'سفرجل',
  'أجبان',
  'خريطة',
  'مسطرة',
  'ممحاة',
  'حقيبة',
  'كراسة',
  'مهندس',
  'مزارع',
  'محامي',
  'ممرضة',
  'أستاذ',
  'كنيسة',
  'جزيرة',
  'صحراء',
  'بحيرة',
  'بركان',
  'تمساح',
  'غوريلا',
  'كركدن',
  'دجاجة',
  'نعامة',
  'برتقال',
  'أناناس',
  'فراولة',
  'بابايا',
  'زيتون',
  'تلفاز',
  'ثلاجة',
  'غسالة',
  'مكواة',
  'مروحة',
  'مستشفى',
  'صيدلية',
  'جامعة',
  'سينما',
  'استاد',
  'حاسوب',
  'طابعة',
  'كاميرا',
  'سماعة',
  'بطارية',
  'إطفائي',
  'سلحفاة',
  'حلويات',
  'جلابية',
  'شلالات',
  'أخطبوط',
  'معجنات',
  'بازلاء',
  'خنفساء',
  'محافظة',
  'مستودع',
  'مغارات',
  'أعاصير',
  'مكسرات',
  'بيجامة',
  'حافلات',
  'طائرات',
  'صواريخ',
  'طواويس',
  'فراشات',
  'جواميس',
  'صراصير',
  'ملوخية',
  'مسامير',
  'جاذبية',
  'عنكبوت',
  'كهربائي',
  'معكرونة',
  'باذنجان',
  'تلسكوب',
  'شمبانزي',
  'مهندسون',
  'مشروبات',
  'فاصوليا',
  'موسوعة',
  'ببغاوات',
  'مزارعون',
  'مخللات',
  'خضروات',
  'قواميس',
  'فلامنجو',
  'محامون',
  'مقبلات',
  'براكين',
  'كراسات',
  'ثعابين',
  'معلمون',
  'شوربات',
  'بحيرات',
  'صيدليات',
};

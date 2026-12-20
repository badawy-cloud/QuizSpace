// The automatic icon's calendar: seasons, New Year, and the Hijri
// occasions on their Umm al-Qura expected dates (2026–2028), with the
// priority order the picker promises — an Eid inside a season wins, and
// Ramadan hands over to Eid al-Fitr without a gap day.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:quizspace_mobile/services/app_icon_service.dart';

AppIconVariant on(int year, int month, int day) =>
    AppIconSchedule.variantForDate(DateTime(year, month, day));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('automatic by default', () {
    test('on when never chosen, explicit off sticks', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await AppIconService().autoEnabled(), isTrue);
      SharedPreferences.setMockInitialValues({'app_icon_auto': false});
      expect(await AppIconService().autoEnabled(), isFalse);
    });
  });

  group('seasons', () {
    test('plain season days', () {
      expect(on(2026, 1, 15), AppIconVariant.winter);
      expect(on(2026, 4, 15), AppIconVariant.spring);
      expect(on(2026, 7, 15), AppIconVariant.summer);
      expect(on(2026, 10, 15), AppIconVariant.autumn);
      expect(on(2026, 12, 18), AppIconVariant.winter);
    });

    test('season boundaries', () {
      expect(on(2026, 2, 28), AppIconVariant.ramadan); // inside Ramadan
      expect(on(2026, 6, 1), AppIconVariant.summer);
      expect(on(2026, 9, 1), AppIconVariant.autumn);
      expect(on(2026, 12, 1), AppIconVariant.winter);
    });
  });

  group('new year', () {
    test('30 Dec to 2 Jan, across the boundary', () {
      expect(on(2026, 12, 29), AppIconVariant.winter);
      expect(on(2026, 12, 30), AppIconVariant.newYear);
      expect(on(2026, 12, 31), AppIconVariant.newYear);
      expect(on(2027, 1, 1), AppIconVariant.newYear);
      expect(on(2027, 1, 2), AppIconVariant.newYear);
      expect(on(2027, 1, 3), AppIconVariant.winter);
    });
  });

  group('ramadan and eid al-fitr', () {
    test('2026: Ramadan 18 Feb, Eid 20 Mar', () {
      expect(on(2026, 2, 16), AppIconVariant.winter);
      expect(on(2026, 2, 17), AppIconVariant.ramadan); // opens a day early
      expect(on(2026, 2, 18), AppIconVariant.ramadan);
      expect(on(2026, 3, 18), AppIconVariant.ramadan);
      expect(on(2026, 3, 19), AppIconVariant.eidFitr); // eve, sighting margin
      expect(on(2026, 3, 20), AppIconVariant.eidFitr);
      expect(on(2026, 3, 22), AppIconVariant.eidFitr);
      expect(on(2026, 3, 23), AppIconVariant.spring);
    });

    test('2027: Ramadan 8 Feb, Eid 9 Mar', () {
      expect(on(2027, 2, 7), AppIconVariant.ramadan);
      expect(on(2027, 3, 7), AppIconVariant.ramadan);
      expect(on(2027, 3, 9), AppIconVariant.eidFitr);
      expect(on(2027, 3, 12), AppIconVariant.spring);
    });

    test('2028: Ramadan 28 Jan, Eid 26 Feb', () {
      expect(on(2028, 1, 27), AppIconVariant.ramadan);
      expect(on(2028, 2, 24), AppIconVariant.ramadan);
      expect(on(2028, 2, 26), AppIconVariant.eidFitr);
      expect(on(2028, 3, 1), AppIconVariant.spring);
    });
  });

  group('eid al-adha', () {
    test('from Arafah through Tashreeq, each table year', () {
      // 2026: Eid 27 May.
      expect(on(2026, 5, 25), AppIconVariant.spring);
      expect(on(2026, 5, 26), AppIconVariant.eidAdha); // Arafah
      expect(on(2026, 5, 27), AppIconVariant.eidAdha);
      expect(on(2026, 5, 30), AppIconVariant.eidAdha);
      expect(on(2026, 5, 31), AppIconVariant.spring);
      // 2027: Eid 16 May. 2028: Eid 5 May.
      expect(on(2027, 5, 16), AppIconVariant.eidAdha);
      expect(on(2028, 5, 5), AppIconVariant.eidAdha);
    });
  });

  group('after the table', () {
    test('seasons and new year keep working, hijri stops matching', () {
      expect(on(2029, 2, 10), AppIconVariant.winter);
      expect(on(2029, 12, 31), AppIconVariant.newYear);
      expect(on(2030, 6, 15), AppIconVariant.summer);
    });
  });

  group('variant ids', () {
    test('round-trip and tolerant fallback', () {
      for (final variant in AppIconVariant.values) {
        expect(AppIconVariant.fromId(variant.id), variant);
        expect(variant.previewAsset, 'assets/app_icons/icon_${variant.id}.png');
      }
      expect(AppIconVariant.fromId(null), AppIconVariant.defaultIcon);
      expect(AppIconVariant.fromId('nope'), AppIconVariant.defaultIcon);
    });
  });
}

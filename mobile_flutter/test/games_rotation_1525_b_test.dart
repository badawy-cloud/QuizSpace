// Rotation 1525 worker B: store / coins / coupons surface.
// Pure-logic guards for the store screen: an unknown price never reads
// free, a cash bundle opens only with a sane pounds price, server
// refusals (insufficient balance above all) are said plainly in Arabic
// whatever case/code the server used, duplicate/id-less cash orders
// are filtered, and a nameless row still gets an honest label.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/models/billing_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/store_screen.dart';

StoreItem _item({
  String type = 'frame',
  String name = 'Frame',
  String nameAr = 'إطار',
  int coins = 0,
  int points = 0,
  double egp = 0,
}) =>
    StoreItem(
      id: 'item-1',
      type: type,
      name: name,
      nameAr: nameAr,
      description: '',
      descriptionAr: '',
      pricePoints: points,
      priceCoins: coins,
      priceEgp: egp,
      minPlan: 'free',
      featured: false,
      imageUrl: null,
      owned: false,
    );

void main() {
  group('storePriceLabel / storePriceKnown', () {
    test('genuinely free row reads مجانًا and is known', () {
      expect(storePriceLabel(_item()), 'مجانًا');
      expect(storePriceKnown(_item()), isTrue);
    });

    test('NaN pounds price is unknown, never free', () {
      final item = _item(egp: double.nan);
      expect(item.free, isFalse);
      expect(storePriceKnown(item), isFalse);
      expect(storePriceLabel(item), 'السعر لسه هيتحدد');
    });

    test('infinite pounds price is unknown, never free', () {
      final item = _item(egp: double.infinity);
      expect(storePriceKnown(item), isFalse);
      expect(storePriceLabel(item), 'السعر لسه هيتحدد');
    });

    test('coins and points prices quote their currency', () {
      expect(storePriceLabel(_item(coins: 50)), '50 عملة');
      expect(storePriceLabel(_item(points: 120)), '120 نقطة');
      expect(storePriceKnown(_item(coins: 50)), isTrue);
    });

    test('cash bundle quotes pounds, not a beside-recorded coins price', () {
      final item = _item(type: 'points_bundle', coins: 999, egp: 60);
      expect(storePriceLabel(item), '60 جنيه');
    });

    test('cash bundle with no sane pounds price falls back honestly', () {
      expect(
        storePriceLabel(_item(type: 'points_bundle', coins: 999)),
        '999 عملة',
      );
      expect(
        storePriceLabel(_item(type: 'points_bundle')),
        'السعر لسه هيتحدد',
      );
      expect(
        storePriceLabel(_item(type: 'points_bundle', egp: double.nan)),
        'السعر لسه هيتحدد',
      );
    });
  });

  group('storeCashOrderable', () {
    test('only a points bundle with a finite positive price opens', () {
      expect(storeCashOrderable(_item(type: 'points_bundle', egp: 60)), isTrue);
      expect(storeCashOrderable(_item(egp: 60)), isFalse);
      expect(storeCashOrderable(_item(type: 'points_bundle')), isFalse);
      expect(
        storeCashOrderable(_item(type: 'points_bundle', egp: -60)),
        isFalse,
      );
      expect(
        storeCashOrderable(_item(type: 'points_bundle', egp: double.nan)),
        isFalse,
      );
      expect(
        storeCashOrderable(
            _item(type: 'points_bundle', egp: double.infinity)),
        isFalse,
      );
    });

    test('absurd pounds figure never opens a transfer sheet', () {
      expect(
        storeCashOrderable(_item(type: 'points_bundle', egp: 1e12)),
        isFalse,
      );
    });
  });

  group('storeFailureLabel', () {
    const fallback = 'الشراء ماتمّش دلوقتي.';

    test('insufficient balance is plain, any case or code', () {
      for (final message in [
        'Not enough coins',
        'not enough points',
        'NOT ENOUGH STARS',
        'insufficient_balance',
        'not_enough_coins',
      ]) {
        expect(
          storeFailureLabel(message, fallback),
          contains('رصيدك مش مكفّي'),
          reason: message,
        );
      }
    });

    test('already owned and plan refusals map by meaning', () {
      expect(storeFailureLabel('already owned', fallback),
          contains('مملوك عندك'));
      expect(storeFailureLabel('requires a higher membership plan', fallback),
          contains('باقة أعلى'));
      expect(storeFailureLabel('plan_required', fallback),
          contains('باقة أعلى'));
      expect(storeFailureLabel('item not available', fallback),
          contains('مش متاح'));
    });

    test('Arabic server message passes through untouched', () {
      expect(storeFailureLabel('رصيدك خلص يا بطل', fallback),
          'رصيدك خلص يا بطل');
    });

    test('raw English code never shows; fallback stands', () {
      expect(storeFailureLabel('purchase_failed', fallback), fallback);
      expect(storeFailureLabel('', fallback), fallback);
      expect(storeFailureLabel('   ', fallback), fallback);
    });
  });

  group('dedupeStoreOrders', () {
    test('duplicate ids collapse to the first row, order kept', () {
      final orders = dedupeStoreOrders(const [
        StoreCashOrder(id: 'a', itemName: 'أول'),
        StoreCashOrder(id: 'b'),
        StoreCashOrder(id: 'a', itemName: 'مكرر'),
      ]);
      expect(orders.map((o) => o.id), ['a', 'b']);
      expect(orders.first.itemName, 'أول');
    });

    test('blank and whitespace ids are filtered', () {
      final orders = dedupeStoreOrders(const [
        StoreCashOrder(id: ''),
        StoreCashOrder(id: '  '),
        StoreCashOrder(id: 'c'),
      ]);
      expect(orders.map((o) => o.id), ['c']);
    });

    test('empty input stays empty', () {
      expect(dedupeStoreOrders(const []), isEmpty);
    });
  });

  group('storeDisplayName', () {
    test('Arabic name wins, English is the fallback', () {
      expect(storeDisplayName(_item()), 'إطار');
      expect(storeDisplayName(_item(nameAr: '  ')), 'Frame');
    });

    test('nameless row gets an honest label, never blank', () {
      expect(storeDisplayName(_item(name: '', nameAr: ' ')),
          'عنصر في المتجر');
    });
  });
}

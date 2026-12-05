import 'package:flutter_test/flutter_test.dart';
import 'package:trueledger/domain/models/models.dart';
import 'package:trueledger/domain/services/pattern_insight_engine.dart';

void main() {
  const engine = PatternInsightEngine();
  var nextId = 1;

  LedgerItem spend(String category, double amount, DateTime date) => LedgerItem(
      id: nextId++,
      label: category,
      amount: amount,
      date: date,
      type: 'Variable');

  LedgerItem income(double amount, DateTime date) => LedgerItem(
      id: nextId++,
      label: 'Salary',
      amount: amount,
      date: date,
      type: 'Income');

  group('categoryTrends', () {
    // "Now" is mid-December 2026: complete months are Aug, Sep, Oct, Nov.
    final now = DateTime(2026, 12, 15);

    List<LedgerItem> monthly(String category, List<double> amounts) => [
          for (var i = 0; i < amounts.length; i++)
            spend(category, amounts[i], DateTime(2026, 8 + i, 10)),
        ];

    test('flags a category rising three months in a row', () {
      final tx = [
        ...monthly('Food', [8000, 9000, 10000, 11000]),
        ...monthly('Transport', [3000, 3000, 3000, 3000]),
      ];

      final insights = engine.analyze(tx, now);
      final rising =
          insights.where((i) => i.id == 'category_trend_rising_Food');

      expect(rising, hasLength(1));
      expect(rising.first.value, '+38%');
      expect(rising.first.type, InsightType.warning);
      expect(insights.any((i) => i.id.contains('Transport')), isFalse);
    });

    test('celebrates a category falling three months in a row', () {
      final tx = [
        ...monthly('Shopping', [12000, 10000, 8000, 6000]),
        ...monthly('Food', [9000, 9000, 9000, 9000]),
      ];

      final insights = engine.analyze(tx, now);
      final falling =
          insights.firstWhere((i) => i.id == 'category_trend_falling_Shopping');

      expect(falling.value, '-50%');
      expect(falling.type, InsightType.success);
    });

    test('ignores a streak broken by one flat month', () {
      final tx = monthly('Food', [8000, 9000, 9000, 12000]);
      expect(engine.categoryTrends(tx, now), isEmpty);
    });

    test('ignores tiny categories even if they rise steadily', () {
      final tx = [
        ...monthly('Food', [20000, 20000, 20000, 20000]),
        ...monthly('Stationery', [100, 150, 200, 300]),
      ];
      expect(engine.categoryTrends(tx, now), isEmpty);
    });

    test('ignores categories with a missing month', () {
      final tx = [
        spend('Travel', 5000, DateTime(2026, 9, 1)),
        spend('Travel', 8000, DateTime(2026, 10, 1)),
        spend('Travel', 12000, DateTime(2026, 11, 1)),
      ];
      expect(engine.categoryTrends(tx, now), isEmpty);
    });

    test('works across a year boundary', () {
      final feb = DateTime(2027, 2, 10);
      final tx = [
        spend('Food', 8000, DateTime(2026, 10, 5)),
        spend('Food', 9000, DateTime(2026, 11, 5)),
        spend('Food', 10000, DateTime(2026, 12, 5)),
        spend('Food', 12000, DateTime(2027, 1, 5)),
      ];
      expect(engine.categoryTrends(tx, feb).single.id,
          'category_trend_rising_Food');
    });
  });

  group('weekendRhythm', () {
    // Monday 14 Dec 2026; the window is the 56 days before it.
    final now = DateTime(2026, 12, 14);

    List<LedgerItem> eightWeeks(
        {required double weekend, required double weekday}) {
      final tx = <LedgerItem>[];
      for (var i = 1; i <= 56; i++) {
        final d = DateTime(now.year, now.month, now.day - i);
        final isWeekend =
            d.weekday == DateTime.saturday || d.weekday == DateTime.sunday;
        tx.add(spend('Food', isWeekend ? weekend : weekday, d));
      }
      return tx;
    }

    test('detects heavier weekend spending', () {
      final insights =
          engine.weekendRhythm(eightWeeks(weekend: 1500, weekday: 1000), now);
      expect(insights.single.id, 'rhythm_weekend');
      expect(insights.single.value, '+50%');
    });

    test('detects heavier weekday spending', () {
      final insights =
          engine.weekendRhythm(eightWeeks(weekend: 500, weekday: 1000), now);
      expect(insights.single.id, 'rhythm_weekday');
      expect(insights.single.value, '+100%');
    });

    test('stays quiet when spending is even', () {
      expect(
          engine.weekendRhythm(eightWeeks(weekend: 1100, weekday: 1000), now),
          isEmpty);
    });

    test('needs enough transactions', () {
      final tx = [
        spend('Food', 5000, DateTime(2026, 12, 12)), // Saturday
        spend('Food', 100, DateTime(2026, 12, 9)),
      ];
      expect(engine.weekendRhythm(tx, now), isEmpty);
    });

    test("ignores today's partial spending", () {
      final tx = [
        ...eightWeeks(weekend: 1000, weekday: 1000),
        spend('Food', 100000, now),
      ];
      expect(engine.weekendRhythm(tx, now), isEmpty);
    });
  });

  group('paydayRhythm', () {
    final now = DateTime(2026, 12, 20);

    List<LedgerItem> withPaydays({required double paydayWeekSpend}) {
      final tx = <LedgerItem>[];
      final paydays = [
        DateTime(2026, 10, 1),
        DateTime(2026, 11, 1),
        DateTime(2026, 12, 1),
      ];
      for (final p in paydays) {
        tx.add(income(100000, p));
      }
      final windowStart = DateTime(2026, 9, 21);
      for (var d = windowStart;
          d.isBefore(now);
          d = DateTime(d.year, d.month, d.day + 1)) {
        final afterPayday = d.day >= 1 && d.day <= 7;
        tx.add(spend('Food', afterPayday ? paydayWeekSpend : 1000, d));
      }
      return tx;
    }

    test('detects a spending spike in the week after payday', () {
      final tx = withPaydays(paydayWeekSpend: 2000);
      final spending = tx.where((t) => t.type == 'Variable').toList();
      final insights = engine.paydayRhythm(spending, tx, now);

      expect(insights.single.id, 'rhythm_payday');
      expect(insights.single.value, '+100%');
    });

    test('stays quiet without a spike', () {
      final tx = withPaydays(paydayWeekSpend: 1100);
      final spending = tx.where((t) => t.type == 'Variable').toList();
      expect(engine.paydayRhythm(spending, tx, now), isEmpty);
    });

    test('needs at least two paydays', () {
      final tx = [
        income(100000, DateTime(2026, 12, 1)),
        for (var day = 1; day < 20; day++)
          spend('Food', day <= 7 ? 5000 : 500, DateTime(2026, 12, day)),
      ];
      final spending = tx.where((t) => t.type == 'Variable').toList();
      expect(engine.paydayRhythm(spending, tx, now), isEmpty);
    });
  });

  test('returns nothing without spending data', () {
    expect(engine.analyze(const [], DateTime(2026, 12, 1)), isEmpty);
  });
}

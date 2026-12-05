import 'package:flutter_test/flutter_test.dart';
import 'package:trueledger/domain/logic/quick_entry_parser.dart';

void main() {
  // Wednesday, 16 December 2026.
  final now = DateTime(2026, 12, 16, 14, 30);
  const categories = [
    'Food',
    'Groceries',
    'Transport',
    'Shopping',
    'Utility',
    'Entertainment',
    'Travel',
    'Medical',
    'Education',
  ];
  const payments = [
    'Cash',
    'UPI',
    'Net Banking',
    'Generic Card',
    'HDFC Regalia'
  ];

  ParsedQuickEntry parse(String s) => QuickEntryParser.parse(s,
      now: now, categories: categories, paymentMethods: payments);

  group('amount', () {
    test('plain number', () => expect(parse('coffee 250').amount, 250));
    test('currency symbol', () => expect(parse('coffee ₹250').amount, 250));
    test('rs prefix word', () => expect(parse('rs 99 chai').amount, 99));
    test('rs. attached', () => expect(parse('rs.120 auto').amount, 120));
    test('decimals', () => expect(parse('milk 56.50').amount, 56.5));
    test('k suffix', () => expect(parse('rent 1.2k').amount, 1200));
    test('lakh suffix', () => expect(parse('car 2l').amount, 200000));
    test('indian grouping', () => expect(parse('tv 1,25,000').amount, 125000));
    test('/- suffix', () => expect(parse('lunch 450/-').amount, 450));
    test('largest number wins', () {
      expect(parse('2 coffees 300').amount, 300);
      expect(parse('300 for 2 coffees').amount, 300);
    });
    test('currency-marked number beats a larger bare one', () {
      expect(parse('room 1203 ₹400').amount, 400);
    });
    test('none', () => expect(parse('coffee').amount, isNull));
  });

  group('date', () {
    DateTime d(int m, int day, [int y = 2026]) => DateTime(y, m, day);

    test('today', () => expect(parse('coffee 250 today').date, d(12, 16)));
    test('yesterday',
        () => expect(parse('coffee 250 yesterday').date, d(12, 15)));
    test('day before yesterday',
        () => expect(parse('day before yesterday lunch 300').date, d(12, 14)));
    test('n days ago',
        () => expect(parse('cab 400 3 days ago').date, d(12, 13)));
    test('weekday means most recent', () {
      expect(parse('movie 600 on monday').date, d(12, 14));
      expect(parse('movie 600 friday').date, d(12, 11));
    });
    test('same weekday is today, "last" goes back a week', () {
      expect(parse('lunch 200 wednesday').date, d(12, 16));
      expect(parse('lunch 200 last wednesday').date, d(12, 9));
    });
    test('ordinal in the past this month',
        () => expect(parse('rent 15000 5th').date, d(12, 5)));
    test('ordinal in the future rolls back a month',
        () => expect(parse('rent 15000 20th').date, d(11, 20)));
    test('"on 5" is a date, not an amount', () {
      final p = parse('groceries 800 on 5');
      expect(p.date, d(12, 5));
      expect(p.amount, 800);
    });
    test(
        'day + month', () => expect(parse('flight 9000 3 nov').date, d(11, 3)));
    test('month + day',
        () => expect(parse('flight 9000 nov 3rd').date, d(11, 3)));
    test('future month rolls back a year',
        () => expect(parse('hotel 5000 25 dec').date, d(12, 25, 2025)));
    test('clamps to month length',
        () => expect(parse('fees 900 31 feb').date, d(2, 28)));
    test('none', () => expect(parse('coffee 250').date, isNull));
  });

  group('category', () {
    test('keyword', () {
      expect(parse('coffee 250').category, 'Food');
      expect(parse('uber 340').category, 'Transport');
      expect(parse('blinkit 640').category, 'Groceries');
      expect(parse('pharmacy 120').category, 'Medical');
    });
    test('plural keyword',
        () => expect(parse('vegetables 90').category, 'Groceries'));
    test('category name itself wins',
        () => expect(parse('shopping 999 amazon').category, 'Shopping'));
    test('matches user category by alias', () {
      final p = QuickEntryParser.parse('dinner 900',
          now: now, categories: const ['Dining Out', 'Rent']);
      expect(p.category, 'Dining Out');
    });
    test('never returns a category the user does not have', () {
      final p = QuickEntryParser.parse('uber 340',
          now: now, categories: const ['Food', 'Rent']);
      expect(p.category, isNull);
    });
    test('unknown', () => expect(parse('xyz 100').category, isNull));
  });

  group('payment method', () {
    test('keyword',
        () => expect(parse('uber 340 via upi').paymentMethod, 'UPI'));
    test('upi app name',
        () => expect(parse('chai 20 gpay').paymentMethod, 'UPI'));
    test('cash', () => expect(parse('auto 60 cash').paymentMethod, 'Cash'));
    test('multi-word card nickname', () {
      expect(parse('dinner 2400 hdfc regalia').paymentMethod, 'HDFC Regalia');
    });
    test('none', () => expect(parse('coffee 250').paymentMethod, isNull));
  });

  group('description', () {
    test('strips amount, date, payment and fillers', () {
      expect(
          parse('spent 250 on coffee yesterday via upi').description, 'Coffee');
    });
    test('keeps meaningful words', () {
      expect(parse('lunch at subway 320').description, 'Lunch at subway');
    });
    test('keeps original casing', () {
      expect(parse('Starbucks latte 380').description, 'Starbucks latte');
    });
  });

  group('full sentences', () {
    test('everything at once', () {
      final p = parse('paid ₹1,250 for groceries at dmart on 5th using cash');
      expect(p.amount, 1250);
      expect(p.date, DateTime(2026, 12, 5));
      expect(p.category, 'Groceries');
      expect(p.paymentMethod, 'Cash');
      expect(p.description, 'Groceries at dmart');
      expect(p.hasStructuredData, isTrue);
    });

    test('empty input', () {
      final p = parse('   ');
      expect(p.hasStructuredData, isFalse);
      expect(p.description, '');
    });
  });
}

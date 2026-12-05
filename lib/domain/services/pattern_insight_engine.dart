import 'package:trueledger/core/utils/currency_formatter.dart';
import 'package:trueledger/domain/models/models.dart';

/// Derives behavioural insights from raw transactions, entirely on-device.
///
/// Two families of pattern are detected:
/// * **Category trends**: a spending category that has risen (or fallen) for
///   three consecutive complete months.
/// * **Spending rhythm**: spending that clusters on weekends, or in the week
///   right after payday.
///
/// The engine is pure and deterministic: it takes transactions and a clock,
/// and returns candidate [AIInsight]s. Cooldowns, snoozing and the
/// priority caps are applied afterwards by `IntelligenceService`.
class PatternInsightEngine {
  const PatternInsightEngine();

  /// How far back the caller should load transactions for [analyze] to have
  /// enough history: four complete months plus the current one.
  static DateTime historyStart(DateTime now) =>
      DateTime(now.year, now.month - 4, 1);

  // --- Category trend thresholds ---
  /// Each month must beat the previous one by at least this ratio.
  static const double _stepRatio = 1.05;

  /// Overall change across the streak needed to be worth mentioning.
  static const double _minTrendChange = 0.25;

  /// The category must be at least this share of last month's variable spend,
  /// so tiny categories (₹50 → ₹80 → ₹120) don't generate noise.
  static const double _minCategoryShare = 0.05;

  // --- Rhythm thresholds ---
  static const int _rhythmWindowDays = 56; // 8 full weeks
  static const double _rhythmRatio = 1.3;
  static const int _minRhythmTransactions = 10;
  static const int _minWeekendTransactions = 4;

  static const int _paydayWindowDays = 7;
  static const double _paydayRatio = 1.4;
  static const int _minPaydays = 2;

  List<AIInsight> analyze(List<LedgerItem> transactions, DateTime now) {
    final spending = transactions
        .where((t) => t.type == 'Variable' && t.amount > 0)
        .toList(growable: false);
    if (spending.isEmpty) return const [];

    final today = _dateOnly(now);
    return [
      ...categoryTrends(spending, today),
      ...weekendRhythm(spending, today),
      ...paydayRhythm(spending, transactions, today),
    ];
  }

  /// Categories whose spend moved in the same direction for the last three
  /// complete months (four data points: M-4 → M-3 → M-2 → M-1).
  List<AIInsight> categoryTrends(List<LedgerItem> spending, DateTime today) {
    final months =
        List.generate(4, (i) => DateTime(today.year, today.month - 4 + i, 1));
    final monthKeys = months.map(_monthKey).toList();

    final byCategory = <String, List<double>>{};
    double lastMonthAll = 0;
    for (final t in spending) {
      final idx = monthKeys.indexOf(_monthKey(t.date));
      if (idx < 0) continue;
      byCategory.putIfAbsent(t.label, () => List.filled(4, 0))[idx] += t.amount;
      if (idx == 3) lastMonthAll += t.amount;
    }
    if (lastMonthAll <= 0) return const [];

    _Trend? rising;
    _Trend? falling;
    byCategory.forEach((category, series) {
      if (series.any((v) => v <= 0)) return;
      final change = (series[3] - series[0]) / series[0];

      final isRising = _isMonotonic(series, increasing: true) &&
          change >= _minTrendChange &&
          series[3] >= lastMonthAll * _minCategoryShare;
      final isFalling = _isMonotonic(series, increasing: false) &&
          change <= -_minTrendChange &&
          series[0] >= lastMonthAll * _minCategoryShare;

      final delta = (series[3] - series[0]).abs();
      if (isRising && (rising == null || delta > rising!.delta)) {
        rising = _Trend(category, series, change, delta);
      }
      if (isFalling && (falling == null || delta > falling!.delta)) {
        falling = _Trend(category, series, change, delta);
      }
    });

    final insights = <AIInsight>[];
    final r = rising;
    if (r != null) {
      final pct = (r.change * 100).round();
      insights.add(AIInsight(
        id: 'category_trend_rising_${r.category}',
        title: 'RISING: ${r.category.toUpperCase()}',
        body:
            '${r.category} spending has gone up 3 months in a row, from ${_money(r.series.first)} to ${_money(r.series.last)} (+$pct%). Worth a look before it becomes the new normal.',
        type: InsightType.warning,
        priority: InsightPriority.medium,
        value: '+$pct%',
        currencyValue: r.series.last,
        confidence: 0.8,
        group: InsightGroup.trend,
        cooldown: const Duration(days: 14),
      ));
    }
    final f = falling;
    if (f != null) {
      final pct = (f.change.abs() * 100).round();
      insights.add(AIInsight(
        id: 'category_trend_falling_${f.category}',
        title: 'TRENDING DOWN: ${f.category.toUpperCase()}',
        body:
            "You've cut ${f.category} spending 3 months running, from ${_money(f.series.first)} to ${_money(f.series.last)} (-$pct%). Nice work keeping it going.",
        type: InsightType.success,
        priority: InsightPriority.medium,
        value: '-$pct%',
        currencyValue: f.series.last,
        confidence: 0.78,
        group: InsightGroup.trend,
        cooldown: const Duration(days: 21),
      ));
    }
    return insights;
  }

  /// Compares average spend per weekend day with average per weekday over the
  /// last eight complete weeks (excluding today, which is still in progress).
  List<AIInsight> weekendRhythm(List<LedgerItem> spending, DateTime today) {
    final start = today.subtract(const Duration(days: _rhythmWindowDays));
    final window = spending.where((t) {
      final d = _dateOnly(t.date);
      return !d.isBefore(start) && d.isBefore(today);
    }).toList();
    if (window.length < _minRhythmTransactions) return const [];

    double weekendTotal = 0, weekdayTotal = 0;
    int weekendCount = 0;
    for (final t in window) {
      if (_isWeekend(t.date)) {
        weekendTotal += t.amount;
        weekendCount++;
      } else {
        weekdayTotal += t.amount;
      }
    }
    if (weekendCount < _minWeekendTransactions) return const [];

    int weekendDays = 0;
    for (var d = start; d.isBefore(today); d = _addDays(d, 1)) {
      if (_isWeekend(d)) weekendDays++;
    }
    final weekdayDays = _rhythmWindowDays - weekendDays;
    final weekendAvg = weekendTotal / weekendDays;
    final weekdayAvg = weekdayTotal / weekdayDays;
    if (weekendAvg <= 0 || weekdayAvg <= 0) return const [];

    if (weekendAvg >= weekdayAvg * _rhythmRatio) {
      final pct = ((weekendAvg / weekdayAvg - 1) * 100).round();
      return [
        AIInsight(
          id: 'rhythm_weekend',
          title: 'WEEKEND SPENDER',
          body:
              'Over the last 8 weeks you spent $pct% more per day on weekends (${_money(weekendAvg)}/day) than on weekdays (${_money(weekdayAvg)}/day). Planning weekends ahead is the easiest place to save.',
          type: InsightType.info,
          priority: InsightPriority.medium,
          value: '+$pct%',
          currencyValue: weekendAvg,
          confidence: 0.75,
          group: InsightGroup.behavioral,
          cooldown: const Duration(days: 30),
        )
      ];
    }
    if (weekdayAvg >= weekendAvg * _rhythmRatio) {
      final pct = ((weekdayAvg / weekendAvg - 1) * 100).round();
      return [
        AIInsight(
          id: 'rhythm_weekday',
          title: 'WEEKDAY SPENDER',
          body:
              'Over the last 8 weeks you spent $pct% more per day on weekdays (${_money(weekdayAvg)}/day) than on weekends (${_money(weekendAvg)}/day). Commutes, lunches and coffees add up.',
          type: InsightType.info,
          priority: InsightPriority.medium,
          value: '+$pct%',
          currencyValue: weekdayAvg,
          confidence: 0.72,
          group: InsightGroup.behavioral,
          cooldown: const Duration(days: 30),
        )
      ];
    }
    return const [];
  }

  /// Detects spending that spikes in the 7 days after the main income of each
  /// month lands. Payday is the date of the largest income entry per month.
  List<AIInsight> paydayRhythm(
    List<LedgerItem> spending,
    List<LedgerItem> all,
    DateTime today,
  ) {
    final windowStart = today.subtract(const Duration(days: 90));

    final largestIncomeByMonth = <String, LedgerItem>{};
    for (final t in all) {
      if (t.type != 'Income' || t.amount <= 0) continue;
      final d = _dateOnly(t.date);
      if (d.isBefore(windowStart)) continue;
      // Only paydays whose full following week is already in the past.
      if (!_addDays(d, _paydayWindowDays).isBefore(today)) continue;
      final key = _monthKey(d);
      final current = largestIncomeByMonth[key];
      if (current == null || t.amount > current.amount) {
        largestIncomeByMonth[key] = t;
      }
    }
    if (largestIncomeByMonth.length < _minPaydays) return const [];

    final paydayDays = <DateTime>{};
    for (final income in largestIncomeByMonth.values) {
      final payday = _dateOnly(income.date);
      for (var i = 0; i < _paydayWindowDays; i++) {
        paydayDays.add(_addDays(payday, i));
      }
    }

    double paydayTotal = 0, otherTotal = 0;
    int paydayTxCount = 0;
    for (final t in spending) {
      final d = _dateOnly(t.date);
      if (d.isBefore(windowStart) || !d.isBefore(today)) continue;
      if (paydayDays.contains(d)) {
        paydayTotal += t.amount;
        paydayTxCount++;
      } else {
        otherTotal += t.amount;
      }
    }

    final totalDays = today.difference(windowStart).inDays;
    final paydayDayCount = paydayDays
        .where((d) => !d.isBefore(windowStart) && d.isBefore(today))
        .length;
    final otherDayCount = totalDays - paydayDayCount;
    if (paydayDayCount == 0 || otherDayCount <= 0 || paydayTxCount < 3) {
      return const [];
    }

    final paydayAvg = paydayTotal / paydayDayCount;
    final otherAvg = otherTotal / otherDayCount;
    if (otherAvg <= 0 || paydayAvg < otherAvg * _paydayRatio) {
      return const [];
    }

    final pct = ((paydayAvg / otherAvg - 1) * 100).round();
    return [
      AIInsight(
        id: 'rhythm_payday',
        title: 'PAYDAY EFFECT',
        body:
            'In the week after payday you spend $pct% more per day (${_money(paydayAvg)}/day vs ${_money(otherAvg)}/day the rest of the month). Moving savings out on payday can blunt the spike.',
        type: InsightType.info,
        priority: InsightPriority.medium,
        value: '+$pct%',
        currencyValue: paydayAvg,
        confidence: 0.76,
        group: InsightGroup.behavioral,
        cooldown: const Duration(days: 30),
      )
    ];
  }

  static bool _isMonotonic(List<double> s, {required bool increasing}) {
    for (var i = 1; i < s.length; i++) {
      final ok = increasing
          ? s[i] >= s[i - 1] * _stepRatio
          : s[i] * _stepRatio <= s[i - 1];
      if (!ok) return false;
    }
    return true;
  }

  static bool _isWeekend(DateTime d) =>
      d.weekday == DateTime.saturday || d.weekday == DateTime.sunday;

  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  // Calendar-day arithmetic that is safe across DST changes.
  static DateTime _addDays(DateTime d, int days) =>
      DateTime(d.year, d.month, d.day + days);

  static String _monthKey(DateTime d) => '${d.year}-${d.month}';

  static String _money(double v) => CurrencyFormatter.format(v);
}

class _Trend {
  final String category;
  final List<double> series;
  final double change;
  final double delta;
  _Trend(this.category, this.series, this.change, this.delta);
}

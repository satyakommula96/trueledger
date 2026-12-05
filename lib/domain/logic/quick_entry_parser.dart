/// On-device parser for free-text expense entries such as
/// `coffee 250 yesterday`, `uber ₹340 via upi on monday` or
/// `groceries 1.2k 5th`.
///
/// No network or model is involved: it is a small set of deterministic rules,
/// so the same input always gives the same result.
class ParsedQuickEntry {
  final double? amount;
  final DateTime? date;

  /// One of the category names passed to [QuickEntryParser.parse].
  final String? category;

  /// One of the payment methods passed to [QuickEntryParser.parse].
  final String? paymentMethod;

  /// The input with amount, date, payment and filler words removed,
  /// e.g. `Coffee` for `spent 250 on coffee yesterday`.
  final String description;

  const ParsedQuickEntry({
    this.amount,
    this.date,
    this.category,
    this.paymentMethod,
    this.description = '',
  });

  bool get hasStructuredData =>
      amount != null ||
      date != null ||
      category != null ||
      paymentMethod != null;
}

class QuickEntryParser {
  QuickEntryParser._();

  static const _months = {
    'jan': 1, 'january': 1, 'feb': 2, 'february': 2, 'mar': 3, 'march': 3, //
    'apr': 4, 'april': 4, 'may': 5, 'jun': 6, 'june': 6, 'jul': 7,
    'july': 7, 'aug': 8, 'august': 8, 'sep': 9, 'sept': 9, 'september': 9,
    'oct': 10, 'october': 10, 'nov': 11, 'november': 11, 'dec': 12,
    'december': 12,
  };

  static const _weekdays = {
    'mon': DateTime.monday, 'monday': DateTime.monday, //
    'tue': DateTime.tuesday, 'tues': DateTime.tuesday,
    'tuesday': DateTime.tuesday, 'wed': DateTime.wednesday,
    'wednesday': DateTime.wednesday, 'thu': DateTime.thursday,
    'thur': DateTime.thursday, 'thurs': DateTime.thursday,
    'thursday': DateTime.thursday, 'fri': DateTime.friday,
    'friday': DateTime.friday, 'sat': DateTime.saturday,
    'saturday': DateTime.saturday, 'sun': DateTime.sunday,
    'sunday': DateTime.sunday,
  };

  /// Words that carry no meaning for the description.
  static const _fillers = {
    'spent', 'spend', 'paid', 'pay', 'for', 'on', 'via', 'using', 'by', //
    'rs', 'rs.', 'inr', 'rupees', 'rupee', '₹', r'$', 'bought', 'got',
  };

  /// Fillers only dropped at the start or end ("lunch at subway" keeps "at").
  static const _edgeFillers = {'at', 'with', 'from', 'in', 'and', 'the'};

  static const _currencyWords = {
    'rs', 'rs.', 'inr', 'rupees', 'rupee', '₹', r'$', 'usd', 'dollars', //
  };

  /// Payment method keywords → canonical method names used by the app.
  static const _paymentKeywords = {
    'upi': 'UPI', 'gpay': 'UPI', 'phonepe': 'UPI', 'paytm': 'UPI', //
    'bhim': 'UPI', 'cash': 'Cash', 'netbanking': 'Net Banking',
    'neft': 'Net Banking', 'imps': 'Net Banking', 'card': 'Generic Card',
    'debit': 'Generic Card', 'credit': 'Generic Card',
  };

  /// Common merchant/item words → category name aliases. A keyword matches a
  /// user category if the category's name equals or starts with an alias.
  static const _categoryKeywords = <List<String>, List<String>>{
    ['food', 'dining', 'eating out', 'restaurant']: [
      'coffee', 'tea', 'chai', 'lunch', 'dinner', 'breakfast', 'brunch', //
      'snack', 'restaurant', 'cafe', 'swiggy', 'zomato', 'pizza', 'burger',
      'biryani', 'starbucks', 'dominos', 'mcdonalds', 'kfc', 'meal', 'food',
      'juice', 'icecream', 'bakery', 'dosa', 'samosa',
    ],
    ['groceries', 'grocery']: [
      'grocery', 'groceries', 'vegetable', 'veggies', 'fruit', 'milk', //
      'bigbasket', 'blinkit', 'zepto', 'dmart', 'supermarket', 'instamart',
      'kirana', 'eggs', 'bread',
    ],
    ['transport', 'commute', 'travel']: [
      'uber', 'ola', 'rapido', 'taxi', 'cab', 'auto', 'bus', 'metro', //
      'train', 'fuel', 'petrol', 'diesel', 'parking', 'toll', 'fastag',
    ],
    ['shopping']: [
      'amazon', 'flipkart', 'myntra', 'ajio', 'meesho', 'clothes', 'shoes', //
      'shirt', 'jeans', 'dress', 'shopping', 'gift',
    ],
    ['utility', 'utilities', 'bills']: [
      'electricity', 'water', 'gas', 'internet', 'wifi', 'broadband', //
      'recharge', 'dth', 'cylinder',
    ],
    ['entertainment', 'fun', 'leisure']: [
      'movie', 'cinema', 'concert', 'pvr', 'inox', 'game', 'bookmyshow', //
      'netflix', 'spotify', 'party',
    ],
    ['travel', 'trip', 'vacation']: [
      'flight', 'hotel', 'airbnb', 'trip', 'holiday', 'makemytrip', //
      'goibibo', 'irctc', 'oyo', 'resort',
    ],
    ['medical', 'health', 'healthcare']: [
      'doctor', 'medicine', 'pharmacy', 'hospital', 'apollo', 'clinic', //
      'pharmeasy', 'netmeds', 'dentist', 'lab', 'checkup',
    ],
    ['education', 'learning']: [
      'course', 'book', 'tuition', 'udemy', 'coursera', 'school', //
      'college', 'fees', 'exam', 'stationery',
    ],
  };

  static final _amountRe = RegExp(
      r'^(₹|rs\.?|inr|\$)?(\d{1,3}(?:,\d{2,3})+|\d+)(\.\d+)?(k|l|lakh|lac|lakhs)?(/-)?$');
  static final _ordinalRe = RegExp(r'^(\d{1,2})(st|nd|rd|th)$');
  static final _plainDayRe = RegExp(r'^\d{1,2}$');

  /// Parses [input] relative to [now]. [categories] and [paymentMethods] are
  /// the names available in the app; only those are ever returned.
  static ParsedQuickEntry parse(
    String input, {
    required DateTime now,
    List<String> categories = const [],
    List<String> paymentMethods = const [],
  }) {
    final original = input.trim().split(RegExp(r'\s+'));
    if (original.length == 1 && original.first.isEmpty) {
      return const ParsedQuickEntry();
    }
    final tokens = original.map((t) => t.toLowerCase()).toList();
    final used = List<bool>.filled(tokens.length, false);
    final today = DateTime(now.year, now.month, now.day);

    final date = _extractDate(tokens, used, today);
    final payment = _extractPayment(tokens, used, paymentMethods);
    final amount = _extractAmount(tokens, used);

    // Description: remaining words, minus fillers.
    final remaining = <String>[];
    for (var i = 0; i < tokens.length; i++) {
      if (used[i] || _fillers.contains(tokens[i])) continue;
      remaining.add(original[i]);
    }
    while (remaining.isNotEmpty &&
        _edgeFillers.contains(remaining.first.toLowerCase())) {
      remaining.removeAt(0);
    }
    while (remaining.isNotEmpty &&
        _edgeFillers.contains(remaining.last.toLowerCase())) {
      remaining.removeLast();
    }
    var description = remaining.join(' ');
    if (description.isNotEmpty) {
      description = description[0].toUpperCase() + description.substring(1);
    }

    return ParsedQuickEntry(
      amount: amount,
      date: date,
      category: matchCategory(description, categories),
      paymentMethod: payment,
      description: description,
    );
  }

  /// Finds the user category that best fits [text], first by the category's
  /// own name appearing in the text, then by well-known keywords.
  static String? matchCategory(String text, List<String> categories) {
    if (text.isEmpty || categories.isEmpty) return null;
    final lower = ' ${text.toLowerCase()} ';
    final words = lower
        .split(RegExp(r'[^a-z0-9]+'))
        .where((w) => w.isNotEmpty)
        .map(_singular)
        .toSet();

    // 1. The category name itself ("groceries 400", "medical 1200").
    for (final c in categories) {
      final name = c.toLowerCase();
      if (name.isEmpty) continue;
      if (lower.contains(' $name ') || words.contains(_singular(name))) {
        return c;
      }
    }

    // 2. Keywords → aliases → user category.
    for (final entry in _categoryKeywords.entries) {
      if (!entry.value.any((k) => words.contains(_singular(k)))) continue;
      for (final alias in entry.key) {
        for (final c in categories) {
          final name = c.toLowerCase();
          if (name == alias || name.startsWith(alias)) return c;
        }
      }
    }
    return null;
  }

  static DateTime? _extractDate(
      List<String> t, List<bool> used, DateTime today) {
    DateTime? result;

    void take(int start, int count, DateTime value) {
      // Also swallow a leading "on"/"last" that belongs to the phrase.
      var s = start;
      if (s > 0 && !used[s - 1] && (t[s - 1] == 'on' || t[s - 1] == 'last')) {
        s--;
      }
      for (var i = s; i < start + count; i++) {
        used[i] = true;
      }
      result = value;
    }

    for (var i = 0; i < t.length && result == null; i++) {
      final w = t[i];
      final next = i + 1 < t.length ? t[i + 1] : null;
      final next2 = i + 2 < t.length ? t[i + 2] : null;

      if (w == 'day' && next == 'before' && next2 == 'yesterday') {
        take(i, 3, _addDays(today, -2));
      } else if (w == 'today' || w == 'tonight') {
        take(i, 1, today);
      } else if (w == 'yesterday' || w == 'yday' || w == 'yest') {
        take(i, 1, _addDays(today, -1));
      } else if (int.tryParse(w) != null &&
          (next == 'days' || next == 'day') &&
          next2 == 'ago') {
        take(i, 3, _addDays(today, -int.parse(w)));
      } else if (w == 'last' && next == 'week') {
        take(i, 2, _addDays(today, -7));
      } else if (_weekdays.containsKey(w)) {
        final target = _weekdays[w]!;
        var back = (today.weekday - target) % 7;
        final saidLast = i > 0 && t[i - 1] == 'last';
        if (saidLast && back == 0) back = 7;
        take(i, 1, _addDays(today, -back));
      } else if (_months.containsKey(w) && next != null) {
        final day = _dayNumber(next);
        if (day != null) take(i, 2, _pastDate(today, _months[w]!, day));
      } else if (_dayNumber(w) != null &&
          next != null &&
          _months.containsKey(next)) {
        take(i, 2, _pastDate(today, _months[next]!, _dayNumber(w)!));
      } else if (_ordinalRe.hasMatch(w)) {
        final day = _dayNumber(w)!;
        take(i, 1, _pastDayOfMonth(today, day));
      } else if (w == 'on' && next != null && _plainDayRe.hasMatch(next)) {
        // "on 5" → the 5th; a bare number without "on" is treated as amount.
        final day = int.parse(next);
        if (day >= 1 && day <= 31) {
          used[i] = true;
          take(i + 1, 1, _pastDayOfMonth(today, day));
        }
      }
    }
    return result;
  }

  static String? _extractPayment(
      List<String> t, List<bool> used, List<String> methods) {
    if (methods.isEmpty) return null;
    for (var i = 0; i < t.length; i++) {
      if (used[i]) continue;
      String? match;
      // Exact method names, including multi-word ones and card nicknames.
      for (final m in methods) {
        final parts = m.toLowerCase().split(RegExp(r'\s+'));
        if (i + parts.length > t.length) continue;
        var ok = true;
        for (var j = 0; j < parts.length; j++) {
          if (t[i + j] != parts[j] || used[i + j]) ok = false;
        }
        if (ok) {
          for (var j = 0; j < parts.length; j++) {
            used[i + j] = true;
          }
          match = m;
          break;
        }
      }
      if (match == null) {
        final canonical = _paymentKeywords[t[i]];
        if (canonical != null) {
          match = methods.firstWhere(
              (m) => m.toLowerCase() == canonical.toLowerCase(),
              orElse: () => '');
          if (match.isEmpty) {
            match = null;
          } else {
            used[i] = true;
          }
        }
      }
      if (match != null) {
        if (i > 0 && !used[i - 1] && _fillers.contains(t[i - 1])) {
          used[i - 1] = true;
        }
        return match;
      }
    }
    return null;
  }

  /// Picks the amount: a currency-marked number wins, otherwise the largest
  /// number (so "2 coffees 300" → 300 and "300 for 2 coffees" → 300).
  static double? _extractAmount(List<String> t, List<bool> used) {
    int? bestIndex;
    double? bestValue;
    var bestMarked = false;

    for (var i = 0; i < t.length; i++) {
      if (used[i]) continue;
      final m = _amountRe.firstMatch(t[i]);
      if (m == null) continue;

      var value =
          double.parse(m.group(2)!.replaceAll(',', '') + (m.group(3) ?? ''));
      final suffix = m.group(4);
      if (suffix == 'k') value *= 1000;
      if (suffix != null && suffix != 'k') value *= 100000;
      if (value <= 0) continue;

      final marked = m.group(1) != null ||
          (i > 0 && _currencyWords.contains(t[i - 1])) ||
          (i + 1 < t.length && _currencyWords.contains(t[i + 1]));

      final better = bestValue == null ||
          (marked && !bestMarked) ||
          (marked == bestMarked && value > bestValue);
      if (better) {
        bestIndex = i;
        bestValue = value;
        bestMarked = marked;
      }
    }
    if (bestIndex == null) return null;
    used[bestIndex] = true;
    for (final j in [bestIndex - 1, bestIndex + 1]) {
      if (j >= 0 && j < t.length && _currencyWords.contains(t[j])) {
        used[j] = true;
      }
    }
    return bestValue;
  }

  static int? _dayNumber(String w) {
    final m = _ordinalRe.firstMatch(w);
    final n = int.tryParse(m?.group(1) ?? (_plainDayRe.hasMatch(w) ? w : ''));
    return (n != null && n >= 1 && n <= 31) ? n : null;
  }

  /// The most recent past (or today's) occurrence of [day] in a month.
  static DateTime _pastDayOfMonth(DateTime today, int day) {
    var candidate = _clampedDate(today.year, today.month, day);
    if (candidate.isAfter(today)) {
      candidate = _clampedDate(today.year, today.month - 1, day);
    }
    return candidate;
  }

  /// The most recent past (or today's) occurrence of [month]/[day].
  static DateTime _pastDate(DateTime today, int month, int day) {
    var candidate = _clampedDate(today.year, month, day);
    if (candidate.isAfter(today)) {
      candidate = _clampedDate(today.year - 1, month, day);
    }
    return candidate;
  }

  /// Builds a date, clamping the day to the month's length (31 Feb → 28/29).
  static DateTime _clampedDate(int year, int month, int day) {
    final lastDay = DateTime(year, month + 1, 0).day;
    return DateTime(year, month, day > lastDay ? lastDay : day);
  }

  static DateTime _addDays(DateTime d, int days) =>
      DateTime(d.year, d.month, d.day + days);

  static String _singular(String w) =>
      w.length > 3 && w.endsWith('s') && !w.endsWith('ss')
          ? w.substring(0, w.length - 1)
          : w;
}

import '../models/backup_schedule_models.dart';
import '../models/enums.dart';

/// Pure-Dart 5-field POSIX/Vixie cron expression parser and deterministic
/// next-execution calculator.
///
/// Format: `<minute> <hour> <dayOfMonth> <month> <dayOfWeek>`
/// - minute: `0-59`
/// - hour: `0-23`
/// - dayOfMonth: `1-31`
/// - month: `1-12` (or `JAN`..`DEC`)
/// - dayOfWeek: `0-7` (`0` and `7` both mean Sunday, `SUN`..`SAT`)
class CronExpression {
  CronExpression._({
    required this.raw,
    required this.minutes,
    required this.hours,
    required this.daysOfMonth,
    required this.months,
    required this.daysOfWeek,
    required this.domRestricted,
    required this.dowRestricted,
  });

  final String raw;
  final Set<int> minutes;
  final Set<int> hours;
  final Set<int> daysOfMonth;
  final Set<int> months;

  /// Normalized ISO weekdays (`1` = Monday .. `7` = Sunday).
  final Set<int> daysOfWeek;
  final bool domRestricted;
  final bool dowRestricted;

  static const Map<String, int> _monthAliases = <String, int>{
    'jan': 1,
    'feb': 2,
    'mar': 3,
    'apr': 4,
    'may': 5,
    'jun': 6,
    'jul': 7,
    'aug': 8,
    'sep': 9,
    'oct': 10,
    'nov': 11,
    'dec': 12,
  };

  static const Map<String, int> _dowAliases = <String, int>{
    'sun': 0,
    'mon': 1,
    'tue': 2,
    'wed': 3,
    'thu': 4,
    'fri': 5,
    'sat': 6,
  };

  /// Parses and validates a 5-field cron expression.
  factory CronExpression.parse(String expression) {
    final trimmed = expression.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Cron expression must not be empty.');
    }
    final fields = trimmed.split(RegExp(r'\s+'));
    if (fields.length != 5) {
      throw FormatException(
        'Cron expression must have exactly 5 fields, got ${fields.length}: "$expression"',
      );
    }

    final minutes = _parseField(fields[0], min: 0, max: 59);
    final hours = _parseField(fields[1], min: 0, max: 23);
    final dom = _parseField(fields[2], min: 1, max: 31);
    final months = _parseField(
      fields[3],
      min: 1,
      max: 12,
      aliases: _monthAliases,
    );
    final rawDow = _parseField(
      fields[4],
      min: 0,
      max: 7,
      aliases: _dowAliases,
    );
    // Normalize 0 and 7 both to ISO Sunday (7).
    final normalizedDow = rawDow.map((d) => d == 0 ? 7 : d).toSet();

    final domRestricted = fields[2] != '*';
    final dowRestricted = fields[4] != '*';

    if (!dowRestricted && domRestricted) {
      var hasValidMonthDay = false;
      for (final m in months) {
        final maxDaysInMonth = _maxDaysForMonth(m);
        if (dom.any((d) => d <= maxDaysInMonth)) {
          hasValidMonthDay = true;
          break;
        }
      }
      if (!hasValidMonthDay) {
        throw FormatException(
          'Cron expression matches an impossible calendar date: "$expression"',
        );
      }
    }

    return CronExpression._(
      raw: trimmed,
      minutes: Set<int>.unmodifiable(minutes),
      hours: Set<int>.unmodifiable(hours),
      daysOfMonth: Set<int>.unmodifiable(dom),
      months: Set<int>.unmodifiable(months),
      daysOfWeek: Set<int>.unmodifiable(normalizedDow),
      domRestricted: domRestricted,
      dowRestricted: dowRestricted,
    );
  }

  /// Derives a [CronExpression] from a [BackupScheduleConfig].
  factory CronExpression.fromConfig(BackupScheduleConfig config) {
    switch (config.frequency) {
      case BackupFrequency.hourly:
        return CronExpression.parse('0 * * * *');
      case BackupFrequency.daily:
        final (hh, mm) = parseTimeOfDay(config.timeOfDay);
        return CronExpression.parse('$mm $hh * * *');
      case BackupFrequency.weekly:
        final (hh, mm) = parseTimeOfDay(config.timeOfDay);
        if (config.weekday < 1 || config.weekday > 7) {
          throw FormatException(
            'Weekday must be 1..7, got ${config.weekday}.',
          );
        }
        final cronDow = config.weekday == 7 ? 0 : config.weekday;
        return CronExpression.parse('$mm $hh * * $cronDow');
      case BackupFrequency.customCron:
        return CronExpression.parse(config.cronExpression);
    }
  }

  static (int hour, int minute) parseTimeOfDay(String raw) {
    final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(raw.trim());
    if (match == null) {
      throw FormatException('Invalid HH:MM timeOfDay: "$raw"');
    }
    final hh = int.parse(match.group(1)!);
    final mm = int.parse(match.group(2)!);
    if (hh < 0 || hh > 23 || mm < 0 || mm > 59) {
      throw FormatException('Out-of-range HH:MM timeOfDay: "$raw"');
    }
    return (hh, mm);
  }

  bool matches(DateTime dt) {
    if (!minutes.contains(dt.minute)) return false;
    if (!hours.contains(dt.hour)) return false;
    if (!months.contains(dt.month)) return false;

    final domMatch = daysOfMonth.contains(dt.day);
    final dowMatch = daysOfWeek.contains(dt.weekday);
    if (domRestricted && dowRestricted) {
      return domMatch || dowMatch;
    }
    if (domRestricted) return domMatch;
    if (dowRestricted) return dowMatch;
    return true;
  }

  /// Computes the next timestamp strictly after [from] matching this schedule.
  ///
  /// Truncates sub-minute fields via [Duration] subtraction to preserve the
  /// exact instant and DST fold on fall-back repeated hours.
  DateTime nextAfter(DateTime from) {
    final base = from.subtract(
      Duration(
        seconds: from.second,
        milliseconds: from.millisecond,
        microseconds: from.microsecond,
      ),
    );
    bool matchesDay(DateTime dt) {
      final domMatch = daysOfMonth.contains(dt.day);
      final dowMatch = daysOfWeek.contains(dt.weekday);
      return (domRestricted && dowRestricted)
          ? (domMatch || dowMatch)
          : (domRestricted ? domMatch : (dowRestricted ? dowMatch : true));
    }

    // On DST spring-forward (e.g. 01:59 -> 03:00), run once at the transition
    // boundary if a scheduled hour was skipped on the same local day.
    DateTime? skippedHourBoundary(DateTime prev, DateTime next) {
      if (from.isUtc ||
          next.year != prev.year ||
          next.month != prev.month ||
          next.day != prev.day ||
          next.hour <= prev.hour + 1) {
        return null;
      }
      if (!months.contains(next.month) || !matchesDay(next)) {
        return null;
      }
      for (var h = prev.hour + 1; h < next.hour; h++) {
        if (hours.contains(h) && minutes.isNotEmpty) {
          return next.isAfter(from) ? next : null;
        }
      }
      return null;
    }

    var cursor = base.add(const Duration(minutes: 1));
    final initialSkipped = skippedHourBoundary(base, cursor);
    if (initialSkipped != null) {
      return initialSkipped;
    }
    final maxYear = from.year + 8;

    while (cursor.year <= maxYear) {
      if (!months.contains(cursor.month)) {
        final nextMonth = cursor.month == 12 ? 1 : cursor.month + 1;
        final nextYear = cursor.month == 12 ? cursor.year + 1 : cursor.year;
        final next = _makeDateTime(from.isUtc, nextYear, nextMonth, 1, 0, 0);
        cursor = next.isAfter(cursor)
            ? next
            : cursor.add(const Duration(hours: 1));
        continue;
      }

      if (!matchesDay(cursor)) {
        final next = _makeDateTime(
          from.isUtc,
          cursor.year,
          cursor.month,
          cursor.day + 1,
          0,
          0,
        );
        cursor = next.isAfter(cursor)
            ? next
            : cursor.add(const Duration(hours: 1));
        continue;
      }

      if (!hours.contains(cursor.hour)) {
        final prev = cursor;
        final next = cursor.add(Duration(minutes: 60 - cursor.minute));
        final skipped = skippedHourBoundary(prev, next);
        if (skipped != null) {
          return skipped;
        }
        cursor = next;
        continue;
      }

      if (!minutes.contains(cursor.minute)) {
        final prev = cursor;
        final next = cursor.add(const Duration(minutes: 1));
        final skipped = skippedHourBoundary(prev, next);
        if (skipped != null) {
          return skipped;
        }
        cursor = next;
        continue;
      }

      return cursor;
    }

    throw FormatException(
      'Cron expression never matches within 8 years: "$raw"',
    );
  }

  static DateTime _makeDateTime(
    bool isUtc,
    int year,
    int month,
    int day,
    int hour,
    int minute,
  ) {
    return isUtc
        ? DateTime.utc(year, month, day, hour, minute)
        : DateTime(year, month, day, hour, minute);
  }

  static int _maxDaysForMonth(int month) => switch (month) {
        2 => 29,
        4 || 6 || 9 || 11 => 30,
        _ => 31,
      };

  static Set<int> _parseField(
    String rawField, {
    required int min,
    required int max,
    Map<String, int> aliases = const <String, int>{},
  }) {
    final result = <int>{};
    for (final part in rawField.split(',')) {
      final token = part.trim();
      if (token.isEmpty) {
        throw FormatException('Empty segment in cron field "$rawField".');
      }

      final slashParts = token.split('/');
      if (slashParts.length > 2) {
        throw FormatException('Invalid step syntax in "$token".');
      }

      var step = 1;
      if (slashParts.length == 2) {
        final parsedStep = int.tryParse(slashParts[1]);
        if (parsedStep == null || parsedStep <= 0) {
          throw FormatException('Invalid cron step "${slashParts[1]}".');
        }
        step = parsedStep;
      }

      final rangeExpr = slashParts[0];
      if (rangeExpr == '*') {
        for (var v = min; v <= max; v += step) {
          result.add(v);
        }
        continue;
      }

      final dashIdx = rangeExpr.indexOf('-');
      if (dashIdx >= 0) {
        final startStr = rangeExpr.substring(0, dashIdx);
        final endStr = rangeExpr.substring(dashIdx + 1);
        final start = _parseValue(startStr, min: min, max: max, aliases: aliases);
        final end = _parseValue(endStr, min: min, max: max, aliases: aliases);
        if (start > end) {
          throw FormatException(
            'Cron range start ($start) exceeds end ($end) in "$token".',
          );
        }
        for (var v = start; v <= end; v += step) {
          result.add(v);
        }
        continue;
      }

      final single = _parseValue(rangeExpr, min: min, max: max, aliases: aliases);
      if (slashParts.length == 2) {
        for (var v = single; v <= max; v += step) {
          result.add(v);
        }
      } else {
        result.add(single);
      }
    }

    if (result.isEmpty) {
      throw FormatException('Cron field "$rawField" matched no values.');
    }
    return result;
  }

  static int _parseValue(
    String raw, {
    required int min,
    required int max,
    required Map<String, int> aliases,
  }) {
    final trimmed = raw.trim().toLowerCase();
    final aliased = aliases[trimmed];
    final val = aliased ?? int.tryParse(trimmed);
    if (val == null || val < min || val > max) {
      throw FormatException(
        'Cron value "$raw" out of bounds ($min..$max).',
      );
    }
    return val;
  }
}

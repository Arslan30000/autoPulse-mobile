import 'dart:convert';
import 'dart:math' as math;

import 'diagnostic_scorer.dart';

/// Daily scores describe consistency with a frozen MAF reference. They do not
/// estimate remaining engine life or prove that the calibration car was healthy.
const dailyHealthMinimumAssessedSeconds = 300;
const dailyHealthMinimumCoverage = .8;

typedef _Interval = (int, int);

/// Captures duration evidence once, while replaying a completed recording.
///
/// Each scored five-second window supports at most five seconds, clipped to the
/// next window and the actual first/last sample. Gaps remain in total duration
/// but cannot count as assessed time. Persistence comes from the shared scorer;
/// isolated outliers never become penalized intervals. The complete persistent
/// episode (including the observations establishing persistence) is counted.
Map<String, dynamic> buildDailyHealthEvidence(
  List<DiagnosticWindow> windows,
  Map models, {
  required DateTime startedAt,
  required DateTime endedAt,
  int signalPid = 16,
}) {
  final start = startedAt.microsecondsSinceEpoch;
  final end = endedAt.microsecondsSinceEpoch;
  final total = <_Interval>[if (end > start) (start, end)];
  final ordered = [...windows]..sort((a, b) => a.at.compareTo(b.at));
  final supported = <DiagnosticWindow>{};
  final report = scoreDiagnosticWindows(
    ordered,
    models,
    onScored: (window, pid, _) {
      if (pid == signalPid) supported.add(window);
    },
  );
  final assessed = <_Interval>[];
  for (var i = 0; i < ordered.length; i++) {
    final window = ordered[i];
    if (!supported.contains(window)) continue;
    final at = window.at.microsecondsSinceEpoch;
    final until = math.min(
      math.min(at + 5000000, end),
      i + 1 < ordered.length ? ordered[i + 1].at.microsecondsSinceEpoch : end,
    );
    final from = math.max(start, at);
    if (until > from) assessed.add((from, until));
  }
  final persistent = <_Interval>[];
  for (final event in report['events'] as List) {
    if (event['pid'] != signalPid) continue;
    final from = DateTime.parse(event['started_at'] as String)
        .microsecondsSinceEpoch;
    final last = DateTime.parse(event['ended_at'] as String)
        .microsecondsSinceEpoch;
    persistent.add((from, last + 5000000));
  }
  final mergedAssessed = _intersect(assessed, total);
  return {
    'schema': 1,
    'signal_pid': signalPid,
    'total_intervals': _serialize(total),
    'assessed_intervals': _serialize(mergedAssessed),
    'event_intervals': _serialize(_intersect(persistent, mergedAssessed)),
  };
}

/// Summarizes only post-calibration reports made against this frozen version.
///
/// The SQL caller must scope rows to one account and vehicle. The matching
/// vehicle_key is verified again here. Legacy reports cannot yield a score.
/// Intervals are unioned, so duplicate exports or overlapping recordings cannot
/// inflate time. Events are intersected with assessed intervals. Day boundaries
/// follow the device's current local timezone, including daylight-saving days.
/// Today is always present; a day without enough evidence never displays 100.
List<Map<String, dynamic>> summarizeDailyHealth(
  Iterable<Map<String, Object?>> rows,
  int frozenVersion,
  DateTime now,
) {
  final today = now.toLocal();
  final days = <String, _DayEvidence>{_dateKey(today): _DayEvidence()};
  final cutoff = now.microsecondsSinceEpoch;
  final seen = <String>{};
  for (final row in rows) {
    if (frozenVersion <= 0) break;
    Map? report;
    try {
      final raw = row['payload'];
      report = raw is String ? jsonDecode(raw) as Map? : raw as Map?;
    } on FormatException {
      continue;
    } on TypeError {
      continue;
    }
    if (report == null ||
        row['vehicle_key'] == null ||
        report['vehicle_key'] != row['vehicle_key'] ||
        report['calibration_phase'] != 'frozen' ||
        report['reference'] != false ||
        report['reference_version'] != frozenVersion) {
      continue;
    }
    final evidence = report['daily_health'];
    if (evidence is! Map ||
        evidence['schema'] != 1 ||
        !diagnosticSignals.containsKey(evidence['signal_pid'])) {
      continue;
    }
    final session = report['session'];
    final identifier = session is String && session.isNotEmpty
        ? session
        : row['id']?.toString();
    if (identifier == null || identifier.isEmpty) continue;
    final identity = '${row['vehicle_key']}:$identifier';
    if (!seen.add(identity)) continue;
    final total = _readIntervals(evidence['total_intervals'], cutoff);
    final assessed = _intersect(
      _readIntervals(evidence['assessed_intervals'], cutoff),
      total,
    );
    final events = _intersect(
      _readIntervals(evidence['event_intervals'], cutoff),
      assessed,
    );
    for (final interval in total) {
      _perLocalDay(interval, (date, part) {
        final day = days.putIfAbsent(date, _DayEvidence.new);
        day.total.add(part);
        day.sessions.add(identity);
      });
    }
    for (final interval in assessed) {
      _perLocalDay(interval, (date, part) => days[date]?.assessed.add(part));
    }
    for (final interval in events) {
      _perLocalDay(interval, (date, part) => days[date]?.events.add(part));
    }
  }
  final dates = days.keys.toList()..sort((a, b) => b.compareTo(a));
  return [
    for (final date in dates) _summarizeDay(date, days[date]!, frozenVersion),
  ];
}

Map<String, dynamic> _summarizeDay(String date, _DayEvidence day, int version) {
  final total = _seconds(day.total);
  final assessed = _seconds(day.assessed);
  final events = _seconds(_intersect(day.events, day.assessed));
  final coverage = total == 0 ? 0.0 : assessed / total;
  final ready =
      assessed >= dailyHealthMinimumAssessedSeconds &&
      coverage >= dailyHealthMinimumCoverage;
  return {
    'date': date,
    'score': ready
        ? (100 * (1 - events / assessed)).round().clamp(0, 100)
        : null,
    'assessed_seconds': assessed,
    'total_seconds': total,
    'coverage': coverage,
    'event_seconds': events,
    'drive_count': day.sessions.length,
    'status': total == 0 ? 'no_drives' : (ready ? 'ready' : 'insufficient'),
    'reference_version': version,
  };
}

class _DayEvidence {
  final total = <_Interval>[];
  final assessed = <_Interval>[];
  final events = <_Interval>[];
  final sessions = <String>{};
}

String _dateKey(DateTime local) =>
    '${local.year.toString().padLeft(4, '0')}-'
    '${local.month.toString().padLeft(2, '0')}-'
    '${local.day.toString().padLeft(2, '0')}';

void _perLocalDay(_Interval interval, void Function(String, _Interval) visit) {
  var cursor = interval.$1;
  while (cursor < interval.$2) {
    final local = DateTime.fromMicrosecondsSinceEpoch(cursor);
    final midnight = DateTime(local.year, local.month, local.day + 1);
    final end = math.min(midnight.microsecondsSinceEpoch, interval.$2);
    visit(_dateKey(local), (cursor, end));
    cursor = end;
  }
}

List<List<String>> _serialize(List<_Interval> intervals) => [
  for (final (start, end) in _union(intervals))
    [
      DateTime.fromMicrosecondsSinceEpoch(start, isUtc: true).toIso8601String(),
      DateTime.fromMicrosecondsSinceEpoch(end, isUtc: true).toIso8601String(),
    ],
];

List<_Interval> _readIntervals(Object? raw, int cutoff) {
  if (raw is! List) return [];
  final intervals = <_Interval>[];
  for (final item in raw) {
    if (item is! List ||
        item.length != 2 ||
        item[0] is! String ||
        item[1] is! String) {
      continue;
    }
    final start = DateTime.tryParse(item[0] as String)?.microsecondsSinceEpoch;
    final parsedEnd = DateTime.tryParse(item[1] as String)
        ?.microsecondsSinceEpoch;
    if (start == null || parsedEnd == null) continue;
    final end = math.min(parsedEnd, cutoff);
    if (end > start) intervals.add((start, end));
  }
  return _union(intervals);
}

List<_Interval> _union(List<_Interval> intervals) {
  final ordered = [...intervals]..sort((a, b) => a.$1.compareTo(b.$1));
  final result = <_Interval>[];
  for (final interval in ordered) {
    if (interval.$2 <= interval.$1) continue;
    if (result.isEmpty || interval.$1 > result.last.$2) {
      result.add(interval);
    } else {
      result[result.length - 1] = (
        result.last.$1,
        math.max(result.last.$2, interval.$2),
      );
    }
  }
  return result;
}

List<_Interval> _intersect(List<_Interval> left, List<_Interval> right) {
  final a = _union(left), b = _union(right);
  final result = <_Interval>[];
  var i = 0, j = 0;
  while (i < a.length && j < b.length) {
    final start = math.max(a[i].$1, b[j].$1);
    final end = math.min(a[i].$2, b[j].$2);
    if (end > start) result.add((start, end));
    if (a[i].$2 <= b[j].$2) {
      i++;
    } else {
      j++;
    }
  }
  return result;
}

double _seconds(List<_Interval> intervals) =>
    _union(intervals)
        .fold<int>(0, (sum, interval) => sum + interval.$2 - interval.$1) /
    1e6;

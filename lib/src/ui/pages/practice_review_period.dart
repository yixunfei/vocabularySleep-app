part of 'practice_review_page.dart';

enum _PracticeReviewRange {
  today(0),
  last7Days(6),
  last30Days(29),
  all(null);

  const _PracticeReviewRange(this.lookback);

  final int? lookback;
}

typedef _ReviewDates = ({DateTime first, DateTime last});

({List<PracticeSessionRecord> records, _ReviewDates? dates}) _reviewPeriod(
  List<PracticeSessionRecord> source,
  _PracticeReviewRange range,
  DateTime now,
) {
  if (range.lookback case final days?) {
    final today = DateUtils.dateOnly(now.toLocal());
    final first = DateUtils.addDaysToDate(today, -days);
    final nextDay = DateUtils.addDaysToDate(today, 1);
    return (
      records: source
          .where(
            (record) =>
                !record.practicedAt.isBefore(first) &&
                record.practicedAt.isBefore(nextDay),
          )
          .toList(growable: false),
      dates: (first: first, last: today),
    );
  }
  if (source.isEmpty) return (records: source, dates: null);
  var first = source.first.practicedAt;
  var last = first;
  for (final record in source.skip(1)) {
    final time = record.practicedAt;
    if (time.isBefore(first)) first = time;
    if (time.isAfter(last)) last = time;
  }
  return (records: source, dates: (first: first, last: last));
}

String _datedRangeLabel(AppI18n i18n, String name, _ReviewDates? dates) {
  if (dates == null) return name;
  String date(DateTime time) =>
      time.toLocal().toIso8601String().split('T').first;
  final first = date(dates.first);
  final last = date(dates.last);
  return i18n.t(
    'ai.plan.history_dated_scope',
    params: {
      'range': name,
      'dates': first == last
          ? first
          : i18n.t(
              'ai.plan.history_date_span',
              params: {'start': first, 'end': last},
            ),
    },
  );
}

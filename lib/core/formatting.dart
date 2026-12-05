/// Display formatting shared across screens. Locale-neutral on purpose:
/// Velvet bundles no locale data.
library;

const List<String> _months = <String>[
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// mm:ss under an hour, h:mm:ss above.
String formatClock(Duration d) {
  final Duration safe = d.isNegative ? Duration.zero : d;
  final int h = safe.inHours;
  final String m = (safe.inMinutes % 60).toString().padLeft(2, '0');
  final String s = (safe.inSeconds % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

/// "12 min", "1 h 5 min", "45 s".
String formatDurationShort(Duration d) {
  if (d.inMinutes < 1) return '${d.inSeconds} s';
  final int h = d.inHours;
  final int m = d.inMinutes % 60;
  if (h == 0) return '$m min';
  return m == 0 ? '$h h' : '$h h $m min';
}

/// "Jan 26, 2025 · 15:00".
String formatDateTime(DateTime t) {
  final String hh = t.hour.toString().padLeft(2, '0');
  final String mm = t.minute.toString().padLeft(2, '0');
  return '${_months[t.month - 1]} ${t.day}, ${t.year} · $hh:$mm';
}

/// "2025-01-26" for file names.
String formatIsoDate(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-'
    '${t.month.toString().padLeft(2, '0')}-'
    '${t.day.toString().padLeft(2, '0')}';

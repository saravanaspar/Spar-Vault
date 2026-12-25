/// Small, dependency-free text helpers shared by every screen.
library;

String plural(int count, String one, [String? many]) =>
    '$count ${count == 1 ? one : many ?? '${one}s'}';

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String formatDate(DateTime value) {
  final date = value.toLocal();
  return '${date.day} ${_months[date.month - 1]} ${date.year}';
}

String formatTime(DateTime value) {
  final date = value.toLocal();
  String two(int part) => part.toString().padLeft(2, '0');
  return '${two(date.hour)}:${two(date.minute)}';
}

String formatDateTime(DateTime value) =>
    '${formatDate(value)}, ${formatTime(value)}';

String timeAgo(DateTime value, DateTime now) {
  final days = now.difference(value).inDays;
  if (days <= 0) return 'today';
  if (days == 1) return 'yesterday';
  if (days <= 30) return '$days days ago';
  return 'on ${formatDate(value)}';
}

String formatBytes(int bytes) {
  if (bytes < 1024) return plural(bytes, 'byte');
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

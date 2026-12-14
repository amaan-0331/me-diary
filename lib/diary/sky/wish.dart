import '../store.dart';

/// The setting that holds the last day a wish (a meteor) was shown.
const wishKey = 'lastWish';

String _day(DateTime d) => '${d.year}-${d.month}-${d.day}';

/// Whether a meteor has been earned today: you wrote today, you wrote on at
/// least five of the last seven days, and none has crossed your sky today.
/// Rare on purpose; [now] is passed in for tests.
bool wishEarned(DiaryStore store, DateTime now) {
  final today = _day(now);
  if (store.settings[wishKey] == today) return false;
  final from = DateTime(now.year, now.month, now.day).subtract(const Duration(days: 6));
  final days = <String>{
    for (final e in store.entries)
      if (!e.written.toLocal().isBefore(from) && !e.written.toLocal().isAfter(now)) _day(e.written.toLocal()),
  };
  return days.contains(today) && days.length >= 5;
}

/// Marks today's wish as seen.
void wishSeen(DiaryStore store, DateTime now) => store.note(wishKey, _day(now));

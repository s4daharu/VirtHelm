import '../core/models.dart';
import '../core/offline_inventory.dart';

const homeWorkloadPreviewLimit = 3;

typedef HomeWorkloadPreview<T> = ({
  int count,
  int running,
  int stopped,
  List<T> rows,
});

HomeWorkloadPreview<Guest> summarizeHomeGuests(
  Iterable<Guest> guests, {
  required bool Function(Guest) isFavorite,
}) => _summarize(
  guests,
  isTemplate: (guest) => guest.isTemplate,
  isRunning: (guest) => guest.isRunning,
  isStopped: (guest) => guest.isStopped,
  isFavorite: isFavorite,
);

HomeWorkloadPreview<OfflineInventoryGuest> summarizeCachedHomeGuests(
  Iterable<OfflineInventoryGuest> guests,
) => _summarize(
  guests,
  isTemplate: (guest) => guest.isTemplate,
  isRunning: (guest) => guest.isRunning,
  isStopped: (guest) => guest.isStopped,
);

HomeWorkloadPreview<T> _summarize<T>(
  Iterable<T> guests, {
  required bool Function(T) isTemplate,
  required bool Function(T) isRunning,
  required bool Function(T) isStopped,
  bool Function(T)? isFavorite,
}) {
  final favorites = <T>[];
  final others = <T>[];
  var count = 0;
  var running = 0;
  var stopped = 0;
  for (final guest in guests) {
    if (isTemplate(guest)) continue;
    count++;
    if (isRunning(guest)) running++;
    if (isStopped(guest)) stopped++;
    if (favorites.length == homeWorkloadPreviewLimit) continue;
    final candidates = isFavorite?.call(guest) == true ? favorites : others;
    if (candidates.length < homeWorkloadPreviewLimit) candidates.add(guest);
  }
  return (
    count: count,
    running: running,
    stopped: stopped,
    rows: [
      ...favorites,
      ...others.take(homeWorkloadPreviewLimit - favorites.length),
    ],
  );
}

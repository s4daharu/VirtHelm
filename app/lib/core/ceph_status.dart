enum CephHealth { ok, warning, error, notReported }

final class CephStatusObservation {
  const CephStatusObservation._({
    required this.health,
    this.totalBytes,
    this.usedBytes,
    this.degradedObjects,
    this.misplacedObjects,
    this.unfoundObjects,
  });

  final CephHealth health;
  final int? totalBytes;
  final int? usedBytes;
  final int? degradedObjects;
  final int? misplacedObjects;
  final int? unfoundObjects;

  bool get hasCapacity => totalBytes != null && usedBytes != null;
  bool get hasData =>
      health != CephHealth.notReported ||
      hasCapacity ||
      degradedObjects != null ||
      misplacedObjects != null ||
      unfoundObjects != null;

  static int? _nonnegativeInt(Object? value) =>
      value is int && value >= 0 ? value : null;

  factory CephStatusObservation.fromMap(Map<Object?, Object?> result) {
    final health = result['health'];
    final pg = result['pgmap'];
    final metrics = pg is Map ? pg : const <Object?, Object?>{};
    final total = _nonnegativeInt(metrics['bytes_total']);
    final used = _nonnegativeInt(metrics['bytes_used']);
    final valid = total != null && total > 0 && used != null && used <= total;
    return CephStatusObservation._(
      health: switch (health is Map ? health['status'] : null) {
        'HEALTH_OK' => CephHealth.ok,
        'HEALTH_WARN' => CephHealth.warning,
        'HEALTH_ERR' => CephHealth.error,
        _ => CephHealth.notReported,
      },
      totalBytes: valid ? total : null,
      usedBytes: valid ? used : null,
      degradedObjects: _nonnegativeInt(metrics['degraded_objects']),
      misplacedObjects: _nonnegativeInt(metrics['misplaced_objects']),
      unfoundObjects: _nonnegativeInt(metrics['unfound_objects']),
    );
  }
}

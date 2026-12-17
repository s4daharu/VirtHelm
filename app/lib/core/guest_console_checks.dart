import 'models.dart';

final _version = RegExp(r'^(?:8\.4|9\.2)(?:\.\d+)?(?:-\d+)?$');
final _node = RegExp(r'^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?$');

/// Common offline checks. Each console must narrow the guest kind further.
bool isReviewedConsoleGuest(Guest guest, String version) =>
    version.length <= 40 &&
    _version.hasMatch(version) &&
    (guest.kind == 'qemu' || guest.kind == 'lxc') &&
    guest.isRunning &&
    !guest.isTemplate &&
    guest.vmid >= 100 &&
    guest.vmid <= 999999999 &&
    _node.hasMatch(guest.node) &&
    guest.node != 'Unknown' &&
    guest.node.toLowerCase() != 'localhost';

/// A clean exact-path hint only. The server must enforce effective permission.
/// Null means incomplete evidence; false means a clean map lacks VM.Console.
bool? consolePermission(Guest guest, Map<String, dynamic>? permissions) {
  if (permissions == null) return null;
  final path = permissions['/vms/${guest.vmid}'];
  if (path is! Map || path.length > 128) return null;
  final acl = GuestPermissionSnapshot.fromApi(permissions, vmid: guest.vmid);
  if (!acl.exactPathReported || acl.truncated || acl.malformedPrivileges != 0) {
    return null;
  }
  return acl.has('VM.Console');
}

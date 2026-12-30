part of '../../app.dart';

extension _DevicesPage on _HomeState {
  Widget _devices() {
    final remote =
        widget.cloud?.devices.where((d) => d['id'] != c.deviceId).toList() ??
        [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading(
          'Devices',
          subtitle: 'Confirmed usage only. Disconnected devices may have unsynced activity.',
        ),
        _Section(
          child: Column(
            children: [
              ListTile(
                leading: Icon(
                  c.tracker.isAndroid
                      ? Icons.phone_android_outlined
                      : Icons.desktop_windows_outlined,
                  size: 23,
                ),
                title: const Text('This device'),
                subtitle: Text(
                  c.tracker.isWindows
                      ? 'Windows'
                      : c.tracker.isAndroid
                      ? 'Android'
                      : 'Native tracking unavailable',
                ),
                trailing: Text(
                  durationLabel(c.deviceUsage(c.deviceId)),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
              for (final device in remote) ...[
                const Divider(indent: 18, endIndent: 18),
                ListTile(
                  leading: const Icon(Icons.devices_outlined, size: 23),
                  title: Text(device['label'] as String),
                  subtitle: Text(
                    'Last contacted: ${_contactTime(device['last_seen_at'] as String?)}\nMay have unsynced activity.',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        durationLabel(c.deviceUsage(device['id'] as String)),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      PopupMenuButton<String>(
                        key: ValueKey('device-menu-${device['id']}'),
                        tooltip: 'Device options',
                        enabled: !_busy,
                        onSelected: (_) => _revokeDevice(device),
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'remove',
                            child: Text('Remove from account'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        if (remote.isEmpty)
          _empty(
            'No other devices connected',
            'Sign in and sync usage on your other device to see it here.',
          ),
      ],
    );
  }

  Future<void> _revokeDevice(Map<String, dynamic> device) async {
    final cloud = widget.cloud;
    if (cloud == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${device['label']}?'),
        content: const Text(
          "It is signed out and stops syncing. Its recorded usage stays and still counts toward today's limits. Sign in on it again to add it back.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(() async {
      try {
        await cloud.revokeDevice(device['id'] as String);
      } catch (error) {
        throw cloudProblem(error);
      }
    });
  }

  String _contactTime(String? value) {
    final instant = value == null ? null : DateTime.tryParse(value);
    if (instant == null) return 'Unknown';
    final local = tz.TZDateTime.from(instant, c.location);
    return '${local.day} ${_HomeState._months[local.month - 1]} at ${_time(instant)}';
  }
}

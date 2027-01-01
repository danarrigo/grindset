part of '../../app.dart';

extension _DevicesPage on _HomeState {
  Widget _devices() {
    final remote =
        widget.cloud?.devices.where((d) => d['id'] != c.deviceId).toList() ??
        [];
    final platform = c.tracker.isWindows
        ? 'Windows'
        : c.tracker.isAndroid
        ? 'Android'
        : 'Native tracking unavailable';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading(
          'Devices',
          subtitle:
              'Confirmed usage only. Disconnected devices may have unsynced activity.',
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
                title: Text(c.deviceName ?? 'This device'),
                subtitle: Text(
                  c.deviceName == null ? platform : 'This device · $platform',
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      durationLabel(c.deviceUsage(c.deviceId)),
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    PopupMenuButton<String>(
                      key: const ValueKey('device-menu-self'),
                      tooltip: 'Device options',
                      enabled: !_busy,
                      onSelected: (_) => _renameDevice(
                        id: c.deviceId,
                        current: c.deviceName ?? '',
                        self: true,
                      ),
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'rename', child: Text('Rename')),
                      ],
                    ),
                  ],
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
                        onSelected: (value) {
                          if (value == 'rename') {
                            _renameDevice(
                              id: device['id'] as String,
                              current: device['label'] as String,
                              self: false,
                            );
                          } else {
                            _revokeDevice(device);
                          }
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'rename', child: Text('Rename')),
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

  Future<void> _renameDevice({
    required String id,
    required String current,
    required bool self,
  }) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDeviceDialog(initial: current),
    );
    if (name == null || !mounted) return;
    if (self) {
      await _run(() async {
        await c.setDeviceName(name);
        final cloud = widget.cloud;
        if (cloud != null && cloud.signedIn) {
          try {
            await cloud.renameDevice(id, name);
            if ((await c.store.setting('device_name'))?.trim() == name) {
              await c.store.saveSetting('device_name_pending', 'false');
            }
          } catch (_) {
            // Kept pending locally and retried on the next sync.
          }
        }
      });
      return;
    }
    final cloud = widget.cloud;
    if (cloud == null) return;
    await _run(() async {
      try {
        await cloud.renameDevice(id, name);
      } catch (error) {
        throw cloudProblem(error);
      }
    });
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
      c.requireEarnedUnlocked('remove a device');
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

class _RenameDeviceDialog extends StatefulWidget {
  const _RenameDeviceDialog({required this.initial});
  final String initial;

  @override
  State<_RenameDeviceDialog> createState() => _RenameDeviceDialogState();
}

class _RenameDeviceDialogState extends State<_RenameDeviceDialog> {
  late final _controller = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmed = _controller.text.trim();
    if (trimmed.isEmpty) {
      setState(() => _error = 'Enter a device name.');
      return;
    }
    Navigator.pop(context, trimmed);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Rename device'),
    content: TextField(
      key: const ValueKey('device-name-field'),
      controller: _controller,
      autofocus: true,
      maxLength: 120,
      textInputAction: TextInputAction.done,
      decoration: InputDecoration(
        labelText: 'Device name',
        hintText: 'e.g. Work laptop',
        errorText: _error,
      ),
      onChanged: (_) {
        if (_error != null) setState(() => _error = null);
      },
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('device-name-save'),
        onPressed: _submit,
        child: const Text('Save'),
      ),
    ],
  );
}

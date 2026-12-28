/// Keeps the shortcuts of its actions for someone who had this plugin as
/// `denial_workspaces`, its package name before Licorice Plugins.
library;

import 'dart:async';

import 'package:denial_flutter_sdk/models.dart';
import 'package:denial_flutter_sdk/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _old = 'denial_workspaces.';
const _new = 'licorice_workspaces.';

String _renamed(String id) => _new + id.substring(_old.length);

/// Works from the moment it is made until [close]. Every screen may have one:
/// a second one finds nothing left to do.
class OldNames {
  OldNames(this._container) {
    _subscriptions.add(
      _container.listen(
        shortcutConfigurationProvider,
        (_, _) => scheduleMicrotask(_moveNext),
      ),
    );
    scheduleMicrotask(_moveNext);
  }

  final ProviderContainer _container;
  final _subscriptions = <ProviderSubscription<Object?>>[];
  bool _closed = false;
  final _tries = <String, int>{};

  void close() {
    _closed = true;
    for (final subscription in _subscriptions) {
      subscription.close();
    }
  }

  /// Points one key at the new action. The answer changes the list, which
  /// calls this again for the next one.
  Future<void> _moveNext() async {
    if (_closed) return;
    final state = _container.read(shortcutConfigurationProvider);
    final configuration = state.configuration;
    if (configuration == null || state.busy) return;
    final listed = {
      for (final action in configuration.pluginActions) action.id,
    };
    for (final DenialShortcutBinding(:shortcut, :target)
        in configuration.shortcuts) {
      if (target is! DenialShortcutPluginActionTarget) continue;
      if (!target.id.startsWith(_old)) continue;
      final id = _renamed(target.id);
      // While the old plugin still runs, the key is its own.
      if (listed.contains(target.id) || !listed.contains(id)) continue;
      final tries = _tries[shortcut] ?? 0;
      if (tries == 3) continue;
      _tries[shortcut] = tries + 1;
      await _container
          .read(shortcutConfigurationProvider.notifier)
          .updateShortcut(
            existingShortcut: shortcut,
            shortcut: DenialShortcutBinding(
              shortcut: shortcut,
              target: DenialShortcutPluginActionTarget(id),
            ),
          );
      return;
    }
  }
}

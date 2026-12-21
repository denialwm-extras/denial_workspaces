import 'dart:async';

import 'package:denial_flutter_sdk/models.dart';
import 'package:denial_flutter_sdk/settings.dart';
import 'package:denial_flutter_sdk/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// One shortcut the plugin's Settings page edits as text.
typedef ShortcutField = ({String actionId, String optionId, String label});

/// Keeps the text options on the plugin's Settings page and the native
/// shortcut bindings of its actions in step, through the installed SDK's
/// `shortcutConfigurationProvider` and `shellSettingsProvider`.
///
/// - At start, and whenever the native list changes on its own, the native
///   list wins: the option shows the action's binding (or stays empty).
/// - A changed option is a request: it is validated natively first; an
///   invalid or conflicting shortcut is refused, nothing is written, and the
///   option goes back to the binding that is in force.
/// - The plugin manages one binding per action: the one the option shows.
///   Other bindings of the same action are never touched or duplicated.
/// - An empty option removes only that managed binding.
class ShortcutSync {
  ShortcutSync({required this.fields, this.onNotice});

  final List<ShortcutField> fields;

  /// Tells the user about a refusal or a failure (`refused` true) or a change.
  final void Function(String message, {required bool refused})? onNotice;

  ProviderContainer? _container;
  final _subscriptions = <ProviderSubscription<Object?>>[];
  final _managed = <String, String>{};
  final _owners = <Object>{};
  bool _again = false;
  Future<void>? _pass;

  /// Shortcut each action shows now ('' for none).
  Map<String, String> get managed => Map.unmodifiable(_managed);

  /// Every mounted instance attaches; the first one's container is used and
  /// the sync stops when the last one leaves.
  void attach(Object owner, ProviderContainer container) {
    _owners.add(owner);
    if (_container != null) return;
    _container = container;
    void changed(Object? _, Object? _) => schedule();
    _subscriptions.addAll([
      container.listen(
        shortcutConfigurationProvider.select(
          (s) => (s.configuration?.revision, s.configuration?.actionGeneration),
        ),
        changed,
      ),
      container.listen(
        shellSettingsProvider.select(
          (s) =>
              [for (final f in fields) s.plugins.values[f.optionId]]
                  .join('\u0000'),
        ),
        changed,
      ),
      container.listen(
        shellSettingsSyncStatusProvider.select((s) => s.phase),
        changed,
      ),
    ]);
    schedule();
  }

  void detach(Object owner) {
    _owners.remove(owner);
    if (_owners.isNotEmpty) return;
    for (final subscription in _subscriptions) {
      subscription.close();
    }
    _subscriptions.clear();
    _container = null;
    _managed.clear();
  }

  /// Runs one reconciliation, or one more after the running one.
  Future<void> schedule() {
    if (_pass case final running?) {
      _again = true;
      return running;
    }
    return _pass = () async {
      // Never decide or write inside a build or a provider notification.
      await Future<void>.value();
      try {
        do {
          _again = false;
          await _reconcile();
        } while (_again);
      } finally {
        _pass = null;
      }
    }();
  }

  ShortcutConfigurationController _shortcuts(ProviderContainer c) =>
      c.read(shortcutConfigurationProvider.notifier);

  DenialShortcutConfiguration? _configuration(ProviderContainer c) =>
      c.read(shortcutConfigurationProvider).configuration;

  List<String> _bound(ProviderContainer c, String actionId) => [
    for (final binding
        in _configuration(c)?.shortcuts ?? const <DenialShortcutBinding>[])
      if (binding.target case DenialShortcutPluginActionTarget(:final id)
          when id == actionId)
        binding.shortcut,
  ];

  Future<void> _reconcile() async {
    final c = _container;
    if (c == null ||
        c.read(shellSettingsSyncStatusProvider).phase !=
            ShellSettingsSyncPhase.ready) {
      return;
    }
    if (_configuration(c) == null) {
      await _shortcuts(c).refresh();
      if (_configuration(c) == null) return;
    }
    var refreshed = false;
    for (final field in fields) {
      if (!identical(c, _container)) return;
      final managed = _managed[field.actionId];
      final bound = _bound(c, field.actionId);
      if (managed == null) {
        // First sight: what is in force wins.
        _show(field, bound.firstOrNull ?? '');
        continue;
      }
      final value = c
          .read(shellSettingsProvider)
          .plugins
          .values[field.optionId];
      final desired = (value is String ? value : '').trim();
      if (desired == managed) {
        // The native list changed elsewhere (e.g. Settings → Shortcuts), or
        // only spaces were typed around the shortcut in force.
        final drifted = managed.isEmpty
            ? bound.isNotEmpty
            : !bound.contains(managed);
        _show(field, drifted ? bound.firstOrNull ?? '' : managed);
        continue;
      }
      // The user edited the option: decide on the newest native list.
      if (!refreshed) {
        await _shortcuts(c).refresh();
        refreshed = true;
        if (!identical(c, _container)) return;
      }
      await _apply(c, field, desired);
    }
  }

  Future<void> _apply(
    ProviderContainer c,
    ShortcutField field,
    String desired,
  ) async {
    final shortcuts = _shortcuts(c);
    final bound = _bound(c, field.actionId);
    final managed = _managed[field.actionId] ?? '';
    // If the shown binding changed elsewhere since, the one the option would
    // show now (the action's first binding) is the managed one.
    final existing = bound.contains(managed) ? managed : bound.firstOrNull;
    void refuse(String reason, {bool withError = true}) {
      final error = withError
          ? c.read(shortcutConfigurationProvider).error
          : null;
      _show(field, existing ?? '');
      onNotice?.call(
        '${field.label}: $reason${error == null ? '' : ': $error'}. '
        'Nothing was changed.',
        refused: true,
      );
    }

    if (desired.isEmpty) {
      if (existing == null) return _show(field, '');
      if (!await shortcuts.removeShortcut(existing)) {
        return refuse('could not remove $existing');
      }
      // Other bindings of the action were never the plugin's to remove;
      // the option tells the truth and shows the next one still in force.
      final left = _bound(c, field.actionId);
      _show(field, left.firstOrNull ?? '');
      onNotice?.call(
        '${field.label}: shortcut $existing removed.'
        '${left.isEmpty ? '' : ' Still bound in Settings → Shortcuts: '
                  '${left.join(', ')}.'}',
        refused: false,
      );
      return;
    }
    // Already bound to this action: no duplicate.
    if (bound.contains(desired)) return _show(field, desired);
    final target = DenialShortcutPluginActionTarget(field.actionId);
    final DenialShortcutValidation validation;
    try {
      validation = await shortcuts.validateShortcut(
        shortcut: DenialShortcutBinding(shortcut: desired, target: target),
        existingShortcut: existing,
      );
    } on Object catch (error) {
      return refuse('could not check "$desired" ($error)');
    }
    switch (validation.kind) {
      case DenialShortcutValidationKind.invalid:
        refuse(
          '"$desired" is not a valid shortcut'
          '${validation.error == null ? '' : ' (${validation.error})'}',
          withError: false,
        );
      case DenialShortcutValidationKind.conflict:
        final conflict = validation.conflict;
        if (conflict?.target case DenialShortcutPluginActionTarget(:final id)
            when id == field.actionId) {
          return _show(field, conflict!.shortcut); // Same action: adopt it.
        }
        refuse(
          '"${validation.canonical ?? desired}" is already used by '
          '${_describe(c, conflict)}',
          withError: false,
        );
      case DenialShortcutValidationKind.valid:
        final canonical = validation.canonical ?? desired;
        if (_bound(c, field.actionId).contains(canonical)) {
          return _show(field, canonical);
        }
        final binding = DenialShortcutBinding(
          shortcut: canonical,
          target: target,
        );
        final saved = existing == null
            ? await shortcuts.addShortcut(binding)
            : await shortcuts.updateShortcut(
                existingShortcut: existing,
                shortcut: binding,
              );
        if (!saved) return refuse('could not save "$canonical"');
        _show(field, canonical);
        onNotice?.call(
          '${field.label}: shortcut set to $canonical.',
          refused: false,
        );
    }
  }

  String _describe(ProviderContainer c, DenialShortcutBinding? conflict) =>
      switch (conflict?.target) {
        // A validation's conflict carries no descriptor: look the label up.
        DenialShortcutPluginActionTarget(:final id, :final descriptor) =>
          descriptor?.label ??
              _configuration(c)?.pluginActions
                  .where((action) => action.id == id)
                  .firstOrNull
                  ?.label ??
              id,
        DenialShortcutActionTarget(:final action) => action.name,
        DenialShortcutSpawnTarget(:final command) => command.join(' '),
        DenialShortcutSpawnShTarget(:final command) => command,
        null => 'another shortcut',
      };

  /// Records [shortcut] as managed and shows it in the option.
  void _show(ShortcutField field, String shortcut) {
    _managed[field.actionId] = shortcut;
    final c = _container;
    if (c == null) return;
    final current = c
        .read(shellSettingsProvider)
        .plugins
        .values[field.optionId];
    // Never create an option just to say "none".
    if (current == shortcut || (current == null && shortcut.isEmpty)) return;
    c
        .read(shellSettingsProvider.notifier)
        .setPluginOption(field.optionId, shortcut);
  }
}

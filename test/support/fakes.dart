import 'dart:async';

import 'package:denial_flutter_sdk/models.dart';
import 'package:denial_flutter_sdk/platform.dart';
import 'package:denial_flutter_sdk/services.dart';
import 'package:denial_flutter_sdk/settings.dart';
import 'package:denial_flutter_sdk/state.dart' show denialBridgeProvider;
import 'package:denial_flutter_sdk/surfaces.dart';
import 'package:licorice_workspaces/licorice_workspaces.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:flutter_test/flutter_test.dart' show addTearDown;

/// Controller-level fake: every call is recorded; confirmation is held by
/// the test so a pending operation is real, not a flag set by hand.
class FakeHost extends ChangeNotifier implements WorkspaceHost {
  FakeHost({int count = 4, this.enabled = true})
    : live = count,
      requested = count;
  int live;
  int requested;
  bool enabled;
  Map<int, Set<int>> occupied = {1: {}};
  final requests = <int>[];
  Completer<bool>? pending;

  @override
  WorkspaceReading read() => WorkspaceReading(
    enabled: enabled,
    requestedCount: requested,
    liveCount: live,
    occupiedByMonitor: occupied,
    activeByMonitor: {for (final m in occupied.keys) m: 1},
  );
  @override
  void requestCount(int count) {
    requests.add(count);
    requested = count;
    notifyListeners();
  }

  @override
  Future<bool> awaitLiveCount(int count, Duration timeout) {
    pending = Completer<bool>();
    return pending!.future;
  }

  void confirm() {
    live = requested;
    notifyListeners();
    pending!.complete(true);
  }

  @override
  void switchTo({required int monitorId, required int workspace}) {}
  @override
  Widget observe(WidgetBuilder builder) => ListenableBuilder(
    listenable: this,
    builder: (context, _) => builder(context),
  );
}

/// Live compositor projection the fake services expose per monitor.
class LiveWorkspaces extends Notifier<Map<int, WorkspaceStatus>> {
  @override
  Map<int, WorkspaceStatus> build() => {
    1: WorkspaceStatus(count: 4, active: 1, occupied: {1}),
    2: WorkspaceStatus(count: 4, active: 2, occupied: {2}),
  };
  void set(Map<int, WorkspaceStatus> next) => state = next;
  void setCount(int count) => state = {
    for (final e in state.entries)
      e.key: WorkspaceStatus(
        count: count,
        active: e.value.active,
        occupied: e.value.occupied,
      ),
  };
}

final liveWorkspacesProvider =
    NotifierProvider<LiveWorkspaces, Map<int, WorkspaceStatus>>(
      LiveWorkspaces.new,
    );
final _enabledProvider = Provider<bool>((_) => true);

class FakeServices implements ShellServices {
  final switches = <(int, int)>[];
  @override
  ProviderListenable<WorkspaceStatus> workspace(int monitorId) =>
      liveWorkspacesProvider.select((map) => map[monitorId]!);
  @override
  ProviderListenable<bool> get workspacesEnabled => _enabledProvider;
  @override
  void switchWorkspace({required int monitorId, required int workspaceId}) =>
      switches.add((monitorId, workspaceId));
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected host service: ${invocation.memberName}');
}

/// In-memory store under the real ShellSettingsController.
class MemoryStore implements SettingsStore {
  MemoryStore(this.settings);
  ShellSettings settings;
  final writes = <ShellSettings>[];
  @override
  Future<ShellSettings?> read() async => settings;
  @override
  Future<void> write(ShellSettings next) async {
    writes.add(next);
    settings = next;
  }
}

ShellSurfaceEnvironment environment(
  int monitor, {
  Rect rect = const Rect.fromLTWH(0, 0, 1280, 800),
  bool main = false,
  bool locked = false,
  bool overview = false,
  bool inputOnly = false,
  double scale = 1,
}) => ShellSurfaceEnvironment(
  output: DisplayOutput(
    monitorId: monitor,
    name: 'out$monitor',
    logicalRect: rect,
    pixelSize: rect.size * scale,
    scale: scale,
    refreshRate: 60,
    inputOnly: inputOnly,
  ),
  workArea: rect,
  isMainOutput: main,
  workspaceId: 1,
  fullscreen: false,
  overview: overview,
  desktopVisible: false,
  wallpaperSelectorVisible: false,
  locked: locked,
  settings: const ShellSettings(),
  defaultOutputSelected: true,
);

/// Real settings and shortcut controllers over in-memory fakes; disposed
/// with the test.
ProviderContainer shellContainer(SettingsStore store, DenialBridge bridge) {
  final container = ProviderContainer(
    overrides: [
      settingsStoreProvider.overrideWithValue(store),
      denialBridgeProvider.overrideWithValue(bridge),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

/// MemoryStore whose first read waits for the test: settings still loading.
class GatedStore extends MemoryStore {
  GatedStore(super.settings);
  final gate = Completer<void>();
  @override
  Future<ShellSettings?> read() async {
    await gate.future;
    return settings;
  }
}

/// In-memory deniald shortcut list behind the real
/// ShortcutConfigurationController. Only the shortcut calls exist; anything
/// else fails the test. Canonicalizes like "super+w" → "Super+W", refuses
/// stale revisions and conflicting writes, and records every write.
class FakeBridge implements DenialBridge {
  FakeBridge({List<DenialShortcutBinding> shortcuts = const []})
    : shortcuts = [...shortcuts];

  static final descriptors = [
    for (final f in shortcutFields)
      PluginActionDescriptor(
        id: f.actionId,
        label: f.label,
        description: '',
        provider: 'Workspaces',
      ),
  ];
  static const _modifiers = {'Super', 'Ctrl', 'Alt', 'Shift'};

  List<DenialShortcutBinding> shortcuts;

  /// Whether Denial lists the actions of the plugin yet.
  bool listed = true;
  int revision = 1;
  final writes = <String>[];
  final validations = <String>[];
  final _updates = StreamController<DenialShortcutConfiguration>.broadcast();

  DenialShortcutConfiguration get configuration => DenialShortcutConfiguration(
    revision: revision,
    shortcuts: shortcuts,
    supportedActions: const [],
    supportedInputs: const [],
    pluginActions: listed ? descriptors : const [],
  );

  /// Another client (e.g. Settings → Shortcuts) changed the list.
  void external(List<DenialShortcutBinding> next, {bool push = true}) {
    shortcuts = [...next];
    revision += 1;
    if (push) _updates.add(configuration);
  }

  static String? canonical(String raw) {
    final parts = raw.split('+').map((p) => p.trim()).toList();
    if (parts.any((p) => p.isEmpty)) return null;
    final out = [
      for (final p in parts)
        p.length == 1
            ? p.toUpperCase()
            : p[0].toUpperCase() + p.substring(1).toLowerCase(),
    ];
    final key = out.last;
    if (_modifiers.contains(key)) return null;
    if (key.length != 1 && !RegExp(r'^F\d{1,2}$').hasMatch(key)) return null;
    if (out.take(out.length - 1).any((m) => !_modifiers.contains(m))) {
      return null;
    }
    return out.join('+');
  }

  DenialShortcutBinding? _conflict(String shortcut, String? existing) =>
      shortcuts
          .where((b) => b.shortcut == shortcut && b.shortcut != existing)
          .firstOrNull;

  @override
  Stream<DenialShortcutConfiguration> get shortcutConfigurations =>
      _updates.stream;
  @override
  Future<DenialShortcutConfiguration> readShortcutConfiguration() async =>
      configuration;
  @override
  Future<DenialShortcutValidation> validateShortcut({
    required DenialShortcutBinding shortcut,
    String? existingShortcut,
  }) async {
    validations.add(shortcut.shortcut);
    final value = canonical(shortcut.shortcut);
    if (value == null) {
      return DenialShortcutValidation(
        revision: revision,
        kind: DenialShortcutValidationKind.invalid,
        error: 'unknown key',
      );
    }
    final conflict = _conflict(value, existingShortcut);
    return DenialShortcutValidation(
      revision: revision,
      kind: conflict == null
          ? DenialShortcutValidationKind.valid
          : DenialShortcutValidationKind.conflict,
      canonical: value,
      conflict: conflict,
    );
  }

  void _check(int expected, String shortcut, String? existing) {
    if (expected != revision) throw StateError('stale revision');
    if (canonical(shortcut) != shortcut) throw ArgumentError('not canonical');
    if (_conflict(shortcut, existing) != null) throw ArgumentError('conflict');
  }

  @override
  Future<DenialShortcutConfiguration> addShortcut({
    required int expectedRevision,
    required DenialShortcutBinding shortcut,
  }) async {
    _check(expectedRevision, shortcut.shortcut, null);
    writes.add('add ${shortcut.shortcut}');
    shortcuts = [...shortcuts, shortcut];
    revision += 1;
    return configuration;
  }

  @override
  Future<DenialShortcutConfiguration> updateShortcut({
    required int expectedRevision,
    required String existingShortcut,
    required DenialShortcutBinding shortcut,
  }) async {
    _check(expectedRevision, shortcut.shortcut, existingShortcut);
    if (!shortcuts.any((b) => b.shortcut == existingShortcut)) {
      throw ArgumentError('missing $existingShortcut');
    }
    writes.add('update $existingShortcut -> ${shortcut.shortcut}');
    shortcuts = [
      for (final b in shortcuts) b.shortcut == existingShortcut ? shortcut : b,
    ];
    revision += 1;
    return configuration;
  }

  @override
  Future<DenialShortcutConfiguration> removeShortcut({
    required int expectedRevision,
    required String shortcut,
  }) async {
    if (expectedRevision != revision) throw StateError('stale revision');
    writes.add('remove $shortcut');
    shortcuts = [
      for (final b in shortcuts)
        if (b.shortcut != shortcut) b,
    ];
    revision += 1;
    return configuration;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected bridge call: ${invocation.memberName}');
}

DenialShortcutBinding pluginBinding(String shortcut, String actionId) =>
    DenialShortcutBinding(
      shortcut: shortcut,
      target: DenialShortcutPluginActionTarget(actionId),
    );

DenialShortcutBinding spawnBinding(String shortcut, String command) =>
    DenialShortcutBinding(
      shortcut: shortcut,
      target: DenialShortcutSpawnShTarget(command),
    );

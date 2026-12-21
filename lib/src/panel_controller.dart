import 'package:flutter/widgets.dart';

/// Installed-SDK limits (denial_flutter_sdk settings.dart exports).
typedef WorkspaceLimits = ({int minimum, int maximum});

/// Facts read from public host APIs at one moment.
@immutable
final class WorkspaceReading {
  const WorkspaceReading({
    required this.enabled,
    required this.requestedCount,
    required this.liveCount,
    required this.occupiedByMonitor,
    required this.activeByMonitor,
  });

  /// Workspaces are switched on in Settings and by the host.
  final bool enabled;

  /// Count currently held by the settings controller (what was last asked).
  final int requestedCount;

  /// Count the compositor reports on every known monitor, or null when the
  /// monitors disagree or none is known.
  final int? liveCount;
  final Map<int, Set<int>> occupiedByMonitor;
  final Map<int, int> activeByMonitor;

  bool occupiedAnywhere(int workspace) =>
      occupiedByMonitor.values.any((set) => set.contains(workspace));
}

/// Everything the panel needs from the shell; production uses public
/// providers, tests use a fake.
abstract interface class WorkspaceHost {
  WorkspaceReading read();

  /// Asks for an absolute count through the public settings setter.
  void requestCount(int count);

  /// Completes true once the compositor reports [count] on every monitor.
  Future<bool> awaitLiveCount(int count, Duration timeout);
  void switchTo({required int monitorId, required int workspace});

  /// Rebuilds [builder] whenever the facts behind [read] change.
  Widget observe(WidgetBuilder builder);
}

@immutable
final class WorkspaceAvailability {
  const WorkspaceAvailability({this.addBlocked, this.removeBlocked});
  final String? addBlocked;
  final String? removeBlocked;
  bool get canAdd => addBlocked == null;
  bool get canRemove => removeBlocked == null;
}

const confirmTimeout = Duration(seconds: 3);

/// Shared by every action, output instance and button. Panel visibility is
/// plugin state read by already-mounted widgets, so opening and closing never
/// depend on the host recomputing placement (no monitor change needed).
class WorkspacesPanelController extends ChangeNotifier {
  WorkspacesPanelController({required this.limits});
  final WorkspaceLimits limits;

  final Map<Object, ({int monitorId, bool main, WorkspaceHost host})>
  _instances = {};
  bool _open = false;
  int? _requestedMonitor;
  bool busy = false;
  String message = '';

  bool get open => _open;
  Iterable<int> get monitors => _instances.values.map((i) => i.monitorId);
  WorkspaceHost? get host =>
      _instances.isEmpty ? null : _instances.values.first.host;

  /// The single monitor that shows the panel: the requested one if it is
  /// mounted, else the main output, else any.
  int? get targetMonitor {
    if (_instances.isEmpty) return null;
    final ids = monitors.toSet();
    if (_requestedMonitor != null && ids.contains(_requestedMonitor)) {
      return _requestedMonitor;
    }
    for (final instance in _instances.values) {
      if (instance.main) return instance.monitorId;
    }
    return _instances.values.first.monitorId;
  }

  bool showsOn(int monitorId) => _open && targetMonitor == monitorId;

  void register(
    Object token, {
    required int monitorId,
    required bool main,
    required WorkspaceHost host,
  }) {
    _instances[token] = (monitorId: monitorId, main: main, host: host);
    if (_open) notifyListeners();
  }

  void unregister(Object token) {
    if (_instances.remove(token) != null && _open) notifyListeners();
  }

  void reveal(int? monitorId) {
    _requestedMonitor = monitorId;
    _open = true;
    notifyListeners();
  }

  /// Closes the UI only: an operation in flight keeps its lock.
  void close() {
    if (!_open) return;
    _open = false;
    notifyListeners();
  }

  void toggle(int? monitorId) => _open ? close() : reveal(monitorId);

  /// Shows [text] in the panel's message line. With [reveal] the panel opens
  /// on the main output so a refused shortcut is seen (the Settings text
  /// dialog has already closed by then); otherwise it waits for the next open.
  void notice(String text, {bool reveal = false}) {
    message = text;
    if (reveal) {
      this.reveal(null);
    } else {
      notifyListeners();
    }
  }

  WorkspaceAvailability availability(WorkspaceReading? reading) {
    String? common;
    if (busy) {
      common = 'Updating workspaces…';
    } else if (reading == null) {
      common = 'Workspace controls are not ready yet.';
    } else if (!reading.enabled) {
      common = 'Workspaces are turned off in Settings.';
    } else if (reading.liveCount == null) {
      common = 'Workspace count unavailable.';
    } else if (reading.requestedCount != reading.liveCount) {
      common = 'Waiting for the compositor to apply the last change.';
    }
    if (common != null) {
      return WorkspaceAvailability(addBlocked: common, removeBlocked: common);
    }
    final count = reading!.liveCount!;
    return WorkspaceAvailability(
      addBlocked: count >= limits.maximum
          ? 'Already at the maximum of ${limits.maximum} workspaces.'
          : null,
      removeBlocked: count <= limits.minimum
          ? 'Already at the minimum of ${limits.minimum} workspaces.'
          : reading.occupiedAnywhere(count)
          ? 'Workspace $count has windows. Move or close them first.'
          : null,
    );
  }

  /// One mutation per call. Repeats while busy are ignored, never queued.
  /// No retry after an unconfirmed result.
  Future<void> run(bool add, {int? monitorId, bool revealPanel = false}) async {
    if (revealPanel && !_open) reveal(monitorId);
    if (busy) return;
    final host = this.host;
    final reading = host?.read();
    final availability = this.availability(reading);
    final blocked = add ? availability.addBlocked : availability.removeBlocked;
    if (blocked != null) {
      message = '$blocked Nothing was changed.';
      notifyListeners();
      return;
    }
    final target = reading!.liveCount! + (add ? 1 : -1);
    busy = true;
    message = add ? 'Adding workspace…' : 'Removing workspace ${target + 1}…';
    notifyListeners();
    try {
      host!.requestCount(target);
      final confirmed = await host.awaitLiveCount(target, confirmTimeout);
      message = confirmed
          ? (add
                ? 'Workspace added. Now $target.'
                : 'Workspace removed. Now $target.')
          : 'Not confirmed yet. Controls stay locked until the compositor '
                'reports the new count.';
    } catch (error) {
      message = 'Could not change workspaces: $error';
    } finally {
      busy = false;
      notifyListeners();
    }
  }
}

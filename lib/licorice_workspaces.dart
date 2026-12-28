@Plugin()
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:denial_sdk/composition.dart';
import 'package:denial_flutter_sdk/actions.dart';
import 'package:denial_flutter_sdk/input.dart';
import 'package:denial_flutter_sdk/materials.dart';
import 'package:denial_flutter_sdk/plugin_settings.dart';
import 'package:denial_flutter_sdk/settings.dart';
import 'package:denial_flutter_sdk/surfaces.dart';
import 'package:denial_flutter_sdk/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'src/old_names.dart';
import 'src/panel_controller.dart';
import 'src/shortcut_sync.dart';

export 'src/panel_controller.dart';
export 'src/shortcut_sync.dart';

const addActionId = 'licorice_workspaces.add';
const removeActionId = 'licorice_workspaces.remove';
const panelActionId = 'licorice_workspaces.toggle_panel';
const panelSurfaceId = 'licorice_workspaces.panel';
const panelWidth = 340.0;
const panelMaxHeight = 420.0;

/// One controller for actions, buttons and every output instance.
final workspacesPanel = WorkspacesPanelController(
  limits: (minimum: minimumWorkspaceCount, maximum: maximumWorkspaceCount),
);

const settingsPageId = 'licorice_workspaces.settings';
const panelLabel = 'Show or hide workspaces';
const addLabel = 'Add workspace';
const removeLabel = 'Remove last empty workspace';

/// One text option per action on the plugin's Settings page; each shows
/// the shortcut bound to that action and edits it.
const List<ShortcutField> shortcutFields = [
  (
    actionId: panelActionId,
    optionId: 'licorice_workspaces.shortcut.toggle_panel',
    label: panelLabel,
  ),
  (
    actionId: addActionId,
    optionId: 'licorice_workspaces.shortcut.add',
    label: addLabel,
  ),
  (
    actionId: removeActionId,
    optionId: 'licorice_workspaces.shortcut.remove',
    label: removeLabel,
  ),
];

/// Keeps the Settings page options and the native bindings in step while the
/// shell runs; refusals and results are shown in the panel.
final workspaceShortcuts = ShortcutSync(
  fields: shortcutFields,
  onNotice: (message, {required refused}) =>
      workspacesPanel.notice(message, reveal: refused),
);

/// Shared tail of every Settings row: where else the shortcut shows.
const _shortcutTail =
    'Type a shortcut and press Save, or leave it empty for none. A shortcut '
    'already in use is refused and the panel says why. Also listed in '
    'Settings → Shortcuts.';

@Provides(ShellSettingsPage)
final class WorkspacesSettings implements ShellSettingsPage {
  const WorkspacesSettings();
  @override
  String get id => settingsPageId;
  @override
  String title(BuildContext context) => 'Workspaces for Denial';
  @override
  List<SettingsRow> rows(BuildContext context) => [
    for (final (field, label, about) in [
      (
        shortcutFields[0],
        'Shortcut to open or close the panel',
        'Shows the workspaces panel, for example Super+W.',
      ),
      (
        shortcutFields[1],
        'Shortcut to add a workspace',
        'Adds one workspace, up to $maximumWorkspaceCount, and shows the '
            'result in the panel.',
      ),
      (
        shortcutFields[2],
        'Shortcut to remove the last empty workspace',
        'Removes the last workspace only when it has no windows on any '
            'monitor.',
      ),
    ])
      SettingsRow(
        TextOption(field.optionId),
        label: label,
        description: '$about $_shortcutTail',
      ),
  ];
}

abstract class _WorkspacesAction implements ShellAction {
  const _WorkspacesAction(this._controller);
  final WorkspacesPanelController? _controller;
  WorkspacesPanelController get controller => _controller ?? workspacesPanel;
  @override
  String get provider => 'Workspaces for Denial';
}

@Provides(ShellAction)
final class WorkspacesPanelAction extends _WorkspacesAction {
  const WorkspacesPanelAction({WorkspacesPanelController? controller})
    : super(controller);
  @override
  String get id => panelActionId;
  @override
  String label(BuildContext context) => panelLabel;
  @override
  String description(BuildContext context) =>
      'Open or close the workspaces panel. Changes nothing by itself.';
  @override
  void invoke(ShellActionContext context) =>
      controller.toggle(context.monitorId);
}

@Provides(ShellAction)
final class WorkspacesAddAction extends _WorkspacesAction {
  const WorkspacesAddAction({WorkspacesPanelController? controller})
    : super(controller);
  @override
  String get id => addActionId;
  @override
  String label(BuildContext context) => addLabel;
  @override
  String description(BuildContext context) =>
      'Add one workspace, up to $maximumWorkspaceCount. Shows the panel '
      'with the result.';
  @override
  Future<void> invoke(ShellActionContext context) =>
      controller.run(true, monitorId: context.monitorId, revealPanel: true);
}

@Provides(ShellAction)
final class WorkspacesRemoveAction extends _WorkspacesAction {
  const WorkspacesRemoveAction({WorkspacesPanelController? controller})
    : super(controller);
  @override
  String get id => removeActionId;
  @override
  String label(BuildContext context) => removeLabel;
  @override
  String description(BuildContext context) =>
      'Remove the last workspace only when it has no windows on any monitor '
      '(minimum $minimumWorkspaceCount). Shows the panel with the result.';
  @override
  Future<void> invoke(ShellActionContext context) =>
      controller.run(false, monitorId: context.monitorId, revealPanel: true);
}

/// Placement is a pure function of the environment and does not depend on the
/// panel being open: the instance stays mounted, draws nothing and claims no
/// input while closed. The plugin opens and closes it by rebuilding its own
/// widget, so no host invalidation (and no monitor change) is needed.
@Provides(ShellSurface)
final class WorkspacesPanelSurface implements ShellSurface {
  const WorkspacesPanelSurface({this.controller, this.shortcuts});
  final WorkspacesPanelController? controller;
  final ShortcutSync? shortcuts;
  @override
  String get id => panelSurfaceId;
  @override
  ShellSurfaceLayer get layer => ShellSurfaceLayer.aboveWindows;
  @override
  ShellSurfacePlacement? place(ShellSurfaceEnvironment environment) {
    if (environment.output.inputOnly) return null;
    final area = environment.workArea.intersect(environment.output.logicalRect);
    if (!area.isFinite || area.isEmpty) return null;
    // Edges on whole screen pixels: at a fractional scale (1.5) an edge
    // between two pixels blurs every line and letter of the panel.
    final output = environment.output;
    final scale = output.scale > 0 ? output.scale : 1.0;
    final origin = output.logicalRect.topLeft;
    double down(double v, double o) =>
        o + ((v - o) * scale).floorToDouble() / scale;
    double up(double v, double o) =>
        o + ((v - o) * scale).ceilToDouble() / scale;
    double whole(double v) => (v * scale).floorToDouble() / scale;
    final right = down(area.right, origin.dx);
    final top = up(area.top, origin.dy);
    final width = whole(math.min(panelWidth, right - area.left));
    final height = whole(math.min(panelMaxHeight, area.bottom - top));
    if (width <= 0 || height <= 0) return null;
    return ShellSurfacePlacement(
      bounds: Rect.fromLTWH(right - width, top, width, height),
      visible: !environment.locked && !environment.overview,
    );
  }

  @override
  Widget build(BuildContext context, {required ShellSurfaceContext surface}) =>
      WorkspacesSurfaceView(
        surface: surface,
        controller: controller ?? workspacesPanel,
        shortcuts: shortcuts ?? workspaceShortcuts,
      );
}

class WorkspacesSurfaceView extends StatefulWidget {
  const WorkspacesSurfaceView({
    required this.surface,
    required this.controller,
    this.shortcuts,
    super.key,
  });
  final ShellSurfaceContext surface;
  final WorkspacesPanelController controller;

  /// Runs in the shell process while any output instance is mounted.
  final ShortcutSync? shortcuts;
  @override
  State<WorkspacesSurfaceView> createState() => _WorkspacesSurfaceViewState();
}

class _WorkspacesSurfaceViewState extends State<WorkspacesSurfaceView> {
  WorkspaceHost? _host;
  OldNames? _oldNames;
  int get _monitorId => widget.surface.environment.output.monitorId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_host != null) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final host = ProviderWorkspaceHost(
      container,
      widget.surface.services,
      () => widget.controller.monitors,
    );
    _host = host;
    if (widget.shortcuts != null) _oldNames = OldNames(container);
    widget.shortcuts?.attach(this, container);
    // Registering notifies listeners; never do that during a build.
    scheduleMicrotask(() {
      if (!mounted) return;
      widget.controller.register(
        this,
        monitorId: _monitorId,
        main: widget.surface.environment.isMainOutput,
        host: host,
      );
    });
  }

  @override
  void dispose() {
    widget.controller.unregister(this);
    _oldNames?.close();
    widget.shortcuts?.detach(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final host = _host;
      if (host == null || !widget.controller.showsOn(_monitorId)) {
        // Closed: nothing painted and no ShellInputRegion mounted, so the
        // registry entry is removed and input passes to the windows below.
        return const SizedBox.shrink(key: ValueKey('workspaces-closed'));
      }
      return Align(
        alignment: Alignment.topRight,
        child: WorkspacesPanel(
          controller: widget.controller,
          host: host,
          monitorId: _monitorId,
        ),
      );
    },
  );
}

/// Colors of the panel, taken from Denial's window theme (the same palette
/// apps use for their popovers) plus the shell accent and status colors.
/// Nothing here is a fixed color: light, dark and accent follow the user.
@immutable
final class WorkspacesPanelColors {
  const WorkspacesPanelColors({
    required this.surface,
    required this.control,
    required this.text,
    required this.secondaryText,
    required this.separator,
    required this.border,
    required this.edge,
    required this.accent,
    required this.onAccent,
    required this.accentInk,
    required this.warning,
    required this.error,
  });

  factory WorkspacesPanelColors.of(BuildContext context) {
    final app = context.applicationTheme;
    final window = app.colors;
    final shell = context.shellColors;
    final accent = context.shellTheme.accentPalette;
    // A popover is always opaque: text stays readable on any wallpaper.
    final surface = app.background(DenialMaterialRole.popover);
    return WorkspacesPanelColors(
      surface: surface,
      control: window.control,
      text: window.foreground,
      secondaryText: window.secondary,
      // Opaque edges: a see-through line is resampled at 1.5x and smears.
      separator: Color.alphaBlend(window.separator, surface),
      // Control outlines use the secondary text tone (3:1 or more).
      border: window.secondary,
      // Panel edge: the softest theme tone that still reaches 3:1. A bright
      // line on a curve shows every step of the corner; a soft one does not.
      edge: _softestEdge(window.secondary, surface),
      accent: accent.primary,
      onAccent: accent.onPrimary,
      // A pastel accent on a light window is under 3:1; rings, icons and
      // edges then use the theme's darker tone of the same accent.
      accentInk: _contrast(accent.primary, surface) >= 3
          ? accent.primary
          : app.materialTheme.colorScheme.onPrimaryContainer,
      warning: shell.performanceWarning,
      error: shell.performanceBad,
    );
  }

  final Color surface;
  final Color control;
  final Color text;
  final Color secondaryText;
  final Color separator;
  final Color border;

  /// Edge ring of the panel (3:1 on the panel, opaque).
  final Color edge;
  final Color accent;
  final Color onAccent;

  /// The accent where it must stand out from the panel (3:1 or more).
  final Color accentInk;
  final Color warning;
  final Color error;
}

/// [tone] blended over [surface] just enough to reach 3:1, opaque.
Color _softestEdge(Color tone, Color surface) {
  for (var alpha = .3; alpha < 1; alpha += .05) {
    final color = Color.alphaBlend(tone.withValues(alpha: alpha), surface);
    if (_contrast(color, surface) >= 3) return color;
  }
  return tone;
}

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + .05) / (math.min(x, y) + .05);
}

/// How the message line is drawn. Read from the controller's existing text
/// only (no new state): the words below are the ones the controller and the
/// shortcut sync already write.
/// Icon of the panel's message line.
enum MessageTone { info, busy, success, warning, error }

/// Picks the tone from the controller's and the sync's own wording; locked
/// by test/message_tone_test.dart so a reworded message fails a test.
@visibleForTesting
MessageTone messageToneOf(String message, {required bool busy}) {
  if (busy) return MessageTone.busy;
  if (message.isEmpty) return MessageTone.info;
  if (message.startsWith('Could not')) return MessageTone.error;
  if (message.contains('Nothing was changed') ||
      message.startsWith('Not confirmed')) {
    return MessageTone.warning;
  }
  if (message.startsWith('Workspace added') ||
      message.startsWith('Workspace removed') ||
      message.contains(': shortcut ')) {
    return MessageTone.success;
  }
  return MessageTone.info;
}

/// Focus ring shared by every control: 2 px, visible on keyboard focus only.
BorderSide? _focusRing(Set<WidgetState> states, Color color) =>
    states.contains(WidgetState.focused)
    ? BorderSide(color: color, width: 2)
    : null;

/// [pixels] whole screen pixels in logical units, so a line never falls
/// between two pixels at a fractional scale. Even counts stay whole even
/// where the scale is unknown (2 logical px are 3 screen px at 1.5x).
double _screenPixels(BuildContext context, int pixels) =>
    pixels / MediaQuery.devicePixelRatioOf(context);

/// An even radius stays whole at 1.5x (12 -> 18 px).
double _evenRadius(double radius, double min, double max) =>
    ((radius / 2).roundToDouble() * 2).clamp(min, max);

/// Shape of every control (tiles, Add, Remove, Close): the theme's own
/// radius would be odd (21) and land between two pixels.
OutlinedBorder _controlShape(BuildContext context) => RoundedRectangleBorder(
  borderRadius: BorderRadius.circular(
    _evenRadius(context.shellTheme.scaledRadius(12), 4, 20),
  ),
);

class WorkspacesPanel extends StatelessWidget {
  const WorkspacesPanel({
    required this.controller,
    required this.host,
    required this.monitorId,
    super.key,
  });
  final WorkspacesPanelController controller;
  final WorkspaceHost host;
  final int monitorId;

  @override
  Widget build(BuildContext context) => Padding(
    // 8 px (12 screen px at 1.5x) between the panel and the screen edge.
    // Outside the input region: a press there is an outside press.
    padding: const EdgeInsets.all(8),
    child: _region(context),
  );

  Widget _region(BuildContext context) => ShellOutsidePressScope(
    debugLabel: 'Workspaces panel',
    onOutsidePress: controller.close,
    // Keys go to the shell only while the panel is open, so Escape works.
    keyboardPolicy: ShellKeyboardPolicy.capture,
    child: ShellInputRegion(
      debugLabel: 'Workspaces panel',
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): controller.close,
        },
        child: Focus(
          autofocus: true,
          child: Theme(
            // Buttons, tooltips and focus follow the window theme.
            data: context.applicationTheme.materialTheme,
            child: host.observe((context) => _content(context)),
          ),
        ),
      ),
    ),
  );

  Widget _content(BuildContext context) {
    final theme = Theme.of(context);
    final colors = WorkspacesPanelColors.of(context);
    final shell = context.shellTheme;
    final reading = host.read();
    final availability = controller.availability(reading);
    final count = reading.liveCount;
    final active = reading.activeByMonitor[monitorId];
    final occupied = reading.occupiedByMonitor[monitorId] ?? const <int>{};
    final corner = _evenRadius(shell.windowRadius, 12, 20);
    // The edge is a ring of two filled rounded rectangles, 2 px wide (3
    // screen px at 1.5x), so both curves stay even. A hairline (width 0) is
    // a 1 px line without partial pixels on the curve: that was the
    // staircase in the corners.
    const ring = 2.0;
    final message = controller.message.isNotEmpty
        ? controller.message
        : availability.removeBlocked ??
              'Remove applies to all monitors and only to an empty last '
                  'workspace.';
    // No shadow: the surface bounds cut a soft shadow off and blur the edge.
    return Material(
      key: const ValueKey('workspaces-panel'),
      color: colors.edge,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(corner),
      ),
      // Anti-aliased: a hard clip would make the rounded corners jagged.
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(ring),
        child: Material(
          color: colors.surface,
          // Same center as the outer curve (12 - 2 = 10, 15 screen px).
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(corner - ring),
          ),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Workspaces',
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: colors.text,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('workspaces-close'),
                      tooltip: 'Close (Esc)',
                      onPressed: controller.close,
                      icon: const Icon(Icons.close, size: 20),
                      style:
                          IconButton.styleFrom(
                            foregroundColor: colors.text,
                            minimumSize: const Size(40, 40),
                            shape: _controlShape(context),
                          ).copyWith(
                            side: WidgetStateProperty.resolveWith(
                              (states) => _focusRing(states, colors.accentInk),
                            ),
                          ),
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    count == null
                        ? 'Workspace count unavailable'
                        : '$count of ${controller.limits.maximum} workspaces'
                              '${active == null ? '' : ' · on $active'}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.secondaryText,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                if (count != null && reading.enabled) ...[
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (var workspace = 1; workspace <= count; workspace++)
                          _WorkspaceChip(
                            workspace: workspace,
                            active: workspace == active,
                            occupied: occupied.contains(workspace),
                            colors: colors,
                            onPressed: () => host.switchTo(
                              monitorId: monitorId,
                              workspace: workspace,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _Actions(
                    controller: controller,
                    availability: availability,
                    monitorId: monitorId,
                    colors: colors,
                  ),
                ),
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _MessageLine(
                    message: message,
                    tone: messageToneOf(
                      controller.message,
                      busy: controller.busy,
                    ),
                    colors: colors,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Remove (outlined) and Add (filled accent), equal width when they fit,
/// stacked when the panel is narrow or the text is large.
class _Actions extends StatelessWidget {
  const _Actions({
    required this.controller,
    required this.availability,
    required this.monitorId,
    required this.colors,
  });
  final WorkspacesPanelController controller;
  final WorkspaceAvailability availability;
  final int monitorId;
  final WorkspacesPanelColors colors;

  @override
  Widget build(BuildContext context) {
    final remove = Tooltip(
      message: availability.removeBlocked ?? 'Remove workspace',
      child: OutlinedButton.icon(
        key: const ValueKey('workspaces-remove'),
        onPressed: availability.canRemove
            ? () => controller.run(false, monitorId: monitorId)
            : null,
        icon: const Icon(Icons.remove, size: 18),
        label: const Text('Remove last'),
        style:
            OutlinedButton.styleFrom(
              foregroundColor: colors.text,
              backgroundColor: colors.control,
              disabledForegroundColor: colors.secondaryText,
              disabledBackgroundColor: colors.control,
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              shape: _controlShape(context),
            ).copyWith(
              side: WidgetStateProperty.resolveWith(
                (states) =>
                    _focusRing(states, colors.accentInk) ??
                    BorderSide(
                      color: states.contains(WidgetState.disabled)
                          ? colors.separator
                          : colors.border,
                      width: _screenPixels(context, 2),
                    ),
              ),
            ),
      ),
    );
    final add = Tooltip(
      message: availability.addBlocked ?? 'Add workspace',
      child: FilledButton.icon(
        key: const ValueKey('workspaces-add'),
        onPressed: availability.canAdd
            ? () => controller.run(true, monitorId: monitorId)
            : null,
        icon: const Icon(Icons.add, size: 18),
        label: const Text('Add'),
        style:
            FilledButton.styleFrom(
              foregroundColor: colors.onAccent,
              backgroundColor: colors.accent,
              disabledForegroundColor: colors.secondaryText,
              disabledBackgroundColor: colors.control,
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              shape: _controlShape(context),
            ).copyWith(
              side: WidgetStateProperty.resolveWith(
                (states) =>
                    _focusRing(states, colors.text) ??
                    (states.contains(WidgetState.disabled) ||
                            colors.accentInk == colors.accent
                        ? null
                        : BorderSide(
                            color: colors.accentInk,
                            width: _screenPixels(context, 2),
                          )),
              ),
            ),
      ),
    );
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 260 || scale > 1.3) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [add, const SizedBox(height: 8), remove],
          );
        }
        return Row(
          children: [
            Expanded(child: remove),
            const SizedBox(width: 8),
            Expanded(child: add),
          ],
        );
      },
    );
  }
}

/// The result or the reason, with an icon so the state is not told by color
/// alone. The text keeps its key and stays a live region.
class _MessageLine extends StatelessWidget {
  const _MessageLine({
    required this.message,
    required this.tone,
    required this.colors,
  });
  final String message;
  final MessageTone tone;
  final WorkspacesPanelColors colors;

  @override
  Widget build(BuildContext context) {
    final (IconData icon, Color color) = switch (tone) {
      MessageTone.info => (Icons.info_outline, colors.secondaryText),
      MessageTone.busy => (Icons.sync, colors.accentInk),
      MessageTone.success => (Icons.check_circle_outline, colors.accentInk),
      MessageTone.warning => (Icons.warning_amber_rounded, colors.warning),
      MessageTone.error => (Icons.error_outline, colors.error),
    };
    final emphasized = tone != MessageTone.info;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: emphasized ? colors.control : null,
        borderRadius: BorderRadius.circular(10),
        border: emphasized
            ? Border(left: BorderSide(color: color, width: 2))
            : null,
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(emphasized ? 12 : 0, 8, 8, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox.square(
              dimension: 16,
              child: tone == MessageTone.busy
                  ? CircularProgressIndicator(strokeWidth: 2, color: color)
                  : Icon(icon, size: 16, color: color),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  message,
                  key: const ValueKey('workspaces-message'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: emphasized ? colors.text : colors.secondaryText,
                    // 12 px text on a 16 px line: both whole at 1.5x.
                    fontSize: 12,
                    height: 16 / 12,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WorkspaceChip extends StatelessWidget {
  const _WorkspaceChip({
    required this.workspace,
    required this.active,
    required this.occupied,
    required this.colors,
    required this.onPressed,
  });
  final int workspace;
  final bool active;
  final bool occupied;
  final WorkspacesPanelColors colors;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final foreground = active ? colors.onAccent : colors.text;
    // Windows on it: a dot under the number (shape, not only color).
    final label = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$workspace',
          style: TextStyle(
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 2),
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: occupied ? foreground : const Color(0x00000000),
          ),
        ),
      ],
    );
    final semantic =
        'Workspace $workspace${active ? ', current' : ''}'
        '${occupied ? ', has windows' : ''}';
    final shape = _controlShape(context);
    final style = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 8),
      ),
      shape: WidgetStatePropertyAll(shape),
      foregroundColor: WidgetStatePropertyAll(foreground),
      backgroundColor: WidgetStatePropertyAll(
        active ? colors.accent : colors.control,
      ),
      side: WidgetStateProperty.resolveWith(
        (states) =>
            _focusRing(states, active ? colors.text : colors.accentInk) ??
            BorderSide(
              color: active ? colors.accentInk : colors.border,
              width: active && colors.accentInk != colors.accent
                  ? 2
                  : _screenPixels(context, 2),
            ),
      ),
    );
    return Semantics(
      label: semantic,
      excludeSemantics: true,
      button: true,
      child: active
          ? FilledButton(
              key: ValueKey('workspace-$workspace'),
              onPressed: onPressed,
              style: style,
              child: label,
            )
          : OutlinedButton(
              key: ValueKey('workspace-$workspace'),
              onPressed: onPressed,
              style: style,
              child: label,
            ),
    );
  }
}

/// Production host: only public providers of the installed SDK.
final class ProviderWorkspaceHost implements WorkspaceHost {
  ProviderWorkspaceHost(this.container, this.services, this.monitors);

  final ProviderContainer container;
  final ShellServices services;
  final Iterable<int> Function() monitors;

  @override
  WorkspaceReading read() {
    final settings = container.read(shellSettingsProvider);
    final statuses = {
      for (final monitor in monitors().toSet())
        monitor: container.read(services.workspace(monitor)),
    };
    final counts = statuses.values.map((s) => s.count).toSet();
    return WorkspaceReading(
      enabled:
          settings.layout.workspacesEnabled &&
          container.read(services.workspacesEnabled),
      requestedCount: settings.layout.workspaceCount,
      liveCount: counts.length == 1 ? counts.single : null,
      occupiedByMonitor: {
        for (final entry in statuses.entries) entry.key: entry.value.occupied,
      },
      activeByMonitor: {
        for (final entry in statuses.entries) entry.key: entry.value.active,
      },
    );
  }

  @override
  void requestCount(int count) => container
      .read(shellSettingsProvider.notifier)
      .setWorkspaceCount(count.toDouble());

  @override
  Future<bool> awaitLiveCount(int count, Duration timeout) {
    final done = Completer<bool>();
    final subscriptions = <ProviderSubscription<Object?>>[];
    Timer? timer;
    void finish(bool value) {
      if (done.isCompleted) return;
      timer?.cancel();
      for (final subscription in subscriptions) {
        subscription.close();
      }
      done.complete(value);
    }

    void check() {
      final ids = monitors().toSet();
      if (ids.isNotEmpty &&
          ids.every(
            (monitor) =>
                container.read(services.workspace(monitor)).count == count,
          )) {
        finish(true);
      }
    }

    for (final monitor in monitors().toSet()) {
      subscriptions.add(
        container.listen(services.workspace(monitor), (_, _) => check()),
      );
    }
    timer = Timer(timeout, () => finish(false));
    check();
    return done.future;
  }

  @override
  void switchTo({required int monitorId, required int workspace}) =>
      services.switchWorkspace(monitorId: monitorId, workspaceId: workspace);

  @override
  Widget observe(WidgetBuilder builder) => Consumer(
    builder: (context, ref, _) {
      ref.watch(shellSettingsProvider);
      ref.watch(services.workspacesEnabled);
      for (final monitor in monitors()) {
        ref.watch(services.workspace(monitor));
      }
      return builder(context);
    },
  );
}

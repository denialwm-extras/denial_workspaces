import 'dart:math' as math;

import 'package:denial_flutter_sdk/actions.dart';
import 'package:denial_flutter_sdk/input.dart';
import 'package:denial_flutter_sdk/plugin_settings.dart';
import 'package:denial_flutter_sdk/services.dart';
import 'package:denial_flutter_sdk/settings.dart';
import 'package:denial_flutter_sdk/surface_hosting.dart';
import 'package:denial_flutter_sdk/surfaces.dart';
import 'package:denial_flutter_sdk/theme.dart';
import 'package:licorice_workspaces/licorice_workspaces.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fakes.dart';

/// Mounts the plugin through the installed SDK's public hosting primitives
/// (resolveShellSurfaces + ShellSurfacePlane), with the real
/// ShellSettingsController over an in-memory store and the real interaction
/// registry. Environments never change after mounting.
class Harness {
  Harness(
    this.tester, {
    this.size = const Size(1280, 800),
    this.textScale = 1,
    this.dpr = 1,
    this.theme,
  });
  final WidgetTester tester;
  final Size size;
  final double textScale;
  final double dpr;
  final ShellThemeData? theme;
  final controller = WorkspacesPanelController(
    limits: (minimum: minimumWorkspaceCount, maximum: maximumWorkspaceCount),
  );
  final services = FakeServices();
  final bridge = FakeBridge();
  late final shortcuts = ShortcutSync(
    fields: shortcutFields,
    onNotice: (message, {required refused}) =>
        controller.notice(message, reveal: refused),
  );
  final store = MemoryStore(
    const ShellSettings().copyWith(
      layout: const ShellSettings().layout.copyWith(workspaceCount: 4),
    ),
  );
  late ProviderContainer container;
  int placeCalls = 0;

  Future<void> mount() async {
    container = shellContainer(store, bridge);
    tester.view.physicalSize = Size(size.width * 2 * dpr, size.height * dpr);
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    final surface = _CountingSurface(
      this,
      WorkspacesPanelSurface(controller: controller, shortcuts: shortcuts),
    );
    final entries = resolveShellSurfaces(
      [surface],
      [
        environment(1, rect: Offset.zero & size, main: true, scale: dpr),
        environment(2, rect: Offset(size.width, 0) & size, scale: dpr),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: _themed(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(size.width * 2, size.height),
                devicePixelRatio: dpr,
                textScaler: TextScaler.linear(textScale),
              ),
              child: Stack(
                children: [
                  ShellSurfacePlane(
                    entries: entries,
                    layer: ShellSurfaceLayer.aboveWindows,
                    services: services,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50)); // settings restore
  }

  Widget _themed(Widget app) =>
      theme == null ? app : ShellTheme(data: theme!, child: app);

  List<Rect> get inputRegions =>
      container.read(shellInteractionRegistryProvider).childRegionsAboveWindows;
  bool get keyboardCaptured =>
      container.read(shellInteractionRegistryProvider).capturesKeyboard;

  Future<void> settle() async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
}

class _CountingSurface implements ShellSurface {
  _CountingSurface(this.harness, this.inner);
  final Harness harness;
  final WorkspacesPanelSurface inner;
  @override
  String get id => inner.id;
  @override
  ShellSurfaceLayer get layer => inner.layer;
  @override
  ShellSurfacePlacement? place(ShellSurfaceEnvironment environment) {
    harness.placeCalls++;
    return inner.place(environment);
  }

  @override
  Widget build(BuildContext context, {required ShellSurfaceContext surface}) =>
      inner.build(context, surface: surface);
}

final panel = find.byKey(const ValueKey('workspaces-panel'));

void main() {
  testWidgets(
    'shortcut opens on the requested monitor without placement recompute; X closes drawing and input',
    (tester) async {
      final h = Harness(tester);
      await h.mount();
      final placed = h.placeCalls;
      expect(panel, findsNothing);
      expect(h.inputRegions, isEmpty);
      expect(h.keyboardCaptured, isFalse);

      WorkspacesPanelAction(controller: h.controller)
          .invoke(ShellActionContext(services: h.services, monitorId: 2));
      await h.settle();
      expect(panel, findsOneWidget);
      expect(
        tester.getTopLeft(panel).dx,
        greaterThanOrEqualTo(1280),
      ); // monitor 2
      expect(h.inputRegions, hasLength(1));
      expect(h.inputRegions.single.left, greaterThanOrEqualTo(1280));
      expect(h.keyboardCaptured, isTrue);
      expect(h.placeCalls, placed, reason: 'no host invalidation needed');

      await tester.tap(find.byKey(const ValueKey('workspaces-close')));
      await h.settle();
      expect(panel, findsNothing);
      expect(h.inputRegions, isEmpty);
      expect(h.keyboardCaptured, isFalse);
      expect(h.controller.open, isFalse);
      expect(h.placeCalls, placed);
    },
  );

  testWidgets('Escape and outside press close the panel', (tester) async {
    final h = Harness(tester);
    await h.mount();
    h.controller.reveal(1);
    await h.settle();
    expect(panel, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await h.settle();
    expect(panel, findsNothing);

    h.controller.reveal(1);
    await h.settle();
    await tester.tapAt(const Offset(100, 700));
    await h.settle();
    expect(panel, findsNothing);
    expect(h.inputRegions, isEmpty);
  });

  testWidgets(
    '+ uses the real settings controller, waits for the compositor, then shows 5',
    (tester) async {
      final h = Harness(tester);
      await h.mount();
      h.controller.reveal(1);
      await h.settle();
      expect(find.text('4 of 9 workspaces · on 1'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('workspaces-add')));
      await tester.pump();
      expect(h.controller.busy, isTrue);
      expect(h.container.read(shellSettingsProvider).layout.workspaceCount, 5);
      // Pending: both buttons disabled, a second tap changes nothing.
      final add = tester.widget<FilledButton>(
        find.byKey(const ValueKey('workspaces-add')),
      );
      expect(add.onPressed, isNull);
      await tester.pump(const Duration(milliseconds: 250)); // debounce
      expect(h.store.writes.last.layout.workspaceCount, 5);

      // X during the pending operation closes the UI but keeps the lock.
      await tester.tap(find.byKey(const ValueKey('workspaces-close')));
      await h.settle();
      expect(panel, findsNothing);
      expect(h.controller.busy, isTrue);

      h.container.read(liveWorkspacesProvider.notifier).setCount(5);
      await tester.pump();
      expect(h.controller.busy, isFalse);
      h.controller.reveal(1);
      await h.settle();
      expect(find.text('5 of 9 workspaces · on 1'), findsOneWidget);
      expect(find.text('Workspace added. Now 5.'), findsOneWidget);
      expect(h.store.writes.map((s) => s.layout.workspaceCount).toSet(), {5});
    },
  );

  testWidgets('− refuses an occupied last workspace and writes nothing', (
    tester,
  ) async {
    final h = Harness(tester);
    await h.mount();
    h.container.read(liveWorkspacesProvider.notifier).set({
      1: WorkspaceStatus(count: 4, active: 1, occupied: {1}),
      2: WorkspaceStatus(count: 4, active: 2, occupied: {4}),
    });
    h.controller.reveal(1);
    await h.settle();
    final remove = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('workspaces-remove')),
    );
    expect(remove.onPressed, isNull);
    await WorkspacesRemoveAction(controller: h.controller)
        .invoke(ShellActionContext(services: h.services, monitorId: 1));
    await tester.pump(const Duration(milliseconds: 250));
    expect(h.store.writes, isEmpty);
    expect(find.textContaining('Workspace 4 has windows'), findsOneWidget);
  });

  testWidgets(
    '− on an empty last workspace confirms 3; timeout keeps controls locked without retry',
    (tester) async {
      final h = Harness(tester);
      await h.mount();
      h.controller.reveal(1);
      await h.settle();
      await tester.tap(find.byKey(const ValueKey('workspaces-remove')));
      await tester.pump(
        const Duration(milliseconds: 250),
      ); // settings write lands
      expect(h.store.writes.last.layout.workspaceCount, 3);
      h.container.read(liveWorkspacesProvider.notifier).setCount(3);
      await tester.pump();
      expect(find.text('Workspace removed. Now 3.'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('workspaces-remove')),
      ); // 3 -> 2 requested
      await tester.pump(const Duration(seconds: 4)); // compositor never answers
      expect(find.textContaining('Not confirmed yet'), findsOneWidget);
      final remove = tester.widget<OutlinedButton>(
        find.byKey(const ValueKey('workspaces-remove')),
      );
      final add = tester.widget<FilledButton>(
        find.byKey(const ValueKey('workspaces-add')),
      );
      expect([remove.onPressed, add.onPressed], [isNull, isNull]);
      expect(h.store.writes.map((s) => s.layout.workspaceCount).toList(), [
        3,
        2,
      ]);
    },
  );

  testWidgets('workspace chips switch through the public service', (
    tester,
  ) async {
    final h = Harness(tester);
    await h.mount();
    h.controller.reveal(1);
    await h.settle();
    await tester.tap(find.byKey(const ValueKey('workspace-3')));
    expect(h.services.switches, [(1, 3)]);
  });

  for (final (size, scale) in [
    (const Size(220, 600), 1.0),
    (const Size(1280, 800), 2.0),
    (const Size(220, 300), 2.0),
  ]) {
    testWidgets('narrow/large text $size x$scale: no overflow, X reachable', (
      tester,
    ) async {
      final h = Harness(tester, size: size, textScale: scale);
      await h.mount();
      h.controller.reveal(1);
      await h.settle();
      expect(tester.takeException(), isNull);
      expect(panel, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('workspaces-close')));
      await h.settle();
      expect(panel, findsNothing);
      expect(h.inputRegions, isEmpty);
    });
  }

  testWidgets(
    'Settings page option reaches the native list through the mounted plugin (real SDK controllers)',
    (tester) async {
      final h = Harness(tester);
      await h.mount();
      await h.settle();
      h.container
          .read(shellSettingsProvider.notifier)
          .setPluginOption(
            'licorice_workspaces.shortcut.toggle_panel',
            'super+w',
          );
      await h.settle();
      await h.settle();
      expect(h.bridge.validations, ['super+w']);
      expect(h.bridge.writes, ['add Super+W']);
      expect(
        h.container
            .read(shellSettingsProvider)
            .plugins
            .values['licorice_workspaces.shortcut.toggle_panel'],
        'Super+W',
      );
      expect(
        h
            .store
            .settings
            .plugins
            .values['licorice_workspaces.shortcut.toggle_panel'],
        'Super+W',
        reason: 'persisted through the real settings controller',
      );
      expect(panel, findsNothing, reason: 'a success does not open the panel');
    },
  );

  testWidgets(
    'a refused shortcut writes nothing and opens the panel with the reason',
    (tester) async {
      final h = Harness(tester);
      h.bridge.shortcuts = [spawnBinding('Super+T', 'kitty')];
      await h.mount();
      await h.settle();
      h.container
          .read(shellSettingsProvider.notifier)
          .setPluginOption('licorice_workspaces.shortcut.add', 'super+t');
      await h.settle();
      await h.settle();
      expect(h.bridge.writes, isEmpty);
      expect(panel, findsOneWidget);
      final message = tester
          .widget<Text>(find.byKey(const ValueKey('workspaces-message')))
          .data!;
      expect(message, contains('already used by kitty'));
      expect(message, contains('Nothing was changed'));
      expect(
        h.container
            .read(shellSettingsProvider)
            .plugins
            .values['licorice_workspaces.shortcut.add'],
        '',
        reason: 'the option goes back to the binding in force (none)',
      );
    },
  );

  test(
    'Settings page: one text row per action, ids match the synced fields',
    () {
      const page = WorkspacesSettings();
      expect(page.id, 'licorice_workspaces.settings');
      final rows = page.rows(_FakeContext());
      expect(
        rows.map((r) => r.option.id),
        shortcutFields.map((f) => f.optionId),
      );
      expect(
        rows.every((r) => r.option is TextOption && r.option.initial == ''),
        isTrue,
      );
      expect(shortcutFields.map((f) => f.actionId), [
        panelActionId,
        addActionId,
        removeActionId,
      ]);
      expect(
        rows.every((r) => r.description.contains('Settings → Shortcuts')),
        isTrue,
      );
    },
  );

  test('placement: stable and independent of panel state; hidden when locked or in overview; none on input-only', () {
    final c = WorkspacesPanelController(limits: (minimum: 2, maximum: 9));
    final s = WorkspacesPanelSurface(controller: c);
    final env = environment(1, main: true);
    final closed = s.place(env)!;
    c.reveal(1);
    final opened = s.place(env)!;
    expect(opened.bounds, closed.bounds);
    expect(opened.visible, isTrue);
    expect(closed.bounds.width, 340);
    expect(s.place(environment(1, locked: true))!.visible, isFalse);
    expect(s.place(environment(1, overview: true))!.visible, isFalse);
    expect(s.place(environment(1, inputOnly: true)), isNull);
  });

  // DP-1 is 3440x1440 at scale 1.5: every size, inset, border and bound must
  // land on whole physical pixels, or the panel looks blurred and "melted".
  group('pixel grid at dpr 1.5', () {
    const dpr = 1.5;
    bool onGrid(double v) =>
        ((v * dpr) - (v * dpr).roundToDouble()).abs() < 1e-9;
    String r(Rect b) => '${b.left},${b.top} ${b.width}x${b.height}';

    test('place() bounds are whole physical pixels on odd work areas', () {
      final s = WorkspacesPanelSurface();
      for (final rect in const [
        Rect.fromLTWH(0, 0, 3440 / dpr, 1440 / dpr),
        Rect.fromLTWH(0, 32, 3440 / dpr, 1408 / dpr),
        Rect.fromLTWH(1280, 0, 2293.5, 959.5),
        Rect.fromLTWH(0, 0, 301, 401),
      ]) {
        final b = s.place(environment(1, rect: rect, scale: dpr))!.bounds;
        expect(
          [b.left, b.top, b.width, b.height].every(onGrid),
          isTrue,
          reason: 'bounds ${r(b)} in ${r(rect)}',
        );
        expect(
          rect.contains(b.topLeft) &&
              b.right <= rect.right + 1e-9 &&
              b.bottom <= rect.bottom + 1e-9,
          isTrue,
          reason: 'bounds ${r(b)} must stay inside ${r(rect)}',
        );
      }
    });

    // Corners: the edge is a ring of two anti-aliased fills (outer edge
    // tone, 2 px, inner surface with a concentric radius). A hairline
    // (width 0) on the curve is the 1 px staircase seen at 1.5x.
    for (final dark in [true, false]) {
      testWidgets(
        '${dark ? 'dark' : 'light'}: corner ring of two anti-aliased fills, no hairline',
        (tester) async {
          final h = Harness(
            tester,
            size: const Size(3440 / dpr, 1440 / dpr),
            dpr: dpr,
            theme: ShellThemeData(
              colors: dark ? ShellColorScheme.dark : ShellColorScheme.light,
            ),
          );
          await h.mount();
          h.controller.reveal(1);
          await h.settle();
          final outer = tester.widget<Material>(panel);
          final ring = tester.widget<Padding>(
            find.descendant(of: panel, matching: find.byType(Padding)).first,
          );
          final inner = tester.widget<Material>(
            find
                .descendant(
                  of: find.byWidget(ring),
                  matching: find.byType(Material),
                )
                .first,
          );
          expect(ring.padding, const EdgeInsets.all(2));
          expect(outer.clipBehavior, Clip.antiAlias);
          expect(inner.clipBehavior, Clip.antiAlias);
          final outerShape = outer.shape! as RoundedRectangleBorder;
          final innerShape = inner.shape! as RoundedRectangleBorder;
          expect(outerShape.side, BorderSide.none);
          expect(innerShape.side, BorderSide.none);
          final r = (outerShape.borderRadius as BorderRadius).topLeft.x;
          expect((innerShape.borderRadius as BorderRadius).topLeft.x, r - 2);
          expect(r % 2, 0);
          for (final m in tester.widgetList<Material>(
            find.descendant(of: panel, matching: find.byType(Material)),
          )) {
            final side = switch (m.shape) {
              final OutlinedBorder s => s.side,
              _ => BorderSide.none,
            };
            expect(
              side.style == BorderStyle.solid && side.width == 0,
              isFalse,
              reason: 'hairline in the panel',
            );
          }
          final colors = WorkspacesPanelColors.of(
            tester.element(find.byWidget(inner)),
          );
          expect(outer.color, colors.edge);
          expect(inner.color, colors.surface);
          expect(colors.edge.a, 1, reason: 'opaque edge');
          final x = colors.edge.computeLuminance(),
              y = colors.surface.computeLuminance();
          final contrast = (math.max(x, y) + .05) / (math.min(x, y) + .05);
          expect(contrast, greaterThanOrEqualTo(3), reason: 'edge vs surface');
        },
      );
    }

    testWidgets(
      'a press in the 8 px margin is outside the panel and closes it',
      (tester) async {
        final h = Harness(
          tester,
          size: const Size(3440 / dpr, 1440 / dpr),
          dpr: dpr,
        );
        await h.mount();
        h.controller.reveal(1);
        await h.settle();
        final card = tester.getRect(panel);
        await tester.tapAt(Offset(card.right + 4, card.top + 40));
        await h.settle();
        expect(panel, findsNothing);
        expect(h.inputRegions, isEmpty);
      },
    );

    for (final dark in [true, false]) {
      for (final state in [
        'normal',
        'busy',
        'refused',
        'blocked',
        'large_text',
      ]) {
        testWidgets(
          '${dark ? 'dark' : 'light'} $state: geometry, borders, radii, fonts and margin fit the grid',
          (tester) async {
            final h = Harness(
              tester,
              size: const Size(3440 / dpr, 1440 / dpr),
              dpr: dpr,
              textScale: state == 'large_text' ? 1.6 : 1,
              theme: ShellThemeData(
                colors: dark ? ShellColorScheme.dark : ShellColorScheme.light,
              ),
            );
            await h.mount();
            switch (state) {
              case 'normal':
                h.controller.notice('Workspace added. Now 5.');
              case 'busy':
                h.controller
                  ..busy = true
                  ..notice('Adding workspace…');
              case 'refused':
                h.controller.notice(
                  'Add workspace: Super+T is already used by kitty. Nothing was changed.',
                );
            }
            h.controller.reveal(1);
            await h.settle();
            expect(panel, findsOneWidget);
            expect(MediaQuery.devicePixelRatioOf(tester.element(panel)), dpr);

            // 8 px margin (12 screen px) to the screen edge; clicks there are
            // outside the panel's input region.
            final card = tester.getRect(panel);
            expect(card.right, closeTo(3440 / dpr - 8, 1e-9));
            expect(card.top, closeTo(8, 1e-9));
            expect(h.inputRegions.single, card);

            // Control outlines are exactly 2 screen pixels (the active chip's
            // emphasis ring and the focus ring are 2 logical px = 3 screen px).
            for (final key in [
              'workspaces-remove',
              'workspaces-add',
              'workspace-2',
              'workspace-3',
              'workspace-4',
            ]) {
              final button = tester.widget<ButtonStyleButton>(
                find.byKey(ValueKey(key)),
              );
              final width = button.style?.side
                  ?.resolve(const <WidgetState>{})
                  ?.width;
              if (key == 'workspaces-add' && width == null) {
                continue; // accent already 3:1
              }
              expect(width! * dpr, closeTo(2, 1e-9), reason: '$key outline');
            }
            final bad = <String>[];
            final view = find.byType(WorkspacesSurfaceView);
            Iterable<T> all<T extends Widget>() => tester.widgetList<T>(
              find.descendant(of: view, matching: find.byType(T)),
            );

            for (final key in [
              'workspaces-panel',
              'workspaces-close',
              'workspaces-add',
              'workspaces-remove',
              'workspace-1',
              'workspace-2',
              'workspace-3',
              'workspace-4',
            ]) {
              final b = tester.getRect(find.byKey(ValueKey(key)));
              if (![b.left, b.top, b.width, b.height].every(onGrid)) {
                bad.add('rect $key ${r(b)}');
              }
            }
            void side(String where, BorderSide? s) {
              if (s == null || s.style == BorderStyle.none) return;
              if (!(s.width == 0 || onGrid(s.width))) {
                bad.add('$where border width ${s.width}');
              }
              if (s.color.a < 1) {
                bad.add('$where border alpha ${s.color.a.toStringAsFixed(2)}');
              }
            }

            void radius(String where, BorderRadiusGeometry? g) {
              if (g is! BorderRadius) return;
              for (final c in [
                g.topLeft,
                g.topRight,
                g.bottomLeft,
                g.bottomRight,
              ]) {
                if (c.x % 2 != 0 || c.y % 2 != 0) {
                  bad.add('$where radius ${c.x}');
                }
              }
            }

            void shape(String where, ShapeBorder? s) {
              if (s is RoundedRectangleBorder) {
                side(where, s.side);
                radius(where, s.borderRadius);
              } else if (s is OutlinedBorder) {
                side(where, s.side);
              }
            }

            for (final m in all<Material>()) {
              shape('Material', m.shape);
              radius('Material', m.borderRadius);
            }
            for (final d in all<DecoratedBox>()) {
              final dec = d.decoration;
              if (dec is! BoxDecoration) continue;
              radius('BoxDecoration', dec.borderRadius);
              if (dec.border case final Border b) {
                for (final s in [b.top, b.left, b.right, b.bottom]) {
                  side('BoxDecoration', s);
                }
              }
              for (final sh in dec.boxShadow ?? const <BoxShadow>[]) {
                final reach =
                    sh.blurRadius + sh.spreadRadius + sh.offset.distance;
                if (sh.blurRadius > 6 || reach > 8) {
                  bad.add('shadow blur ${sh.blurRadius} reach $reach');
                }
              }
            }
            const states = [
              <WidgetState>{},
              {WidgetState.focused},
              {WidgetState.selected},
              {WidgetState.hovered},
              {WidgetState.pressed},
            ];
            for (final b in all<ButtonStyleButton>()) {
              final style = b.style;
              if (style == null) continue;
              for (final st in states) {
                side('button ${b.key}', style.side?.resolve(st));
                shape('button ${b.key}', style.shape?.resolve(st));
              }
            }
            for (final p in all<Padding>()) {
              final e = p.padding.resolve(TextDirection.ltr);
              if (![e.left, e.top, e.right, e.bottom].every(onGrid)) {
                bad.add('padding $e');
              }
            }
            for (final b in all<SizedBox>()) {
              for (final v in [b.width, b.height]) {
                if (v != null && v.isFinite && !onGrid(v)) {
                  bad.add('SizedBox $v');
                }
              }
            }
            for (final t in all<RichText>()) {
              t.text.visitChildren((span) {
                final size = span.style?.fontSize;
                if (size != null && size != size.roundToDouble()) {
                  bad.add('fontSize $size');
                }
                return true;
              });
            }
            expect(bad, isEmpty, reason: bad.toSet().join('\n'));
          },
        );
      }
    }
  });
}

class _FakeContext extends Fake implements BuildContext {}

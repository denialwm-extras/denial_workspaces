import 'package:denial_flutter_sdk/models.dart';
import 'package:denial_flutter_sdk/settings.dart';
import 'package:licorice_workspaces/licorice_workspaces.dart';
import 'package:licorice_workspaces/src/old_names.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

const panelOpt = 'licorice_workspaces.shortcut.toggle_panel';
const addOpt = 'licorice_workspaces.shortcut.add';
const removeOpt = 'licorice_workspaces.shortcut.remove';

/// The real ShortcutConfigurationController and ShellSettingsController of
/// the installed SDK, over a fake deniald list and an in-memory settings
/// store, driven through the production adapters.
class Rig {
  Rig({
    List<DenialShortcutBinding> shortcuts = const [],
    Map<String, Object> options = const {},
    bool gated = false,
  }) : bridge = FakeBridge(shortcuts: shortcuts) {
    final settings = const ShellSettings().copyWith(
      plugins: ShellPluginSettings(values: options),
    );
    store = gated ? GatedStore(settings) : MemoryStore(settings);
  }

  final FakeBridge bridge;
  late final MemoryStore store;
  late final ProviderContainer container;
  final notices = <(String, bool)>[];
  late final sync = ShortcutSync(
    fields: shortcutFields,
    onNotice: (message, {required refused}) => notices.add((message, refused)),
  );

  Future<void> start() async {
    container = shellContainer(store, bridge);
    container.read(shellSettingsProvider);
    sync.attach(this, container);
    addTearDown(() => sync.detach(this));
    await settle();
  }

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await sync.schedule();
    }
  }

  Object? option(String id) =>
      container.read(shellSettingsProvider).plugins.values[id];

  Future<void> set(String id, String value) async {
    container.read(shellSettingsProvider.notifier).setPluginOption(id, value);
    await settle();
  }

  List<String> boundTo(String actionId) => [
    for (final b in bridge.shortcuts)
      if (b.target case DenialShortcutPluginActionTarget(:final id)
          when id == actionId)
        b.shortcut,
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('start: the binding in force is shown; no option is created for none; nothing written', () async {
    final r = Rig(shortcuts: [pluginBinding('Super+W', panelActionId)]);
    await r.start();
    expect(r.option(panelOpt), 'Super+W');
    expect(r.option(addOpt), isNull);
    expect(r.option(removeOpt), isNull);
    expect(r.bridge.writes, isEmpty);
    expect(r.bridge.validations, isEmpty);
    expect(r.sync.managed, {
      panelActionId: 'Super+W',
      addActionId: '',
      removeActionId: '',
    });
  });

  test('option → validate → add (canonical), then change → update the same binding', () async {
    final r = Rig();
    await r.start();
    await r.set(addOpt, 'super+n');
    expect(r.bridge.validations, ['super+n']);
    expect(r.bridge.writes, ['add Super+N']);
    expect(r.option(addOpt), 'Super+N');
    expect(r.boundTo(addActionId), ['Super+N']);
    expect(r.notices.last, ('Add workspace: shortcut set to Super+N.', false));

    await r.set(addOpt, 'Super+M');
    expect(r.bridge.writes, ['add Super+N', 'update Super+N -> Super+M']);
    expect(r.boundTo(addActionId), [
      'Super+M',
    ], reason: 'updated, not duplicated');
    expect(r.option(addOpt), 'Super+M');
  });

  test(
    'existing bindings of the same action are adopted, never duplicated',
    () async {
      final r = Rig(
        shortcuts: [
          pluginBinding('Super+W', panelActionId),
          pluginBinding('Super+P', panelActionId),
        ],
      );
      await r.start();
      expect(r.option(panelOpt), 'Super+W');
      await r.set(panelOpt, 'Super+P'); // already bound to this action
      expect(r.option(panelOpt), 'Super+P');
      await r.set(panelOpt, 'super+w'); // conflict with the same action
      expect(r.option(panelOpt), 'Super+W');
      await r.set(panelOpt, ' Super+W ');
      expect(r.option(panelOpt), 'Super+W');
      expect(r.bridge.writes, isEmpty);
      expect(r.boundTo(panelActionId), ['Super+W', 'Super+P']);
    },
  );

  test('shortcuts set up as denial_workspaces move to the new names', () async {
    final r = Rig(
      shortcuts: [
        pluginBinding('Super+W', 'denial_workspaces.toggle_panel'),
        pluginBinding('Super+N', 'denial_workspaces.add'),
        pluginBinding('Super+Q', 'denial_workspaces.gone'),
        spawnBinding('Super+T', 'kitty'),
      ],
      // Shown in Settings by the old plugin. The keys themselves decide.
      options: {'denial_workspaces.shortcut.add': 'Super+N'},
    );
    r.bridge.listed = false;
    await r.start();
    final names = OldNames(r.container);
    addTearDown(names.close);
    await r.settle();
    expect(r.bridge.writes, isEmpty, reason: 'Denial does not list them yet');

    r.bridge
      ..listed = true
      ..external(r.bridge.shortcuts);
    await r.settle();
    expect(r.boundTo(panelActionId), ['Super+W']);
    expect(r.boundTo(addActionId), ['Super+N']);
    expect(r.option(panelOpt), 'Super+W');
    expect(r.option(addOpt), 'Super+N');
    // Not one of the actions: left as it is.
    expect(r.boundTo('denial_workspaces.gone'), ['Super+Q']);
    expect(r.bridge.shortcuts, hasLength(4));
  });

  test('conflict with another command or action is refused: nothing written, option reverted, reason shown', () async {
    final r = Rig(
      shortcuts: [
        pluginBinding('Super+W', panelActionId),
        pluginBinding('Super+N', addActionId),
        spawnBinding('Super+T', 'kitty'),
      ],
    );
    await r.start();
    final before = r.bridge.revision;
    await r.set(panelOpt, 'super+t');
    expect(r.bridge.writes, isEmpty);
    expect(r.bridge.revision, before);
    expect(r.option(panelOpt), 'Super+W');
    expect(r.notices.last.$1, contains('"Super+T" is already used by kitty'));
    expect(r.notices.last.$2, isTrue);

    await r.set(panelOpt, 'Super+N');
    expect(r.bridge.writes, isEmpty);
    expect(r.option(panelOpt), 'Super+W');
    expect(r.notices.last.$1, contains('already used by Add workspace'));
    expect(r.boundTo(addActionId), ['Super+N']);
  });

  test('invalid text is refused without writing', () async {
    final r = Rig();
    await r.start();
    await r.set(removeOpt, 'Super+');
    expect(r.bridge.writes, isEmpty);
    expect(r.option(removeOpt), '');
    expect(r.notices.last.$1, contains('"Super+" is not a valid shortcut'));
    expect(r.notices.last.$2, isTrue);
  });

  test('empty option removes only the binding the plugin shows; other bindings stay', () async {
    final r = Rig(
      shortcuts: [
        pluginBinding('Super+W', panelActionId),
        pluginBinding('Super+P', panelActionId),
        pluginBinding('Super+N', addActionId),
        spawnBinding('Super+T', 'kitty'),
      ],
    );
    await r.start();
    await r.set(panelOpt, '');
    expect(r.bridge.writes, ['remove Super+W']);
    expect(r.boundTo(panelActionId), ['Super+P']);
    expect(r.boundTo(addActionId), ['Super+N']);
    expect(r.bridge.shortcuts.map((b) => b.shortcut), [
      'Super+P',
      'Super+N',
      'Super+T',
    ]);
    // Super+P still opens the panel, so the option says so instead of
    // pretending there is none; it was not the plugin's to remove.
    expect(r.option(panelOpt), 'Super+P');
    expect(r.notices.last.$1, contains('Super+W removed'));
    expect(
      r.notices.last.$1,
      contains('Still bound in Settings → Shortcuts: Super+P'),
    );
    await r.settle();
    expect(r.bridge.writes, ['remove Super+W']);
    // Emptying again is a new, explicit request for the binding now shown.
    await r.set(panelOpt, '');
    expect(r.bridge.writes, ['remove Super+W', 'remove Super+P']);
    expect(r.option(panelOpt), '');
    expect(r.boundTo(addActionId), ['Super+N']);
    expect(r.bridge.shortcuts.map((b) => b.shortcut), ['Super+N', 'Super+T']);
  });

  test('empty option with no binding writes nothing', () async {
    final r = Rig();
    await r.start();
    await r.set(addOpt, '');
    expect(r.bridge.writes, isEmpty);
    expect(r.bridge.validations, isEmpty);
  });

  test('nothing is decided or written before settings finish loading; then the native list wins', () async {
    final r = Rig(gated: true, options: {panelOpt: 'Super+K'});
    await r.start();
    expect(r.store.writes, isEmpty);
    expect(r.bridge.validations, isEmpty);
    expect(r.bridge.writes, isEmpty);
    expect(r.sync.managed, isEmpty);
    (r.store as GatedStore).gate.complete();
    await r.settle();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(
      r.bridge.writes,
      isEmpty,
      reason: 'a stale option never creates a binding',
    );
    expect(r.option(panelOpt), '');
  });

  test('a change made in Settings → Shortcuts is shown in the option, without writing', () async {
    final r = Rig(shortcuts: [pluginBinding('Super+W', panelActionId)]);
    await r.start();
    r.bridge.external([pluginBinding('Super+Q', panelActionId)]);
    await r.settle();
    expect(r.option(panelOpt), 'Super+Q');
    r.bridge.external(const []);
    await r.settle();
    expect(r.option(panelOpt), '');
    expect(r.bridge.writes, isEmpty);
  });

  test('an unpushed external change is read before acting: update, not a second binding', () async {
    final r = Rig(shortcuts: [pluginBinding('Super+W', panelActionId)]);
    await r.start();
    r.bridge.external([pluginBinding('Super+Q', panelActionId)], push: false);
    await r.set(panelOpt, 'Super+Z');
    expect(r.bridge.writes, ['update Super+Q -> Super+Z']);
    expect(r.boundTo(panelActionId), ['Super+Z']);
  });

  test('detach stops the sync', () async {
    final r = Rig();
    await r.start();
    r.sync.detach(r);
    r.container
        .read(shellSettingsProvider.notifier)
        .setPluginOption(addOpt, 'Super+N');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(r.bridge.validations, isEmpty);
    expect(r.bridge.writes, isEmpty);
  });
}

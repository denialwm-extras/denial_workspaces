import 'package:denial_flutter_sdk/models.dart';
import 'package:denial_flutter_sdk/settings.dart';
import 'package:licorice_workspaces/licorice_workspaces.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

/// Host whose request fails: the controller's "Could not …" path.
class _FailingHost extends FakeHost {
  @override
  void requestCount(int count) => throw StateError('compositor gone');
}

/// Bridge whose writes fail after validation: the sync's "could not …" path.
class _FailingBridge extends FakeBridge {
  _FailingBridge({super.shortcuts});
  @override
  Future<DenialShortcutConfiguration> addShortcut({
    required int expectedRevision,
    required DenialShortcutBinding shortcut,
  }) => throw StateError('deniald refused');
  @override
  Future<DenialShortcutConfiguration> removeShortcut({
    required int expectedRevision,
    required String shortcut,
  }) => throw StateError('deniald refused');
}

/// Every message the controller emits, produced by the real code.
Future<Map<String, (String, bool)>> controllerMessages() async {
  final out = <String, (String, bool)>{};
  Future<void> capture(
    String name,
    FakeHost host,
    bool add, {
    bool? confirm,
    String? busyName,
  }) async {
    final c = WorkspacesPanelController(limits: (minimum: 2, maximum: 9));
    c.register(#a, monitorId: 1, main: true, host: host);
    final run = c.run(add);
    if (busyName != null) out[busyName] = (c.message, c.busy);
    if (confirm == true) host.confirm();
    if (confirm == false) host.pending!.complete(false);
    await run;
    out[name] = (c.message, c.busy);
  }

  await capture(
    'added',
    FakeHost(count: 4),
    true,
    confirm: true,
    busyName: 'adding',
  );
  await capture(
    'removed',
    FakeHost(count: 4),
    false,
    confirm: true,
    busyName: 'removing',
  );
  await capture('not confirmed', FakeHost(count: 4), true, confirm: false);
  await capture('at maximum', FakeHost(count: 9), true);
  await capture('at minimum', FakeHost(count: 2), false);
  await capture(
    'occupied',
    FakeHost(count: 4)
      ..occupied = {
        1: {4},
      },
    false,
  );
  await capture('turned off', FakeHost(enabled: false), true);
  await capture('could not change', _FailingHost(), true);
  return out;
}

/// Every message the shortcut sync emits, produced by the real code.
Future<Map<String, (String, bool)>> syncMessages() async {
  final out = <String, (String, bool)>{};
  Future<void> capture(
    String name,
    FakeBridge bridge,
    String optionId,
    String value,
  ) async {
    String? last;
    final sync = ShortcutSync(
      fields: shortcutFields,
      onNotice: (message, {required refused}) => last = message,
    );
    final container = shellContainer(
      MemoryStore(const ShellSettings()),
      bridge,
    );
    container.read(shellSettingsProvider);
    final owner = Object();
    sync.attach(owner, container);
    addTearDown(() => sync.detach(owner));
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await sync.schedule();
      }
    }

    await settle();
    container
        .read(shellSettingsProvider.notifier)
        .setPluginOption(optionId, value);
    await settle();
    out[name] = (last ?? '(no message)', false);
  }

  final addOpt = shortcutFields[1].optionId;
  final removeOpt = shortcutFields[2].optionId;
  await capture('shortcut set', FakeBridge(), addOpt, 'super+n');
  await capture(
    'shortcut removed',
    FakeBridge(shortcuts: [pluginBinding('Super+N', addActionId)]),
    addOpt,
    '',
  );
  await capture(
    'shortcut conflict',
    FakeBridge(shortcuts: [spawnBinding('Super+T', 'foot')]),
    addOpt,
    'Super+T',
  );
  await capture('shortcut invalid', FakeBridge(), removeOpt, 'Super+Nope');
  await capture('could not save', _FailingBridge(), addOpt, 'Super+N');
  await capture(
    'could not remove',
    _FailingBridge(shortcuts: [pluginBinding('Super+N', addActionId)]),
    addOpt,
    '',
  );
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('every emitted message keeps the tone (icon) the panel shows', () async {
    const expected = {
      'adding': MessageTone.busy,
      'removing': MessageTone.busy,
      'added': MessageTone.success,
      'removed': MessageTone.success,
      'not confirmed': MessageTone.warning,
      'at maximum': MessageTone.warning,
      'at minimum': MessageTone.warning,
      'occupied': MessageTone.warning,
      'turned off': MessageTone.warning,
      'could not change': MessageTone.error,
      'shortcut set': MessageTone.success,
      'shortcut removed': MessageTone.success,
      'shortcut conflict': MessageTone.warning,
      'shortcut invalid': MessageTone.warning,
      'could not save': MessageTone.warning,
      'could not remove': MessageTone.warning,
    };
    final messages = {...await controllerMessages(), ...await syncMessages()};
    expect(messages.keys.toSet(), expected.keys.toSet());
    for (final MapEntry(key: name, value: (message, busy))
        in messages.entries) {
      expect(message, isNot('(no message)'), reason: name);
      expect(
        messageToneOf(message, busy: busy),
        expected[name],
        reason: '$name: "$message"',
      );
    }
    // The empty line falls back to the hint, shown as info.
    expect(messageToneOf('', busy: false), MessageTone.info);
  });
}

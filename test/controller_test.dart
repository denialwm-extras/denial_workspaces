import 'package:denial_flutter_sdk/actions.dart';
import 'package:licorice_workspaces/licorice_workspaces.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

WorkspacesPanelController controller() =>
    WorkspacesPanelController(limits: (minimum: 2, maximum: 9));

void main() {
  test(
    'toggle opens and closes on the requested monitor, falling back to main',
    () {
      final c = controller();
      final host = FakeHost();
      c.register(#a, monitorId: 1, main: true, host: host);
      c.register(#b, monitorId: 2, main: false, host: host);
      c.toggle(2);
      expect([c.showsOn(1), c.showsOn(2)], [false, true]);
      c.toggle(2);
      expect([c.showsOn(1), c.showsOn(2)], [false, false]);
      c.toggle(99); // unknown monitor: main output
      expect([c.showsOn(1), c.showsOn(2)], [true, false]);
      c.close();
      expect(c.open, isFalse);
    },
  );

  test('add asks for live+1 once and reports the confirmed count', () async {
    final c = controller();
    final host = FakeHost(count: 4);
    c.register(#a, monitorId: 1, main: true, host: host);
    final run = c.run(true);
    expect(c.busy, isTrue);
    expect(host.requests, [5]);
    host.confirm();
    await run;
    expect(c.busy, isFalse);
    expect(c.message, 'Workspace added. Now 5.');
  });

  test(
    'repeats while pending are ignored; close keeps the lock; no queue',
    () async {
      final c = controller();
      final host = FakeHost(count: 4);
      c.register(#a, monitorId: 1, main: true, host: host);
      c.reveal(1);
      final run = c.run(true);
      await c.run(true);
      await c.run(false);
      c.close();
      expect(c.busy, isTrue);
      c.reveal(1);
      expect(c.availability(host.read()).canAdd, isFalse);
      host.confirm();
      await run;
      expect(host.requests, [5]);
    },
  );

  test(
    'remove refuses when the last workspace has windows on any monitor',
    () async {
      final c = controller();
      final host = FakeHost(count: 4)
        ..occupied = {
          1: {1},
          2: {4},
        };
      c.register(#a, monitorId: 1, main: true, host: host);
      await c.run(false);
      expect(host.requests, isEmpty);
      expect(c.message, contains('Workspace 4 has windows'));
      expect(c.message, contains('Nothing was changed'));
    },
  );

  test('limits: no add at 9, no remove at 2', () async {
    final c = controller();
    final high = FakeHost(count: 9);
    c.register(#a, monitorId: 1, main: true, host: high);
    await c.run(true);
    expect(high.requests, isEmpty);
    expect(c.message, contains('maximum of 9'));
    c.unregister(#a);
    final low = FakeHost(count: 2);
    c.register(#b, monitorId: 1, main: true, host: low);
    await c.run(false);
    expect(low.requests, isEmpty);
    expect(c.message, contains('minimum of 2'));
  });

  test('unconfirmed result: message, unlock, then blocked until synced, never retried', () async {
    final c = controller();
    final host = FakeHost(count: 4);
    c.register(#a, monitorId: 1, main: true, host: host);
    final run = c.run(false);
    host.pending!.complete(false); // timeout path
    await run;
    expect(c.message, startsWith('Not confirmed yet'));
    expect(host.requests, [3]);
    // settings say 3, compositor still 4: everything stays disabled
    final a = c.availability(host.read());
    expect(a.canAdd || a.canRemove, isFalse);
    await c.run(false);
    expect(host.requests, [3]);
    host.live = 3; // compositor catches up
    expect(c.availability(host.read()).canRemove, isTrue);
  });

  test('disabled workspaces and missing host refuse without calls', () async {
    final c = controller();
    await c.run(true, revealPanel: true);
    expect(c.open, isTrue);
    expect(c.message, contains('not ready'));
    final host = FakeHost(enabled: false);
    c.register(#a, monitorId: 1, main: true, host: host);
    await c.run(true);
    expect(host.requests, isEmpty);
    expect(c.message, contains('turned off'));
  });

  test('actions keep persisted IDs; toggle never mutates; add/remove reveal feedback', () async {
    final c = controller();
    final host = FakeHost(count: 4);
    c.register(#a, monitorId: 1, main: true, host: host);
    final toggle = WorkspacesPanelAction(controller: c);
    final add = WorkspacesAddAction(controller: c);
    final remove = WorkspacesRemoveAction(controller: c);
    expect(
      [toggle.id, add.id, remove.id],
      [
        'licorice_workspaces.toggle_panel',
        'licorice_workspaces.add',
        'licorice_workspaces.remove',
      ],
    );
    final context = ShellActionContext(services: FakeServices(), monitorId: 1);
    toggle.invoke(context);
    expect(c.open, isTrue);
    toggle.invoke(context);
    expect(c.open, isFalse);
    expect(host.requests, isEmpty);
    final pending = add.invoke(context);
    expect(c.open, isTrue);
    host.confirm();
    await pending;
    expect(host.requests, [5]);
    final removing = remove.invoke(context); // 5 is empty -> request 4
    expect(host.requests, [5, 4]);
    host.confirm();
    await removing;
    expect(c.message, 'Workspace removed. Now 4.');
  });
}

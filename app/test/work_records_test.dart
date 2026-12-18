// Work records from `work feed`: how a pane finds its record, and when the
// phone asks the machine.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:herdr_mobile/data/host/host_link.dart';
import 'package:herdr_mobile/data/models/herdr_models.dart' as h;
import 'package:herdr_mobile/data/models/machine_profile.dart';
import 'package:herdr_mobile/data/models/herdr_models.dart';
import 'package:herdr_mobile/data/models/work_record.dart';
import 'package:herdr_mobile/data/repositories/attention_set.dart';
import 'package:herdr_mobile/ui/core/kit.dart';
import 'package:herdr_mobile/ui/features/agents/reply_chips.dart';
import 'package:herdr_mobile/ui/features/work/work_views.dart';
import 'package:herdr_mobile/ui/shell/home_shell.dart';
import 'package:provider/provider.dart';

import 'support/shot.dart' show loadAppFonts;
import 'ui/ui_harness.dart';

WorkRecord _rec(
  String slug,
  String? worktree, {
  String updated = '2026-12-15T10:00:00+0000',
  Map<String, Object?> extra = const {},
}) => WorkRecord.tryParse({'slug': slug, 'worktree': worktree, 'updated': updated, ...extra})!;

Map<String, Object?> _feedRecord(String worktree) => {
  'slug': 'app--feat-x',
  'title': 'Export as CSV',
  'status': 'active',
  'branch': 'feat/x',
  'worktree': worktree,
  'pr': {'number': 412, 'state': 'open', 'ci': 'running', 'checked_at': '2026-12-15T10:00:00+0000'},
  'progress': {
    'phase': 2,
    'phases': 4,
    'phase_name': '2. Build',
    'done': 5,
    'total': 9,
    'first_open': '2.4 Stream rows',
    'grid': ['222', '2110', '00', '0'],
  },
};

void main() {
  group('a lane at work, as the desktop counts it', () {
    h.Pane pane(String cwd, h.AgentStatus status) => h.Pane(
      id: 'w:p',
      workspaceId: 'w',
      tabId: 't',
      focused: false,
      cwd: cwd,
      title: '',
      agent: 'claude',
      status: status,
    );
    WorkLane lane(String state, {String status = 'active'}) => (
      id: '2',
      name: 'Ui',
      state: state,
      record: _rec('lane', '/w/lane', extra: {'status': status}),
      waits: const [],
    );

    test('a live lane counts while its session works, not once it stopped', () {
      final l = lane('reviewing');
      expect(laneSession(l, [pane('/w/lane/app', h.AgentStatus.idle)]), h.AgentStatus.idle);
      expect(laneAtWork(l, h.AgentStatus.idle), isFalse);
      expect(laneAtWork(l, h.AgentStatus.working), isTrue);
    });

    test('a lane with no session here counts by its state', () {
      expect(laneSession(lane('running'), [pane('/elsewhere', h.AgentStatus.working)]), isNull);
      expect(laneAtWork(lane('running'), null), isTrue);
      expect(laneAtWork(lane('merged'), null), isFalse);
    });

    test('a blocked lane record waits on the person unless its session works', () {
      final l = lane('running', status: 'blocked');
      expect(laneSession(l, [pane('/w/lane', h.AgentStatus.idle)]), h.AgentStatus.blocked);
      expect(laneSession(l, const []), h.AgentStatus.blocked);
      expect(laneSession(l, [pane('/w/lane', h.AgentStatus.working)]), h.AgentStatus.working);
    });
  });

  testWidgets('short plans stay grouped even across empty phases', (tester) async {
    for (final sizes in [
      [1],
      [2],
      [3],
      [1, 0, 2],
      [1, 1, 1],
    ]) {
      final total = sizes.reduce((a, b) => a + b);
      final progress = WorkProgress(
        phase: 1,
        phases: sizes.length,
        done: 0,
        total: total,
        grid: [for (final n in sizes) List.filled(n, WorkMark.open)],
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Center(child: WorkBar(progress: progress)),
        ),
      );
      final bar = find.byType(WorkBar);
      final marks = find.descendant(of: bar, matching: find.byType(ColoredBox));
      expect(marks, findsNWidgets(total));
      expect(tester.getTopLeft(marks.first).dx, tester.getTopLeft(bar).dx);
      expect(tester.getTopRight(marks.last).dx - tester.getTopLeft(marks.first).dx, lessThanOrEqualTo(44));
    }
  });

  testWidgets('a narrow ruler fits many phases and a dense task list', (tester) async {
    for (final grid in [
      List.filled(14, List.filled(5, WorkMark.open)),
      List.filled(20, List.filled(10, WorkMark.open)),
      List.filled(40, [WorkMark.open]),
      [List.filled(400, WorkMark.open)],
    ]) {
      final progress = WorkProgress(
        phase: 1,
        phases: grid.length,
        done: 0,
        total: grid.expand((p) => p).length,
        grid: grid,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Center(
            child: SizedBox(width: 240, child: WorkBar(progress: progress)),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final n = grid.first.length;
      if (grid.length > 1 && n > 1) {
        final marks = find.descendant(of: find.byType(WorkBar), matching: find.byType(ColoredBox));
        double gapBefore(int i) => tester.getTopLeft(marks.at(i)).dx - tester.getTopRight(marks.at(i - 1)).dx;
        expect(gapBefore(n), greaterThan(2 * gapBefore(1)));
      }
    }
  });

  group('a pane finds the record of its worktree', () {
    test('the longest worktree holding the folder wins', () {
      final recs = [_rec('repo', '/src/app'), _rec('feature', '/src/app/.wt/feat-x'), _rec('other', '/src/apple')];
      expect(workRecordFor(recs, '/src/app/.wt/feat-x/lib')?.slug, 'feature');
      expect(workRecordFor(recs, '/src/app/lib')?.slug, 'repo');
      expect(workRecordFor(recs, '/src/app')?.slug, 'repo');
      expect(workRecordFor(recs, '/src/apple-pie'), isNull, reason: 'a prefix of the name is not a folder');
      expect(workRecordFor(recs, null), isNull);
      expect(workRecordFor([_rec('none', null)], '/src'), isNull);
    });

    test('a label names the record before the folder; a lead is its record outside any', () {
      Map<String, Object?> lead(String t) => {
        'lead': {'terminal': t},
      };
      final recs = [
        _rec('main', '/src/app'),
        _rec('led', '/src/app.feat-x', extra: lead('t69')),
        _rec('over', '/src/app.old', extra: {'status': 'done', ...lead('t70')}),
      ];
      expect(
        workRecordFor(recs, '/src/app', paneId: 't69', slug: 'led')?.slug,
        'led',
        reason: 'resumed outside its worktree',
      );
      expect(workRecordFor(recs, '/home', paneId: 't69')?.slug, 'led', reason: 'no label, no worktree: the lead');
      expect(
        workRecordFor(recs, '/src/app', paneId: 't69')?.slug,
        'main',
        reason: 'a reused id never beats the folder',
      );
      expect(workRecordFor(recs, '/src/app', slug: 'gone')?.slug, 'main', reason: 'a label naming no record');
      expect(workRecordFor(recs, '/src/app', paneId: 't70')?.slug, 'main', reason: 'done work leads nothing');
      expect(workRecordFor(recs, '/src/app', paneId: 't1')?.slug, 'main');
    });

    test('Windows and WSL spellings of one folder match', () {
      final recs = [_rec('win', r'C:\Src\App\')];
      expect(workRecordFor(recs, '/mnt/c/src/app/lib')?.slug, 'win');
      expect(workRecordFor(recs, 'c:/SRC/app')?.slug, 'win');
      expect(normWorkPath('/home/u/Src/'), '/home/u/Src', reason: 'a Linux path keeps its case');
    });

    test('on a tie the newer record wins', () {
      final recs = [
        _rec('old', '/src/app', updated: '2026-12-14T10:00:00+0000'),
        _rec('new', '/src/app', updated: '2026-12-15T10:00:00+0000'),
      ];
      expect(workRecordFor(recs, '/src/app')?.slug, 'new');
    });
  });

  test('progress names the current task and counts what is verified', () {
    final p = WorkRecord.tryParse(_feedRecord('/src/app'))!.progress!;
    expect(p.phaseTitle, 'Build');
    expect(p.current, (1, 3));
    expect(p.verified, 4);
    expect(
      WorkProgress.tryParse({
        'grid': ['22', '11'],
      })!.current,
      isNull,
    );
  });

  test('code spans show as plain words, as on the desktop', () {
    final r = WorkRecord.tryParse({
      'slug': 's',
      'title': '`t`',
      'next': 'see `work gc`',
      'progress': {'phase_name': '1. `a`', 'first_open': '`f`'},
      'phases': [
        {
          'id': '1',
          'name': '1. `a`',
          'tasks': [
            {'id': '1.1', 'text': 'run `\$C/e2e/x` and ``y``'},
          ],
        },
      ],
    })!;
    expect(
      [
        r.title,
        r.next,
        r.summary,
        r.progress!.phaseName,
        r.progress!.firstOpen,
        r.phases[0].name,
        r.phases[0].tasks[0].text,
      ],
      ['t', 'see work gc', '', '1. a', 'f', '1. a', r'run $C/e2e/x and y'],
    );
  });

  test('the task number appears once without cutting a longer number', () {
    expect(const WorkTask(id: '1.1', text: '1.1 Sign in').title, 'Sign in');
    expect(const WorkTask(id: '1.1', text: '1.10 seconds').title, '1.10 seconds');
  });

  test('a checked task with a required check stays current until it passes', () {
    for (final result in ['', 'fail', 'ok']) {
      final record = _rec(
        'x',
        '/src',
        extra: {
          'progress': {
            'grid': ['21', '0'],
          },
          'phases': [
            {
              'tasks': [
                {'checked': true, 'verify': true, 'v': 'ok'},
                {'checked': true, 'verify': true, 'v': result},
              ],
            },
            {
              'tasks': [
                {'checked': false},
              ],
            },
          ],
        },
      );
      expect(record.phases.first.done, result == 'ok' ? 2 : 1);
      expect(record.progress!.current, result == 'ok' ? (1, 0) : (0, 1));
    }
  });

  test('running drops a leading cd, done comes from the merge, else done_at', () {
    WorkRecord rec(Map<String, Object?> j) => WorkRecord.tryParse({'slug': 's', 'worktree': '/w', ...j})!;
    final cmds = rec({
      'activity': {
        'master': {
          'commands': [
            {'state': 'running', 'text': 'cd "/c/my dir" && flutter test'},
            {'state': 'running', 'text': 'cd /x', 'description': 'Change folder'},
          ],
        },
      },
    });
    expect(cmds.running, ['flutter test', 'Change folder']);
    expect(rec({'done_at': '2026-12-17T21:37:23+0000'}).doneAt, DateTime.utc(2026, 12, 17, 21, 37, 23));
    expect(
      rec({
        'done_at': '2026-12-17T21:37:23+0000',
        'pr': {'number': 1, 'merged_at': '2026-12-16T10:00:00Z'},
      }).doneAt,
      DateTime.utc(2026, 12, 16, 10),
    );
  });

  test('a PR never looked up says so, not that it has no checks', () {
    expect(ciWord(WorkPr.tryParse({'number': 26})!), 'not checked');
    expect(ciWord(WorkPr.tryParse({'number': 26, 'state': 'open', 'ci': 'none'})!), 'no checks');
  });

  test('a PR in review says what it waits on, a red or draft PR never waits for review', () {
    String w(Map<String, Object?> j) => reviewWord(WorkPr.tryParse({'number': 1, 'state': 'open', ...j})!);
    expect(w({'ci': 'pass'}), 'Waiting for review');
    expect(w({'ci': 'pass', 'review': 'approved'}), 'Approved, ready to merge');
    expect(w({'ci': 'fail', 'review': 'approved'}), 'Approved, CI failed');
    expect(w({'ci': 'pass', 'review': 'approved', 'conflict': true}), 'Approved, conflicts with its base');
    expect(w({'ci': 'pass', 'review': 'approved', 'draft': true}), 'Approved, still a draft');
    expect(w({'ci': 'pass', 'review': 'changes_requested'}), 'Changes requested');
    expect(w({'ci': 'fail'}), 'CI failed');
    expect(w({'ci': 'pass', 'conflict': true}), 'Conflicts with its base');
    expect(w({'ci': 'pass', 'draft': true}), 'Draft, not ready for review');
  });

  test('records differ only by what is shown', () {
    final a = _rec(
      'x',
      '/src',
      extra: {
        'activity': {
          'master': {
            'commands': [
              {'state': 'done', 'text': 'ls'},
            ],
          },
        },
      },
    );
    final b = _rec('x', '/src', updated: '2026-12-16T10:00:00+0000');
    final c = _rec(
      'x',
      '/src',
      extra: {
        'activity': {
          'master': {
            'commands': [
              {'state': 'running', 'text': 'pnpm test'},
            ],
          },
        },
      },
    );
    expect(a, b);
    expect(c, isNot(a));
    expect(c.running, ['pnpm test']);
    expect(WorkRecord.tryParse({'title': 'no slug'}), isNull);
  });

  test('a lead terminal is an address; hc JSON from older records names no lead', () {
    expect(
      _rec(
        'x',
        '/src',
        extra: {
          'lead': {'terminal': 't69', 'machine': 'ichi'},
        },
      ).leadTerminal,
      't69',
    );
    expect(
      _rec(
        'x',
        '/src',
        extra: {
          'lead': {'terminal': '{"address":"t69","state":"live"}'},
        },
      ).leadTerminal,
      isNull,
    );
  });

  test('a lead on another machine (lead_here false) names no pane here', () {
    WorkRecord rec(Object? here) => _rec(
      'x',
      '/src',
      extra: {
        'lead': {'terminal': 't69', 'machine': 'ichi'},
        'lead_here': ?here,
      },
    );
    expect(rec(false).leadTerminal, isNull, reason: 'a hub copy of a record whose lead runs elsewhere');
    expect(rec(true).leadTerminal, 't69');
    expect(rec(null).leadTerminal, 't69', reason: 'a feed that does not say yet keeps the lead');
  });

  test('only running subagents count, as the desktop\'s Running now', () {
    final r = _rec(
      'x',
      '/src',
      extra: {
        'activity': {
          'subagents': [
            {'state': 'running', 'type': 'Explore'},
            {'state': 'done', 'type': 'Explore'},
            {'type': 'Explore'},
          ],
        },
      },
    );
    expect(r.subagents, 1);
  });

  test('a record with phases_from shares the phases of the earlier record it names', () {
    final phases = [
      {
        'id': '1',
        'name': '1. Build',
        'tasks': [
          {'id': '1.1', 'text': 'Write it', 'checked': true},
        ],
      },
    ];
    final recs = parseWorkFeed([
      {'slug': 'base', 'phases': phases},
      {'slug': 'lane', 'phases': null, 'phases_from': 'base'},
      {'slug': 'lost', 'phases': null, 'phases_from': 'nobody'},
      'not a record',
    ]);
    expect(recs.map((r) => r.slug), ['base', 'lane', 'lost']);
    expect(recs[1], isNot(recs[2]), reason: 'the lane got the phases');
    expect(recs[1].phases.single.tasks.single.title, 'Write it');
    expect(recs[2].phases, isEmpty);
  });

  test('records read long ago say as of when, fresh ones say nothing', () {
    final now = DateTime(2026, 12, 18, 3);
    expect(asOfWord(now.subtract(const Duration(minutes: 1)), now), isNull);
    expect(asOfWord(now.subtract(const Duration(minutes: 12)), now), 'as of 12m ago');
    expect(asOfWord(null, now), isNull, reason: 'never read: there is no line to mark');
  });

  group('the fleet', () {
    late UiHarness h;

    setUp(() async {
      h = await UiHarness.create([
        (
          profile: MachineProfile(id: 'a', label: 'rei', host: 'a.example', username: 'dev'),
          snapshot: snapshotWith([
            (id: 'w1:p1', ws: 'w1', agent: 'claude', status: 'working'),
          ], cwd: (_) => '/home/dev/src/app.feat-x/lib'),
        ),
      ]);
    });

    tearDown(() => h.dispose());

    test('joins a pane to its record, and an older helper shows nothing', () async {
      final t = h.transports['a']!;
      t.onHostCall = (svc, method, args) async => {
        'read_at_ms': 0,
        'records': [_feedRecord('/home/dev/src/app.feat-x')],
      };
      h.fleet.work.refresh();
      await pumpEventQueue(times: 50);
      final work = h.fleet.agents.single.work;
      expect(work?.pr?.number, 412);
      expect(work?.progress?.done, 5);
      expect(t.hostCalls.where((c) => c == 'work.feed'), isNotEmpty);

      t.hostCalls.clear();
      h.fleet.work.sync();
      await pumpEventQueue(times: 20);
      expect(t.hostCalls, isEmpty, reason: 'read again only after a minute');
    });

    test('a machine without work feed is not asked again until it reconnects', () async {
      final t = h.transports['a']!;
      t.onHostCall = (svc, method, args) async => throw const HostException('unknown_service', 'no service work');
      h.fleet.work.refresh();
      await pumpEventQueue(times: 50);
      expect(h.fleet.agents.single.work, isNull);
      t.hostCalls.clear();
      h.fleet.work.sync();
      await pumpEventQueue(times: 20);
      expect(t.hostCalls, isEmpty);
    });
  });

  testWidgets('the board row of a pane with a record carries its work line; one without looks as before', (
    tester,
  ) async {
    final h = await UiHarness.create([
      (
        profile: MachineProfile(id: 'a', label: 'rei', host: 'a.example', username: 'dev'),
        snapshot: snapshotWith([
          (id: 'w1:p1', ws: 'w1', agent: 'claude', status: 'working'),
          (id: 'w1:p2', ws: 'w1', agent: 'claude', status: 'working'),
        ], cwd: (id) => id == 'w1:p1' ? '/home/dev/src/app.feat-x' : '/home/dev/elsewhere'),
      ),
    ]);
    h.transports['a']!.onHostCall = (svc, method, args) async => {
      'records': [_feedRecord('/home/dev/src/app.feat-x')],
    };
    h.fleet.work.refresh();
    await pumpUi(tester, h);

    expect(find.text('#412'), findsOneWidget);
    expect(find.text('CI running'), findsOneWidget);
    expect(find.text('5/9'), findsOneWidget);
    expect(find.text('no PR'), findsNothing, reason: 'the other pane has no record and no line');
    expect(tester.getSize(find.byType(WorkLine)).height, greaterThanOrEqualTo(kMinTap));
    await tester.tap(find.text('5/9'));
    await tester.pump();
    expect(find.byType(SheetScaffold), findsOneWidget);
    await teardownUi(tester, h);
  });

  testWidgets('a lane\'s Work sheet lists the whole change with lane states and opens on its own lane', (tester) async {
    Map<String, Object?> phase(String id, String name, {bool done = false, List<String>? after}) => {
      'id': id,
      'name': '$id. $name',
      'after': ?after,
      'tasks': [
        {'id': '$id.1', 'text': 'Task of $name', 'checked': done},
      ],
    };
    Map<String, Object?> lane(String id, String name, String state) => {
      'slug': 'app--x--$id',
      'title': 'lane $id',
      'worktree': '/home/dev/src/app.x--$id',
      'lane': {
        'parent': 'app--x',
        'change': 'add-x',
        'phases': [id],
        'name': '$id. $name',
        'state': state,
      },
    };
    final h = await UiHarness.create([
      (
        profile: MachineProfile(id: 'a', label: 'ichi', host: 'a.example', username: 'dev'),
        snapshot: snapshotWith([
          (id: 'w1:p1', ws: 'w1', agent: 'claude', status: 'working'),
        ], cwd: (id) => '/home/dev/src/app.x--2'),
      ),
    ]);
    h.transports['a']!.onHostCall = (svc, method, args) async => {
      'records': [
        {
          'slug': 'app--x',
          'title': 'Add x',
          'status': 'active',
          'worktree': '/home/dev/src/app.x',
          'openspec': ['add-x'],
          'lanes': 'on',
          'progress': {
            'change': 'add-x',
            'phase': 2,
            'phases': 4,
            'done': 1,
            'total': 4,
            'grid': ['1', '0', '0', '0'],
          },
          'phases': [
            phase('1', 'Foundation', done: true),
            phase('2', 'Ui', after: ['1']),
            phase('3', 'Api', after: ['1']),
            phase('4', 'Ship', after: ['2', '3']),
          ],
        },
        lane('1', 'Foundation', 'merged'),
        lane('2', 'Ui', 'running'),
        lane('3', 'Api', 'reviewing'),
      ],
    };
    h.fleet.work.refresh();
    await pumpUi(tester, h);
    unawaited(showWorkSheet(tester.element(find.byType(Scaffold).first), h.fleet.connection('a')!, 'app--x--2'));
    await tester.pumpAndSettle();

    for (final name in ['1. Foundation', '2. Ui', '3. Api', '4. Ship']) {
      expect(find.text(name), findsOneWidget, reason: 'every phase of the change');
    }
    expect(find.text('merged'), findsOneWidget);
    expect(find.text('running'), findsOneWidget);
    expect(find.text('reviewing'), findsOneWidget);
    expect(find.text('after Ui, Api'), findsOneWidget);
    expect(find.text('Phases · add-x'), findsOneWidget);
    expect(find.text('2 lanes running · 1/4 phases done · tasks 1/4'), findsOneWidget);
    // Its own lane is open: its task shows, the others' do not.
    expect(find.textContaining('Task of Ui'), findsOneWidget);
    expect(find.textContaining('Task of Api'), findsNothing);
    expect(find.text('Ticket'), findsNothing, reason: 'no row for a ticket that is not there');
    await teardownUi(tester, h);
  });

  testWidgets('a merged or closed PR is said once, with no check age', (tester) async {
    final h = await UiHarness.create([
      (
        profile: MachineProfile(id: 'a', label: 'ichi', host: 'a.example', username: 'dev'),
        snapshot: snapshotWith([(id: 'w1:p1', ws: 'w1', agent: 'claude', status: 'idle')]),
      ),
    ]);
    var state = 'closed';
    h.transports['a']!.onHostCall = (svc, method, args) async => {
      'records': [
        {
          'slug': 'app--x',
          'title': 'Add x',
          'status': 'review',
          'worktree': '/w/x',
          'pr': {
            'number': 21,
            'state': state,
            'ci': 'pass',
            'review': 'approved',
            'checked_at': DateTime.now().toUtc().subtract(const Duration(hours: 1)).toIso8601String(),
          },
        },
      ],
    };
    for (final s in ['closed', 'merged']) {
      state = s;
      h.fleet.work.refresh();
      await pumpUi(tester, h);
      unawaited(showWorkSheet(tester.element(find.byType(Scaffold).first), h.fleet.connection('a')!, 'app--x'));
      await tester.pumpAndSettle();
      expect(find.text('#21 $s', findRichText: true), findsOneWidget, reason: 'the state once, not "#21 $s · $s"');
      expect(find.textContaining('checked'), findsNothing, reason: 'a final PR is never stale');
      Navigator.of(tester.element(find.byType(SheetScaffold))).pop();
      await tester.pumpAndSettle();
    }
    await teardownUi(tester, h);
  });

  testWidgets('a blocked record needs you while its agent rests: the card asks its question, with Reply and no '
      'answers to approve; a working agent in it stays working', (tester) async {
    final h = await UiHarness.create([
      (
        profile: MachineProfile(id: 'a', label: 'rei', host: 'a.example', username: 'dev'),
        snapshot: snapshotWith([
          (id: 'w1:p1', ws: 'w1', agent: 'claude', status: 'idle'),
          (id: 'w1:p2', ws: 'w1', agent: 'claude', status: 'working'),
        ], cwd: (id) => id == 'w1:p1' ? '/home/dev/src/app.feat-x' : '/home/dev/src/app.feat-y'),
      ),
    ]);
    h.transports['a']!.onHostCall = (svc, method, args) async => {
      'records': [
        for (final (slug, tree) in [('x', 'app.feat-x'), ('y', 'app.feat-y')])
          {
            ..._feedRecord('/home/dev/src/$tree'),
            'slug': slug,
            'status': 'blocked',
            'next': 'Ship 7.2 now or after review?',
          },
      ],
    };
    h.fleet.work.refresh();
    await pumpUi(tester, h);
    final attention = tester.element(find.byType(HomeShell)).read<AttentionSet>();

    final byPane = {for (final a in h.fleet.agents) a.pane.id: a};
    expect(
      byPane['w1:p1']!.pane.status,
      AgentStatus.idle,
      reason: 'herdr\'s status is kept: prompts are read only where it says blocked',
    );
    expect(byPane['w1:p1']!.status, AgentStatus.blocked);
    expect(byPane['w1:p2']!.status, AgentStatus.working, reason: 'a working agent is busy, not waiting');
    expect(attention.needsYou.map((i) => i.key), ['a/w1:p1']);
    expect(attention.needsYouOn('a'), 1);

    expect(find.text('Ship 7.2 now or after review?'), findsOneWidget);
    expect(find.byType(ReplyChips), findsNothing);
    expect(find.text('Reply…'), findsOneWidget);
    await teardownUi(tester, h);
  });

  testWidgets('work waiting with no session needs you once: a lane folds into its base, a session that waits '
      'or works covers it, done work and a second machine\'s copy do not count; a tap opens the work', (tester) async {
    Map<String, Object?> rec(String slug, String status, {String? next, Map<String, Object?>? lane}) => {
      'here': true,
      ..._feedRecord('/home/dev/src/app.$slug'),
      'slug': slug,
      'title': 'Work $slug',
      'status': status,
      'next': ?next,
      'lane': ?lane,
    };
    final records = [
      rec('asks', 'blocked', next: 'Ship 7.2 now?'), // its session rests: a pane row already
      rec('busy', 'blocked', next: 'Ignored'), // its session works
      rec('alone', 'blocked', next: 'Which port?'), // no session: the record row
      rec('over', 'done'),
      rec('base', 'active', next: 'lanes: 1/2 phases merged; phase 2 waits: Merge lane 2?'),
      rec(
        'base-2',
        'blocked',
        next: 'Merge lane 2?',
        lane: {
          'parent': 'base',
          'phases': ['2'],
          'state': 'running',
        },
      ),
    ];
    final h = await UiHarness.create([
      for (final (id, label) in [('a', 'rei'), ('b', 'mac')])
        (
          profile: MachineProfile(id: id, label: label, host: '$id.example', username: 'dev'),
          snapshot: snapshotWith(
            id == 'b'
                ? const []
                : [
                    (id: 'w1:p1', ws: 'w1', agent: 'claude', status: 'idle'),
                    (id: 'w1:p2', ws: 'w1', agent: 'claude', status: 'working'),
                  ],
            cwd: (p) => p == 'w1:p1' ? '/home/dev/src/app.asks' : '/home/dev/src/app.busy',
          ),
        ),
    ]);
    // The Mac has a synced copy of every record, its worktrees elsewhere.
    h.transports['a']!.onHostCall = (svc, method, args) async => {'records': records};
    h.transports['b']!.onHostCall = (svc, method, args) async => {
      'records': [
        for (final r in records) {...r, 'here': false, 'updated': '2026-12-18T00:00:00+0000'},
      ],
    };
    h.fleet.work.refresh();
    await pumpUi(tester, h);
    final attention = tester.element(find.byType(HomeShell)).read<AttentionSet>();

    expect(attention.needsYou.map((i) => i.key), ['a/w1:p1']);
    expect(attention.waitingRecords.map((r) => (r.record.slug, r.question)), [
      ('alone', 'Which port?'),
      ('base', 'lanes: 1/2 phases merged; phase 2 waits: Merge lane 2?'),
    ]);
    expect(find.text('Which port?'), findsOneWidget);
    expect(find.text('lanes: 1/2 phases merged; phase 2 waits: Merge lane 2?'), findsOneWidget);
    expect(find.textContaining('3 need'), findsWidgets, reason: 'the status line counts them with the waiting agent');

    await tester.tap(find.text('Which port?'));
    await pumpUi(tester, h);
    expect(find.byType(SheetScaffold), findsOneWidget);
    await teardownUi(tester, h);
  });

  group('ready PRs', () {
    // The status line's fit is measured in the app's fonts: the test font's wide glyphs push the button past the cut.
    setUpAll(loadAppFonts);
    testWidgets('a PR ready for the person is two taps from the board: PRs ready, then Open PR on its row', (
      tester,
    ) async {
      final h = await UiHarness.create([
        (
          profile: MachineProfile(id: 'a', label: 'rei', host: 'a.example', username: 'dev'),
          snapshot: snapshotWith([(id: 'w1:p1', ws: 'w1', agent: 'claude', status: 'working')]),
        ),
      ]);
      Map<String, Object?> rec(String slug, String status, Map<String, Object?> pr, [Map<String, Object?>? extra]) => {
        'slug': slug,
        'title': 'Work $slug',
        'status': status,
        'worktree': '/w/$slug',
        'pr': {'number': slug.hashCode % 900 + 10, 'url': 'https://github.com/o/r/pull/$slug', 'state': 'open', ...pr},
        ...?extra,
      };
      const green = {'ci': 'pass'};
      h.transports['a']!.onHostCall = (svc, method, args) async => {
        'records': [
          rec('idle1', 'idle', {'ci': 'running'}),
          rec('ready', 'active', green),
          rec('parked', 'parked', green),
          rec('draft', 'active', {...green, 'draft': true}),
          rec('conflict', 'active', {...green, 'conflict': true}),
          rec('over', 'done', green),
          rec('asks', 'blocked', green),
          rec('lane', 'active', green, {
            'lane': {'parent': 'ready', 'state': 'running'},
          }),
          // The same PR read through a hub record counts once.
          {...rec('ready', 'active', green), 'slug': 'hub--ready'},
        ],
      };
      h.fleet.work.refresh();
      await pumpUi(tester, h);

      expect(find.text('2 PRs ready'), findsOneWidget);
      await tester.tap(find.text('2 PRs ready'));
      await tester.pumpAndSettle();
      expect(find.byType(WorkScreen), findsOneWidget);
      expect(find.text('Ready for you'), findsOneWidget);
      expect(find.text('Open PR'), findsNWidgets(2), reason: 'ready and parked, once each, out of their machine list');
      final titles = [for (final t in tester.widgetList<Text>(find.textContaining(RegExp(r'^Work [a-z]')))) t.data];
      expect(titles.first, 'Work ready', reason: 'ready PRs come first');
      expect(titles.last, isNot(anyOf('Work ready', 'Work parked')));
      await teardownUi(tester, h);
    });
  });
  test('models: a folder\'s own session model, Cursor\'s setting, never a guess for another folder', () {
    final m = WorkModels.parse({
      'claude': {'/w/app/': 'claude-opus-5-5', '/w/bad': 7},
      'codex': {'/w/cx': 'gpt-6.2-sol'},
      'cursor': 'grok-4.7-low-fast',
    });
    expect(m.of('claude', '/w/app'), 'claude-opus-5-5');
    expect(m.of('claude', '/w/other'), isNull);
    expect(m.of('claude', '/w/bad'), isNull);
    expect(m.of('codex', '/w/cx'), 'gpt-6.2-sol');
    expect(m.of('cursor', '/anywhere'), 'grok-4.7-low-fast');
    expect(m.of('omp', '/w/app'), isNull);
    expect(WorkModels.parse(null), const WorkModels(), reason: 'a helper from before models');
  });

  testWidgets('a board row says the model its agent\'s session uses after the agent', (tester) async {
    final h = await UiHarness.create([
      (
        profile: MachineProfile(id: 'a', label: 'rei', host: 'a.example', username: 'dev'),
        snapshot: snapshotWith([
          (id: 'w1:p1', ws: 'w1', agent: 'claude', status: 'working'),
          (id: 'w1:p2', ws: 'w1', agent: 'claude', status: 'idle'),
        ], cwd: (p) => p == 'w1:p1' ? '/home/dev/src/app' : '/home/dev/src/other'),
      ),
    ]);
    h.transports['a']!.onHostCall = (svc, method, args) async => {
      'records': const [],
      'models': {
        'claude': {'/home/dev/src/app': 'claude-opus-5-5'},
      },
    };
    h.fleet.work.refresh();
    await pumpUi(tester, h);
    expect(find.textContaining('claude · opus 5.5'), findsOneWidget, reason: 'only the folder whose session said so');
    await teardownUi(tester, h);
  });
}

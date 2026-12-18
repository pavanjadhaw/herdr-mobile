// Work records from `work feed`: how a pane finds its record, and when the
// phone asks the machine.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:herdr_mobile/data/host/host_link.dart';
import 'package:herdr_mobile/data/models/machine_profile.dart';
import 'package:herdr_mobile/data/models/work_record.dart';
import 'package:herdr_mobile/ui/core/kit.dart';
import 'package:herdr_mobile/ui/features/work/work_views.dart';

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
}

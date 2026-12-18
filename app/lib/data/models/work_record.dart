import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../words/agent_names.dart' show agentName;
import 'herdr_models.dart' show AgentStatus, Pane;

// A work record as the host's `work.feed` answers it (`work feed`, dotfiles
// `docs/work.md` "Schema"): what a feature branch is for, its PR and CI, and
// its OpenSpec phases and tasks. Parsed leniently: a field the feed leaves out
// or nulls is absent here, and fields this app does not know are ignored.

/// The record's pull request, as last looked up by the record's Stop hook (at
/// most every 120 s), not live.
@immutable
class WorkPr {
  const WorkPr({
    required this.number,
    this.url,
    this.state = '',
    this.draft = false,
    this.ci = '',
    this.review = '',
    this.conflict = false,
    this.checkedAt,
  });

  static WorkPr? tryParse(Object? j) {
    if (j is! Map || j['number'] is! num) return null;
    return WorkPr(
      number: (j['number'] as num).toInt(),
      url: _text(j['url']),
      state: _text(j['state']) ?? '',
      draft: j['draft'] == true,
      ci: _text(j['ci']) ?? '',
      review: _text(j['review']) ?? '',
      conflict: j['conflict'] == true,
      checkedAt: _time(j['checked_at']),
    );
  }

  final int number;
  final String? url;

  /// `open`, `merged` or `closed`.
  final String state;
  final bool draft;

  /// `pass`, `fail`, `running` or `none`.
  final String ci;

  /// `approved`, `changes_requested`, `review_required` or empty.
  final String review;
  final bool conflict;
  final DateTime? checkedAt;

  /// Waits on the person: open, CI passing, not a draft, no conflict (the
  /// desktop Board's Review column, what `work needs` lists as ready).
  bool get ready => state.toLowerCase() == 'open' && ci == 'pass' && !draft && !conflict;
}

/// The work whose PR is ready for the person ([WorkPr.ready]), parents only
/// and once per PR (a hub record is read on two machines).
List<WorkRecord> readyForReview(Iterable<WorkRecord> records) {
  final seen = <String>{};
  return [
    for (final r in records)
      if (r.prReady && r.laneParent == null)
        if (seen.add(r.pr!.url ?? '${r.slug}#${r.pr!.number}')) r,
  ];
}

/// One task of a phase: `checked` in `tasks.md`, and `verified` when its
/// verify command last passed.
@immutable
class WorkTask {
  const WorkTask({
    required this.id,
    required this.text,
    this.checked = false,
    this.requiresVerification = false,
    this.verified = false,
    this.failed = false,
  });

  final String id;
  final String text;

  /// Some feeds include the task number in both fields.
  String get title => id.isNotEmpty && text.startsWith('$id ') ? text.substring(id.length).trimLeft() : text;

  final bool checked;
  final bool requiresVerification;
  final bool verified;

  // The feed counts a checked task only after its required check passes.
  bool get done => checked && (!requiresVerification || verified);

  /// Its verify command last failed.
  final bool failed;
}

@immutable
class WorkPhase {
  const WorkPhase({required this.id, required this.name, required this.tasks, this.after});

  final String id;

  /// The phase ids its `(after 1, 2)` marker names; null without a marker
  /// (it waits for the phase above), empty for `(after none)`.
  final List<String>? after;

  /// Finished as denkit's lane plan counts it: every task ticked and verified.
  bool get finished => tasks.every((t) => t.done);

  /// As `tasks.md` heads it: `2. Build`.
  final String name;
  final List<WorkTask> tasks;

  int get done => tasks.where((t) => t.done).length;
}

/// A task's state on the task bar: `progress.grid`'s digit.
enum WorkMark { open, ticked, verified }

/// Where the change stands: phase `phase` of `phases`, `done` of `total` tasks.
@immutable
class WorkProgress {
  const WorkProgress({
    this.change,
    required this.phase,
    required this.phases,
    this.phaseName = '',
    required this.done,
    required this.total,
    this.firstOpen,
    this.grid = const [],
  });

  static WorkProgress? tryParse(Object? j, {List<WorkPhase> details = const []}) {
    if (j is! Map) return null;
    final grid = j['grid'];
    // Grid digits alone cannot distinguish a checked task waiting for
    // verification. Use details only when the phase and task counts match.
    final marks = <List<WorkMark>>[
      if (grid is List)
        for (final p in grid)
          if (p is String)
            [
              for (final c in p.split(''))
                switch (c) {
                  '2' => WorkMark.verified,
                  '1' => WorkMark.ticked,
                  _ => WorkMark.open,
                },
            ],
    ];
    if (details.length == marks.length) {
      for (var i = 0; i < details.length; i++) {
        final tasks = details[i].tasks;
        if (tasks.length != marks[i].length) continue;
        for (var j = 0; j < tasks.length; j++) {
          if (!tasks[j].done) marks[i][j] = WorkMark.open;
        }
      }
    }
    return WorkProgress(
      change: _text(j['change']),
      phase: _int(j['phase']),
      phases: _int(j['phases']),
      phaseName: _plain(j['phase_name']) ?? '',
      done: _int(j['done']),
      total: _int(j['total']),
      firstOpen: _plain(j['first_open']),
      grid: marks,
    );
  }

  final String? change;
  final int phase;
  final int phases;
  final String phaseName;
  final int done;
  final int total;

  /// The first open task, `2.3 writer`; null when every task is done.
  final String? firstOpen;

  /// One list per phase, one mark per task.
  final List<List<WorkMark>> grid;

  /// The phase's name without its number: `Build` of `2. Build`.
  String get phaseTitle => phaseTitleOf(phaseName);

  /// The task the work is on: the first open one, as `(phase, task)` in [grid].
  (int, int)? get current {
    for (var p = 0; p < grid.length; p++) {
      final t = grid[p].indexOf(WorkMark.open);
      if (t >= 0) return (p, t);
    }
    return null;
  }

  int get verified => grid.fold(0, (n, p) => n + p.where((m) => m == WorkMark.verified).length);
}

/// One work record. Two records compare equal when everything the app shows
/// of them is the same, so a feed that changed only what is not shown (the
/// hook's bookkeeping) repaints nothing.
@immutable
class WorkRecord {
  WorkRecord._(this._json, this._key);

  static WorkRecord? tryParse(Object? j) {
    if (j is! Map || j['slug'] is! String) return null;
    final json = Map<String, Object?>.from(j);
    // `activity` changes on every command an agent runs; only what is running counts.
    final shown = Map.of(json)
      ..remove('activity')
      ..remove('updated')
      ..remove('tasks_md');
    final r = WorkRecord._(json, '');
    final key = jsonEncode([shown, r.running, r.subagents]);
    return WorkRecord._(json, key);
  }

  final Map<String, Object?> _json;
  final String _key;

  String get slug => _json['slug'] as String;
  String get title => _plain(_json['title']) ?? slug;
  String get summary => _plain(_json['summary']) ?? '';

  /// `active`, `idle`, `blocked`, `review` or `done`.
  String get status => _text(_json['status']) ?? '';

  /// [status] as the person reads it: `blocked` is an agent waiting on them
  /// (`work set status=blocked next='<question>'`), so it says `needs you`, as
  /// on the desktop.
  String get statusWord => status == 'blocked' ? 'needs you' : status;

  /// The work is over, the desktop's rule for "close done work": status done
  /// or review, its PR merged or closed, or every task ticked.
  bool get finished {
    final prState = pr?.state.toLowerCase();
    final p = progress;
    return status == 'done' ||
        status == 'review' ||
        prState == 'merged' ||
        prState == 'closed' ||
        (p != null && p.total > 0 && p.done == p.total);
  }

  /// Waits on review, the desktop's "in review": status review, or its PR
  /// open with every task done, no tasks at all (the PR is the work, desktop e5f86c2) or green and ready even with
  /// tasks open or the work parked (desktop a29046c, what `work needs` lists). A done record is over, not in review.
  bool get inReview {
    if (status == 'done') return false;
    final p = progress;
    final pr = this.pr;
    if (pr == null || pr.state.toLowerCase() != 'open') return status == 'review';
    return status == 'review' ||
        (pr.ci == 'pass' && !pr.draft && !pr.conflict) ||
        p == null ||
        p.total == 0 ||
        p.done == p.total;
  }

  /// Its PR waits on the person ([WorkPr.ready]). Done work is over whatever
  /// its PR, and blocked work needs them first (Needs you, as the desktop Board).
  bool get prReady => status != 'done' && status != 'blocked' && (pr?.ready ?? false);

  String get next => _plain(_json['next']) ?? '';
  String get repo => _text(_json['repo']) ?? '';
  String get branch => _text(_json['branch']) ?? '';
  String? get worktree => _text(_json['worktree']);

  /// The name of the machine the record was made on (`work`'s own name).
  String get machine => _text(_json['machine']) ?? '';
  List<String> get tickets => [
    if (_json['tickets'] case final List l)
      for (final t in l)
        if (t is Map && _text(t['id']) != null) _text(t['id'])!,
  ];

  late final WorkPr? pr = WorkPr.tryParse(_json['pr']);
  late final WorkProgress? progress = WorkProgress.tryParse(_json['progress'], details: phases);
  late final List<WorkPhase> phases = [
    if (_json['phases'] case final List l)
      for (final p in l)
        if (p is Map)
          WorkPhase(
            id: '${p['id'] ?? ''}',
            name: _plain(p['name']) ?? '',
            after: p['after'] is List ? [for (final a in p['after'] as List) '$a'] : null,
            tasks: [
              if (p['tasks'] case final List ts)
                for (final t in ts)
                  if (t is Map)
                    WorkTask(
                      id: '${t['id'] ?? ''}',
                      text: _plain(t['text']) ?? '',
                      checked: t['checked'] == true,
                      requiresVerification: t['verify'] == true || (t['verify'] == null && t['v'] == 'fail'),
                      verified: t['v'] == 'ok',
                      failed: t['verify'] != false && t['v'] == 'fail',
                    ),
            ],
          ),
  ];

  /// For a lane record (one phase of a change run on its own branch): the
  /// parent record's slug, the phases it runs and its state (`running`,
  /// `reviewing`, `resolving`, `merged`, …).
  String? get laneParent => _json['lane'] is Map ? _text((_json['lane'] as Map)['parent']) : null;
  List<String> get lanePhases => [
    if (_json['lane'] case final Map l)
      if (l['phases'] case final List ps)
        for (final p in ps) '$p',
  ];
  String get laneState => _json['lane'] is Map ? _text((_json['lane'] as Map)['state']) ?? '' : '';

  /// A lane's OpenSpec change and the name of its phase (`3. Ui`).
  String? get laneChange => _json['lane'] is Map ? _text((_json['lane'] as Map)['change']) : null;
  String get laneName => _json['lane'] is Map ? _text((_json['lane'] as Map)['name']) ?? '' : '';

  /// The agent a lane runs on, as the phone names it ([agentName]: `Claude
  /// Code`, `Cursor`, `Codex`): its session's, else the one its phase asks
  /// for; null once it merged. `work lanes` spreads lanes over agents
  /// (desktop fc78d7c).
  String? get laneAgent {
    if (_json['lane'] case final Map l when laneState != 'merged') {
      final a = _text(l['agent']) ?? _text(l['want']);
      return a == null ? null : agentName(a);
    }
    return null;
  }

  /// The lead's terminal on the record's machine (`lead: {terminal}`, `t39`):
  /// the session the person talks to about the work. A lane is never a lead.
  /// The hc pane id is the terminal's address, so it names the lead's pane.
  // shortcut: the desktop prefers the `work.role=lead` hc label, which the host
  // does not send the phone; `work handoff` moves both, so the record suffices.
  // Records written before denkit stored the address hold hc's whole JSON
  // there: anything that is not an address (`t69`) names no lead.
  // `lead.terminal` is a terminal of `lead.machine`; records sync through
  // hubs, so the feed says `lead_here: false` when that is another machine
  // (only `work` knows this machine's hc name: a client distro on Windows and
  // on the Mac share a hostname), and then no pane here is the lead.
  String? get leadTerminal => switch (laneParent == null && _json['lead'] is Map && _json['lead_here'] != false
      ? _text((_json['lead'] as Map)['terminal'])
      : null) {
    final t? when RegExp(r'^[A-Za-z0-9._:/-]{1,64}$').hasMatch(t) => t,
    _ => null,
  };

  /// The OpenSpec changes the record is linked to.
  List<String> get openspec => [
    if (_json['openspec'] case final List l)
      for (final c in l)
        if (_text(c) != null) c as String,
  ];

  /// The record runs its change as lanes (`work lanes`): `on`, `done` or empty.
  String get lanes => _text(_json['lanes']) ?? '';

  /// When the record last changed, as `work` writes it; compares as text.
  String get updated => _text(_json['updated']) ?? '';

  /// Its worktree is on the machine that sent it (a hub synced to two
  /// machines sends the record from both; this copy is the one to trust).
  bool get here => _json['here'] == true;

  /// The handoff rule: `auto` at a phase end or past [handoffTokens].
  String get handoffPolicy => _text(_json['handoff_policy']) ?? '';
  int? get handoffTokens => (_json['handoff_tokens'] as num?)?.toInt();

  /// A handoff is waiting to be picked up, for [handoffFor].
  bool get pending => _json['pending'] == true;
  String? get handoffFor => _text(_json['handoff_for']);

  /// Agent session ids that handed off to a newer session (`work feed`).
  List<String> get handedOff => [
    if (_json['handed_off'] case final List l)
      for (final c in l)
        if (_text(c) != null) c as String,
  ];

  /// What the main session is running now (a command's description, else its
  /// text without a leading `cd <dir> &&`, as the desktop's Running now).
  List<String> get running => [
    if (_json['activity'] case {'master': {'commands': final List cs}})
      for (final c in cs)
        if (c is Map && c['state'] == 'running')
          _text(c['description']) ?? _text(c['text'])?.replaceFirst(_leadingCd, '') ?? '',
  ];

  static final _leadingCd = RegExp(r'''^\s*cd\s+("[^"]*"|'[^']*'|\S+)\s*&&\s*''');

  /// When the work finished: its PR's merge, else the record's `done_at`.
  DateTime? get doneAt =>
      _time(_json['pr'] is Map ? (_json['pr'] as Map)['merged_at'] : null) ?? _time(_json['done_at']);

  /// Subagents running now: `state: running`, as the desktop's Running now
  /// counts them (the feed carries only running ones since denkit's feed cut).
  int get subagents => switch (_json['activity']) {
    {'subagents': final List s} => s.where((a) => a is Map && a['state'] == 'running').length,
    _ => 0,
  };

  @override
  bool operator ==(Object other) => other is WorkRecord && other._key == _key;

  @override
  int get hashCode => _key.hashCode;
}

/// A folder compared as text: slashes forward, `/mnt/c/x` as `c:/x`, drive
/// letters and Windows paths case-insensitive, no trailing slash. A record
/// made on Windows names its worktree `C:/src/x`, a pane in WSL is in
/// `/mnt/c/src/x`: the same folder.
String normWorkPath(String? p) {
  var s = (p ?? '').replaceAll(r'\', '/').replaceFirstMapped(RegExp(r'^/mnt/([a-zA-Z])/'), (m) => '${m[1]}:/');
  s = s.replaceFirst(RegExp(r'/+$'), '');
  if (RegExp(r'^[a-zA-Z]:').hasMatch(s)) s = s.toLowerCase();
  return s;
}

/// The record a pane belongs to, in the desktop's order (388a878): the one its
/// terminal's `work.record` label ([slug]) names, else the record of the
/// worktree [cwd] is in (the longest worktree path that holds it, the more
/// recently updated one on a tie), else the live record pane [paneId] leads.
/// Null when none does.
WorkRecord? workRecordFor(Iterable<WorkRecord> records, String? cwd, {String? paneId, String? slug}) {
  // The label holds wherever the session runs: `work resume --run` typed
  // outside the worktree, a blocked record's session elsewhere (desktop ca755e7).
  if (slug != null) {
    for (final r in records) {
      if (r.slug == slug) return r;
    }
  }
  return _byFolder(records, cwd) ?? _ledBy(records, paneId);
}

// After the folder: hc reuses terminal ids, and a stale lead.terminal could
// pull an unrelated tab onto its record (desktop 388a878).
WorkRecord? _ledBy(Iterable<WorkRecord> records, String? paneId) {
  if (paneId == null) return null;
  for (final r in records) {
    if (r.status != 'done' && r.leadTerminal == paneId) return r;
  }
  return null;
}

WorkRecord? _byFolder(Iterable<WorkRecord> records, String? cwd) {
  final n = normWorkPath(cwd);
  if (n.isEmpty) return null;
  WorkRecord? best;
  var len = -1;
  String bestUpdated = '';
  for (final r in records) {
    final w = normWorkPath(r.worktree);
    if (w.isEmpty || !(n == w || n.startsWith('$w/'))) continue;
    final updated = r.updated;
    if (w.length > len || (w.length == len && updated.compareTo(bestUpdated) > 0)) {
      best = r;
      len = w.length;
      bestUpdated = updated;
    }
  }
  return best;
}

/// A phase's name without its number: `Ui` of `3. Ui`; the name itself when
/// that leaves nothing.
String phaseTitleOf(String name) {
  final t = name.replaceFirst(RegExp(r'^\s*\d+[.)]?\s*'), '');
  return t.isEmpty ? name : t;
}

String? _text(Object? v) => v is String && v.trim().isNotEmpty ? v : null;

// Markdown code spans in titles, next lines and task texts ("`work gc`") show as plain words: they are one-line
// labels in one font. The desktop strips them the same way (host-bar/read.js plainText).
final _codeSpan = RegExp(r'`+([^`]+?)`+');
String? _plain(Object? v) => _text(v)?.replaceAllMapped(_codeSpan, (m) => m[1]!);
int _int(Object? v) => v is num ? v.toInt() : 0;

/// `2026-12-15T10:00:00+0000`, as `work` writes times.
DateTime? _time(Object? v) => v is String ? DateTime.tryParse(v) : null;

// One piece of work, as the desktop sidebar groups sessions (dotfiles
// `herdr-app/mods/host-side`): an OpenSpec change (its lanes and every
// session on it), else a record. Grouped by record fields only, never by
// parsing branch names (a lane's branch is `<base>--<phase>`).

/// The group [r] belongs to: `c:<repo>|<change>` (a change name can repeat
/// across repos, desktop 717cbf2) or `r:<worktree>`; null without a record.
String? workGroupKey(WorkRecord? r) {
  if (r == null) return null;
  final change = r.laneChange ?? r.openspec.firstOrNull;
  return change != null ? 'c:${r.repo}|$change' : 'r:${normWorkPath(r.worktree)}';
}

/// The record a group is about: its lane's parent in [all] (the machine's
/// records), else its record that is not a lane, else its first.
WorkRecord workGroupBase(List<WorkRecord> group, Iterable<WorkRecord> all) {
  final parent = group.where((r) => r.laneParent != null).firstOrNull?.laneParent;
  return all.where((r) => r.slug == parent).firstOrNull ??
      group.where((r) => r.laneParent == null).firstOrNull ??
      group.first;
}

/// One lane of a change: its phase id and name, its state, its record (null
/// for a phase `waiting` for one, or `done` without one), and the names of the
/// unfinished phases a waiting one waits for.
typedef WorkLane = ({String id, String name, String state, WorkRecord? record, List<String> waits});

/// Lane states with a session at work (the desktop's `LIVE`).
const liveLaneStates = {'running', 'reviewing', 'fixing', 'resolving'};

/// What [l]'s session does, as the desktop reads it: `blocked` when its
/// record is (`work set status=blocked`) and the session is not working,
/// else the status of the agent pane in its worktree; null when no agent
/// runs it on this machine.
AgentStatus? laneSession(WorkLane l, Iterable<Pane> panes) {
  final wt = l.record?.worktree;
  final w = wt == null ? null : normWorkPath(wt);
  final pane = w == null
      ? null
      : panes.where((p) {
          final c = normWorkPath(p.cwd);
          return p.agent != null && (c == w || c.startsWith('$w/'));
        }).firstOrNull;
  final s = pane?.status;
  return l.record?.status == 'blocked' && s != AgentStatus.working ? AgentStatus.blocked : s;
}

/// Whether [l] is at work (the desktop's count of running lanes): its session
/// here is working; a lane with no session here, by its state.
bool laneAtWork(WorkLane l, AgentStatus? session) =>
    session == null ? liveLaneStates.contains(l.state) : session == AgentStatus.working;

/// The lanes base of any record on a lanes change: a lane's parent, the
/// record itself when it runs lanes, or the base that owns its change (same
/// repo: a change name can repeat across repos). Null when none.
WorkRecord? laneBaseOf(Iterable<WorkRecord> all, WorkRecord? r) {
  if (r == null) return null;
  if (r.laneParent != null) return all.where((x) => x.slug == r.laneParent).firstOrNull;
  if (r.lanes.isNotEmpty) return r;
  final ch = r.openspec.firstOrNull;
  if (ch == null) return null;
  return all
      .where(
        (x) =>
            x.lanes.isNotEmpty &&
            x.laneParent == null &&
            x.openspec.firstOrNull == ch &&
            (r.repo.isEmpty || x.repo.isEmpty || x.repo == r.repo),
      )
      .firstOrNull;
}

/// The lanes of [base] among [all], as the desktop's `lanesOf`: the newest
/// record per phase, then each phase without one, `done` when finished and
/// else `waiting` with what it waits for, in phase order. Empty when [base]
/// has no lanes and does not run as lanes.
List<WorkLane> workLanesOf(Iterable<WorkRecord> all, WorkRecord base) {
  final by = <String, WorkRecord>{};
  for (final r in all) {
    final id = r.lanePhases.firstOrNull;
    if (id == null || r.laneParent != base.slug) continue;
    final cur = by[id];
    if (cur == null || r.updated.compareTo(cur.updated) > 0) by[id] = r;
  }
  if (by.isEmpty && base.lanes != 'on') return const [];
  final out = <WorkLane>[
    for (final MapEntry(key: id, value: r) in by.entries)
      (
        id: id,
        name: r.laneName.isEmpty ? id : r.laneName,
        state: r.laneState.isEmpty ? 'running' : r.laneState,
        record: r,
        waits: const <String>[],
      ),
  ];
  final ph = base.phases;
  // A running lane's ticks don't count: only a merged lane or a lane-less
  // phase with every task done is finished.
  final done = {
    for (final l in out)
      if (l.state == 'merged') l.id,
    for (final p in ph)
      if (p.id.isNotEmpty && !by.containsKey(p.id) && p.finished) p.id,
  };
  for (final (i, p) in ph.indexed) {
    if (p.id.isEmpty || by.containsKey(p.id)) continue;
    if (done.contains(p.id)) {
      out.add((id: p.id, name: p.name, state: 'done', record: null, waits: const []));
      continue;
    }
    final after = p.after ?? [if (i > 0) ph[i - 1].id];
    out.add((
      id: p.id,
      name: p.name,
      state: 'waiting',
      record: null,
      waits: [
        for (final a in after)
          if (!done.contains(a)) ph.where((q) => q.id == a).firstOrNull?.name ?? a,
      ],
    ));
  }
  return out..sort((a, b) => _numericCompare(a.id, b.id));
}

/// What a waiting lane says it waits for: `after Foundation`, `after Ui, Api`,
/// `after 3 phases`; `waiting` when nothing is named.
String laneWaitWord(List<String> waits) => waits.isEmpty
    ? 'waiting'
    : 'after ${waits.length > 2 ? '${waits.length} phases' : waits.map(phaseTitleOf).join(', ')}';

/// How many whole leading words every name shares (`Unit: a`, `Unit b` -> 1),
/// so rows show only what differs. A name is never cut to nothing, and
/// identical names are not cut at all (two `Claude Code` rows keep it whole).
int sharedLead(List<String> names) {
  if (names.toSet().length < 2) return 0;
  final words = [for (final n in names) _words(n)];
  String key(String w) => w.trim().replaceFirst(RegExp(r'[:\-\u00b7,]+$'), '').toLowerCase();
  var n = 0;
  while (words.every((w) => w.length - 1 > n && key(w[n]) == key(words[0][n]))) {
    n++;
  }
  return n;
}

/// [name] without its first [n] words ([sharedLead]).
String withoutLead(String name, int n) => _words(name).skip(n).join();

/// Words with the spaces after them, so joining them gives the text back.
List<String> _words(String s) => RegExp(r'\S*\s*').allMatches(s).map((m) => m[0]!).where((w) => w.isNotEmpty).toList();

/// `2` before `10`.
int _numericCompare(String a, String b) {
  final x = int.tryParse(a), y = int.tryParse(b);
  return x != null && y != null ? x.compareTo(y) : a.compareTo(b);
}

/// The records of a `work feed` answer. A record whose `phases` is null and
/// whose `phases_from` names an earlier record of the same feed gets that
/// record's phases: the feed sends a change's phase list once, not once per
/// lane (18 lanes of one change made a 350 KB feed, 280 KB of it phases).
List<WorkRecord> parseWorkFeed(List<Object?> raw) {
  final phasesOf = <String, Object?>{};
  final out = <WorkRecord>[];
  for (final r in raw) {
    var j = r;
    if (j is Map) {
      final shared = j['phases'] == null ? phasesOf[j['phases_from']] : null;
      if (shared != null) j = {...j, 'phases': shared};
      if (j['slug'] case final String slug when j['phases'] is List) phasesOf[slug] = j['phases'];
    }
    if (WorkRecord.tryParse(j) case final rec?) out.add(rec);
  }
  return out;
}

/// Which model each folder's newest Claude and Codex session uses, and the
/// model Cursor is set to, as the machine's helper read them from the agents'
/// own files (`work.feed`'s `models`, the desktop's f42efc1). A folder with no
/// session of that agent has none: the phone never guesses one.
@immutable
class WorkModels {
  const WorkModels({this.claude = const {}, this.codex = const {}, this.cursor});

  static WorkModels parse(Object? j) {
    if (j is! Map) return const WorkModels();
    Map<String, String> byFolder(Object? m) => {
      if (m is Map)
        for (final e in m.entries)
          if (e.value is String && (e.value as String).isNotEmpty) normWorkPath('${e.key}'): e.value as String,
    };
    final c = j['cursor'];
    return WorkModels(
      claude: byFolder(j['claude']),
      codex: byFolder(j['codex']),
      cursor: c is String && c.isNotEmpty ? c : null,
    );
  }

  final Map<String, String> claude;
  final Map<String, String> codex;
  final String? cursor;

  /// The model id of agent [kind] (`claude`, `codex`, `cursor`) in [cwd], or
  /// null when not known.
  String? of(String? kind, String? cwd) => switch (kind) {
    'claude' => claude[normWorkPath(cwd)],
    'codex' => codex[normWorkPath(cwd)],
    final k? when k.contains('cursor') => cursor,
    _ => null,
  };

  @override
  bool operator ==(Object other) =>
      other is WorkModels && mapEquals(other.claude, claude) && mapEquals(other.codex, codex) && other.cursor == cursor;

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(claude.entries.map((e) => '${e.key}=${e.value}')),
    Object.hashAllUnordered(codex.entries.map((e) => '${e.key}=${e.value}')),
    cursor,
  );
}

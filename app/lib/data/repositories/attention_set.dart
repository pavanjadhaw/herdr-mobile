import 'package:flutter/foundation.dart';

import '../acp/session_state.dart' show AgentPhase;
import '../models/herdr_models.dart' show AgentStatus, Pane;
import '../models/work_record.dart';
import 'agent_session.dart';
import 'fleet_repository.dart';
import 'machine_connection.dart';

/// One agent that wants the person: a terminal pane or an agent session.
sealed class AttentionItem {
  const AttentionItem();

  /// `<machine>/<pane>` for a pane (the board row's key), `session/<key>` for
  /// an agent session: stable, and never the same for a pane and a session.
  String get key;

  /// What the arrival cue keys on: [key], plus the request shown for a
  /// session, so a new request in a session that stays blocked is news too.
  String get cueKey => key;

  MachineConnection get machine;

  /// When it began to wait (or finished), by this phone's clock; for a pane
  /// whose change was found after a gap, the earliest it can have been. Null
  /// when not known.
  DateTime? get since;
}

/// A terminal pane that waits for the person or finished.
final class PaneAttention extends AttentionItem {
  const PaneAttention(this.agent);

  final FleetAgent agent;

  @override
  String get key => '${agent.machine.profile.id}/${agent.pane.id}';

  @override
  MachineConnection get machine => agent.machine;

  @override
  DateTime? get since => agent.machine.statusSince(agent.pane.id);
}

/// An agent session that waits for the person or finished.
final class SessionAttention extends AttentionItem {
  const SessionAttention(this.session);

  final AgentSessionView session;

  @override
  String get key => 'session/${session.key}';

  @override
  String get cueKey {
    final pending = session.state.pending;
    return pending.isEmpty ? key : '$key#${pending.first.id}';
  }

  @override
  MachineConnection get machine => session.machine;

  @override
  DateTime? get since => session.phaseSince;
}

/// A piece of work that waits on the person with no session here to answer:
/// a work record set `blocked` (or a lane of it) while no agent in its
/// worktrees is waiting or working. The desktop's top bar counts it in
/// "N waiting" and the Board lists it in Needs you; a session's own wait is a
/// [PaneAttention] instead, so nothing is counted twice.
@immutable
class WaitingRecord {
  const WaitingRecord(this.machine, this.record, this.question);

  final MachineConnection machine;

  /// The work's card: the lanes base when a lane waits.
  final WorkRecord record;

  /// What it asks: its `next`, a waiting lane's when the base names none
  /// (empty when neither does).
  final String question;

  String get key => 'record/${machine.profile.id}/${record.slug}';
}

/// The records of one machine that wait on the person with no session in
/// them ([WaitingRecord]): the desktop Board's Needs-you cards (`cardColumn`
/// in `work-board/data.js`) that no waiting pane already shows. A lane folds
/// into its base; a done base is never counted, nor one whose waiting lane's
/// session (or, for the base itself, any of its sessions) is working.
/// [statusOf] is the board's status of a pane ([FleetAgent.statusOf]).
List<(WorkRecord, String)> recordsWaitingAlone(
  List<WorkRecord> records,
  Iterable<Pane> panes,
  AgentStatus Function(Pane) statusOf,
) {
  final slugs = {for (final r in records) r.slug};
  final out = <(WorkRecord, String)>[];
  for (final r in records) {
    if (r.status == 'done' || (r.laneParent != null && slugs.contains(r.laneParent))) continue;
    final lanes = [for (final l in workLanesOf(records, r)) ?l.record];
    List<AgentStatus> inside(WorkRecord w) => [
      for (final p in panes)
        if (workRecordFor([w], p.cwd) != null) statusOf(p),
    ];
    final all = [...inside(r), for (final l in lanes) ...inside(l)];
    // A waiting session already shows it, as a pane row.
    if (all.contains(AgentStatus.blocked)) continue;
    final lane = lanes.where((l) => l.status == 'blocked' && !inside(l).contains(AgentStatus.working)).firstOrNull;
    if (lane != null) {
      // The base's next says which phase waits and on what (`lanes: 6/7
      // phases merged; phase 7 waits: ...`), as the desktop's card shows it.
      out.add((r, r.next.isNotEmpty ? r.next : lane.next));
    } else if (r.status == 'blocked' && !all.contains(AgentStatus.working)) {
      out.add((r, r.next));
    }
  }
  return out;
}

/// The one answer to "does anything need me?", for every surface: the
/// board's status line and sections, the triage sheet, the Machines page,
/// the arrival haptic and the notifier's counts.
/// Before it, each surface counted for itself and they disagreed (a badge of
/// 3 beside a pill saying 1, a sheet saying `All clear` while a session
/// waited).
///
/// - [needsYou]: terminal panes blocked on the person ([FleetAgent.needsYou])
///   and agent sessions blocked on a permission or a question, reachable
///   only: a pane on a live machine; a session whose machine is live and whose
///   link is live. What cannot be answered from here is not counted.
/// - [toReview]: finished and not yet reviewed, with the same reachability
///   rule (what cannot be reached cannot be marked reviewed either).
/// - [offlineNeedsYou] and [offlineToReview]: the same, last known, for what
///   is out of reach. Not counted; the surfaces that list them say "offline".
///
/// Each list runs longest waiting first, panes and sessions mixed, then by
/// machine and key so that equal times keep a stable order.
///
/// Computed once per change of the fleet or the sessions, not per reader:
/// listeners hear of it only when a key or the order changed. Build it before
/// anything else that listens to the same fleet and sessions (the notifier),
/// so it is up to date when they read it.
class AttentionSet extends ChangeNotifier {
  AttentionSet({required this._fleet, this._sessions}) {
    _fleet.addListener(_update);
    _sessions?.addListener(_update);
    _compute();
  }

  final FleetRepository _fleet;
  final AgentSessions? _sessions;
  bool _disposed = false;

  List<AttentionItem> _needsYou = const [];
  List<AttentionItem> _offlineNeedsYou = const [];
  List<AttentionItem> _toReview = const [];
  List<AttentionItem> _offlineToReview = const [];
  Map<String, int> _perMachine = const {};
  Set<String> _needsYouKeys = const {};
  Set<String> _waitingKeys = const {};
  List<WaitingRecord> _records = const [];

  /// Reachable agents that wait for an answer, longest waiting first.
  List<AttentionItem> get needsYou => _needsYou;

  /// Work that waits on the person with no session to answer in, on a live
  /// machine, one per slug ([WaitingRecord]). Counted with [needsYou] by the
  /// board's status line; the board lists them in Needs you.
  List<WaitingRecord> get waitingRecords => _records;

  /// Agents that waited when last seen, now out of reach (not counted).
  List<AttentionItem> get offlineNeedsYou => _offlineNeedsYou;

  /// Reachable finished agents not yet reviewed, longest waiting first.
  List<AttentionItem> get toReview => _toReview;

  /// Finished agents not yet reviewed, now out of reach (not counted).
  List<AttentionItem> get offlineToReview => _offlineToReview;

  /// The [AttentionItem.cueKey]s of [needsYou]. The same object until the
  /// set changes.
  Set<String> get needsYouKeys => _needsYouKeys;

  /// The cue keys of every agent last known to wait, reachable or not: one that
  /// went out of reach (a Wi-Fi to mobile handover) and comes back is the
  /// same wait, not a new one. The same object until the set changes.
  Set<String> get waitingKeys => _waitingKeys;

  /// How many of [needsYou] run on machine [machineId].
  int needsYouOn(String machineId) => _perMachine[machineId] ?? 0;

  /// An agent session that waits for a permission or an answer.
  static bool sessionBlocked(AgentSessionView s) =>
      s.phase == AgentPhase.blockedOnPermission || s.phase == AgentPhase.blockedOnQuestion;

  /// An agent session whose turn finished and nobody has looked.
  static bool sessionToReview(AgentSessionView s) => s.phase == AgentPhase.idle && s.unseenDone;

  /// An agent session that can be acted on now: its machine and its link are
  /// up. One that is reconnecting or ended shows what it last knew.
  static bool sessionReachable(AgentSessionView s) => s.machine.isLive && s.link == AgentLink.live;

  void _update() {
    if (_disposed) return;
    if (_compute()) notifyListeners();
  }

  /// Rebuilds the lists; true when a key or the order changed.
  bool _compute() {
    final needs = <AttentionItem>[];
    final needsOff = <AttentionItem>[];
    final review = <AttentionItem>[];
    final reviewOff = <AttentionItem>[];
    for (final c in _fleet.connections) {
      for (final p in c.agentPanes) {
        final a = FleetAgent(
          machine: c,
          pane: p,
          workspace: c.snapshot.workspace(p.workspaceId),
          work: _fleet.work.recordFor(c.profile.id, p.cwd, paneId: p.id, slug: p.workRecord),
        );
        if (a.status != AgentStatus.blocked && a.status != AgentStatus.done) continue;
        final item = PaneAttention(a);
        if (a.needsYou) {
          needs.add(item);
        } else if (a.status == AgentStatus.blocked) {
          needsOff.add(item);
        } else if (a.toReview) {
          (a.stale ? reviewOff : review).add(item);
        }
      }
    }
    // One card per slug, as the desktop's: a hub synced to two machines is
    // judged on the copy whose worktree is there (else the newer), by the
    // sessions of that machine only.
    final live = [
      for (final c in _fleet.connections)
        if (c.isLive && _fleet.work.of(c.profile.id) != null) (c, _fleet.work.of(c.profile.id)!.records),
    ];
    final copy = <String, (String, WorkRecord)>{};
    for (final (c, recs) in live) {
      for (final r in recs) {
        final cur = copy[r.slug]?.$2;
        if (cur == null || (r.here && !cur.here) || (r.here == cur.here && r.updated.compareTo(cur.updated) > 0)) {
          copy[r.slug] = (c.profile.id, r);
        }
      }
    }
    final records = <WaitingRecord>[];
    for (final (c, recs) in live) {
      AgentStatus status(Pane p) =>
          FleetAgent.statusOf(p, _fleet.work.recordFor(c.profile.id, p.cwd, paneId: p.id, slug: p.workRecord));
      for (final (r, q) in recordsWaitingAlone(recs, c.agentPanes, status)) {
        if (copy[r.slug]?.$1 == c.profile.id) records.add(WaitingRecord(c, r, q));
      }
    }
    for (final s in _sessions?.sessions ?? const <AgentSessionView>[]) {
      final reachable = sessionReachable(s);
      if (sessionBlocked(s)) {
        (reachable ? needs : needsOff).add(SessionAttention(s));
      } else if (sessionToReview(s)) {
        (reachable ? review : reviewOff).add(SessionAttention(s));
      }
    }
    for (final list in [needs, needsOff, review, reviewOff]) {
      list.sort(_longestWaiting);
    }
    var changed =
        !_sameKeys(needs, _needsYou) ||
        !_sameKeys(needsOff, _offlineNeedsYou) ||
        !_sameKeys(review, _toReview) ||
        !_sameKeys(reviewOff, _offlineToReview) ||
        !listEquals(
          [for (final r in records) '${r.key}|${r.question}'],
          [for (final r in _records) '${r.key}|${r.question}'],
        );
    _records = List.unmodifiable(records);
    // Fresh items every time (a reader gets the latest pane and session);
    // listeners only hear of a change they can see.
    _needsYou = List.unmodifiable(needs);
    _offlineNeedsYou = List.unmodifiable(needsOff);
    _toReview = List.unmodifiable(review);
    _offlineToReview = List.unmodifiable(reviewOff);
    if (changed) {
      final perMachine = <String, int>{};
      for (final i in needs) {
        perMachine.update(i.machine.profile.id, (n) => n + 1, ifAbsent: () => 1);
      }
      _perMachine = perMachine;
    }
    // A new request in a session that stays blocked changes no key, only its
    // cue key.
    final cues = {for (final i in needs) i.cueKey};
    final waiting = {...cues, for (final i in needsOff) i.cueKey};
    if (!setEquals(cues, _needsYouKeys) || !setEquals(waiting, _waitingKeys)) {
      _needsYouKeys = Set.unmodifiable(cues);
      _waitingKeys = Set.unmodifiable(waiting);
      changed = true;
    }
    return changed;
  }

  static bool _sameKeys(List<AttentionItem> a, List<AttentionItem> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].key != b[i].key) return false;
    }
    return true;
  }

  static int _longestWaiting(AttentionItem a, AttentionItem b) {
    final x = a.since;
    final y = b.since;
    if (x != null && y != null) {
      final byAge = x.compareTo(y);
      if (byAge != 0) return byAge;
    } else if (x != null || y != null) {
      return x != null ? -1 : 1;
    }
    final byMachine = a.machine.profile.label.compareTo(b.machine.profile.label);
    return byMachine != 0 ? byMachine : a.key.compareTo(b.key);
  }

  @override
  void dispose() {
    _disposed = true;
    _fleet.removeListener(_update);
    _sessions?.removeListener(_update);
    super.dispose();
  }
}

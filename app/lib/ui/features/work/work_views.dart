import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../../../data/models/machine_profile.dart';
import '../../../data/models/work_record.dart';
import '../../../data/repositories/agent_screens.dart' show PaneAgent;
import '../../../data/repositories/fleet_repository.dart';
import '../../../data/words/agent_names.dart';
import '../../../data/repositories/machine_connection.dart';
import '../../../data/repositories/work_records.dart';
import '../../core/kit.dart';
import '../../../data/models/herdr_models.dart' show AgentStatus;
import '../../../data/words/elapsed.dart';
import '../../../data/words/plural.dart';
import '../../support/open_link.dart';
import '../agents/agent_navigation.dart';
import '../../support/step_clock.dart';

// What `work` records say about a pane's feature branch (PR, CI, phases,
// tasks), drawn where the person already looks: a line on the board, chips in
// the agent screen, a sheet one tap down, and the Work page. Design:
// docs/design/work/project/*.dc.html. Quiet by rule: nothing here is louder
// than an agent that needs the person; colour only names a state (CI, a task).

/// A PR's freshness limit: the record's hook looks it up at most every 120 s
/// while an agent works, so older than this says the hook stopped.
// design-lint: allow(raw-duration) an age threshold for a label, not a timer or an animation
const _prStaleAfter = Duration(minutes: 10);

/// A machine whose records were read longer ago than this is stale.
// design-lint: allow(raw-duration) an age threshold for a label, not a timer or an animation
const _readStaleAfter = Duration(minutes: 3);

/// `CI pass`, `CI fail`, `CI running`, `no checks`; `merged`, `closed` once the PR is.
/// A PR the Stop hook has not looked up yet (no `ci`, seen on rei) is `not checked`,
/// never `no checks`, which would claim something unknown.
String ciWord(WorkPr pr) => switch ((pr.state, pr.ci)) {
  ('merged', _) => 'merged',
  ('closed', _) => 'closed',
  (_, 'pass') => 'CI pass',
  (_, 'fail') => 'CI fail',
  (_, 'running') => 'CI running',
  (_, '') => 'not checked',
  _ => 'no checks',
};

/// What a PR in review waits on, in the desktop's words (e85f5ce): a draft or a
/// red PR is not waiting for the person's review.
String reviewWord(WorkPr pr) {
  if (pr.state != 'open') return 'Waiting for review';
  if (pr.review == 'approved') {
    if (pr.ci == 'fail') return 'Approved, CI failed';
    if (pr.conflict) return 'Approved, conflicts with its base';
    return pr.draft ? 'Approved, still a draft' : 'Approved, ready to merge';
  }
  if (pr.review == 'changes_requested') return 'Changes requested';
  if (pr.ci == 'fail') return 'CI failed';
  if (pr.conflict) return 'Conflicts with its base';
  if (pr.draft) return 'Draft, not ready for review';
  return 'Waiting for review';
}

Color ciInk(Ds ds, WorkPr pr) => switch ((pr.state, pr.ci)) {
  ('merged', _) => ds.done,
  ('closed', _) => ds.textMuted,
  (_, 'pass') => ds.done,
  (_, 'fail') => ds.dangerText,
  (_, 'running') => ds.accentText,
  _ => ds.textMuted,
};

/// `phase 2/4 Build`, or the record's status when no change is planned.
String phaseWord(WorkProgress p) => 'phase ${p.phase}/${p.phases}${p.phaseTitle.isEmpty ? '' : ' ${p.phaseTitle}'}';

/// `as of 12m ago` for records last read longer ago than a fresh read allows
/// (the machine is offline or `work feed` fails), else null.
String? asOfWord(DateTime? readAt, DateTime now) {
  if (readAt == null) return null;
  final age = now.difference(readAt);
  return age > _readStaleAfter ? 'as of ${agoWord(age)}' : null;
}

/// `just now`, `4m ago`, `2h ago`, `3d ago`.
String agoWord(Duration d) => d.inMinutes < 1
    ? 'just now'
    : d.inHours < 1
    ? '${d.inMinutes}m ago'
    : d.inDays < 2
    ? '${d.inHours}h ago'
    : '${d.inDays}d ago';

/// The ruler: one 4 dp vertical tick per task, left aligned (verified,
/// ticked, open), the task the work is on taller and in the working colour,
/// phases a wider gap apart. Owner pick (2026-12-17, Antialgorithm's ruler):
/// tall ticks read at a glance where 4 dp segments blurred into a line. A plan
/// too long for the width thins its ticks rather than overflow.
class WorkBar extends StatelessWidget {
  const WorkBar({super.key, required this.progress});

  final WorkProgress progress;

  static const _tick = Gap.xs;
  static const _low = 10.0;
  static const height = 18.0;

  @override
  Widget build(BuildContext context) {
    final ds = context.ds;
    final grid = progress.grid;
    final current = progress.current;
    Color ink(int p, int t) => current == (p, t)
        ? ds.working
        : switch (grid[p][t]) {
            WorkMark.verified => ds.done,
            WorkMark.ticked => Color.lerp(ds.done, ds.surface, .5)!,
            WorkMark.open => ds.controlBorder,
          };
    final phases = [
      for (var p = 0; p < grid.length; p++)
        if (grid[p].isNotEmpty) p,
    ];
    if (phases.isEmpty) return const SizedBox.shrink();
    final tasks = grid.fold(0, (n, p) => n + p.length);
    return ExcludeSemantics(
      child: SizedBox(
        height: height,
        child: LayoutBuilder(
          builder: (context, box) {
            // Keep short plans together. Reserve up to a third of the ruler
            // for phase breaks before compressing the individual task marks.
            final breaks = phases.length - 1;
            final extra = breaks == 0 ? 0.0 : (box.maxWidth / (3 * breaks)).clamp(0.0, Gap.md);
            final room = box.maxWidth - extra * breaks;
            // Sub-dp gaps alias into stripes. Join tasks within each phase
            // at that density, keeping their state and the taller current task.
            final spaced = room / (2 * tasks - 1);
            final tick = spaced < 1 ? room / tasks : spaced.clamp(0.0, _tick);
            final gap = tasks == 1 ? 0.0 : ((room - tasks * tick) / (tasks - 1)).clamp(0.0, Gap.xs);
            return Row(
              children: [
                for (final p in phases) ...[
                  if (p != phases.first) SizedBox(width: gap + extra),
                  for (var t = 0; t < grid[p].length; t++) ...[
                    if (t > 0 && gap > 0) SizedBox(width: gap),
                    SizedBox(
                      width: tick,
                      height: current == (p, t) ? height : _low,
                      child: ColoredBox(color: ink(p, t)),
                    ),
                  ],
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The board's work line: `#412 CI running · phase 2/4 Build 5/9`, the task
/// bar, and (with [showNow]) `Now 2.4 …`. A tap opens the work sheet.
class WorkLine extends StatelessWidget {
  const WorkLine({super.key, required this.record, required this.machine, this.showNow = true, this.paneId});

  final WorkRecord record;
  final MachineConnection machine;
  final bool showNow;

  /// The pane whose row this is: the sheet says `Lead` when it is the lead's.
  final String? paneId;

  @override
  Widget build(BuildContext context) {
    final ds = context.ds;
    final pr = record.pr;
    final p = record.progress;
    final caption = Type.caption.copyWith(color: ds.textMuted);
    final now = p?.firstOpen ?? (record.next.isEmpty ? null : record.next);
    final said = [
      if (pr != null) '#${pr.number} ${ciWord(pr)}' else 'no PR',
      if (p != null && p.total > 0) '${phaseWord(p)}, ${p.done} of ${p.total} tasks',
      if (showNow && now != null) 'now $now',
    ].join(', ');
    final planned = p != null && p.total > 0;
    // A machine whose last read is old (offline, or `work feed` failing) shows
    // what it last said, marked, as the desktop's Board does (`as of 12m ago`).
    final readAt = context.read<FleetRepository?>()?.work.of(machine.profile.id)?.readAt;
    Widget asOf(Widget? before) => MinuteBuilder(
      builder: (context, now) {
        final stale = asOfWord(readAt, now);
        return Wrap(
          spacing: Gap.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ?before,
            if (stale != null) Text(stale, style: caption),
          ],
        );
      },
    );
    return PressBuilder(
      minTapSize: kMinTap,
      semanticLabel: 'Work: $said',
      onTap: () => unawaited(showWorkSheet(context, machine, record.slug, paneId: paneId)),
      builder: (context, pressed) => Container(
        color: pressed ? ds.pressTint : null,
        padding: const EdgeInsets.symmetric(vertical: Gap.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (pr != null)
              asOf(
                Wrap(
                  spacing: Gap.sm,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('#${pr.number}', style: Mono.small.copyWith(color: ds.textSecondary)),
                    Text(ciWord(pr), style: caption.copyWith(color: ciInk(ds, pr))),
                  ],
                ),
              )
            else if (!planned)
              asOf(Text('Work details', style: caption))
            else
              asOf(null),
            if (planned)
              Row(
                children: [
                  Expanded(
                    child: Text(phaseWord(p), maxLines: 1, overflow: TextOverflow.ellipsis, style: caption),
                  ),
                  const SizedBox(width: Gap.sm),
                  Text('${p.done}/${p.total}', style: Mono.small.copyWith(color: ds.textSecondary)),
                ],
              ),
            if (p != null && p.grid.isNotEmpty) ...[const SizedBox(height: Gap.sm), WorkBar(progress: p)],
            if (showNow && now != null) ...[
              const SizedBox(height: Gap.xs + Gap.hair),
              Text.rich(
                TextSpan(
                  text: 'Now ',
                  children: [
                    TextSpan(
                      text: now,
                      // design-lint: allow(raw-type) colour only, the size and weight come from the line
                      style: TextStyle(color: ds.text),
                    ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: caption,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The agent screen's status block, between hairlines under the bar
/// (Unslop's Agent): what it is on now, the big task count and the PR's
/// word, the ruler, and the phase. One line (`Work · active`, the PR) when the
/// record has no plan. A tap opens the work sheet. Nothing when the folder
/// has no record.
class WorkStatus extends StatelessWidget {
  const WorkStatus({super.key, required this.machine, required this.cwd, this.paneId});

  final MachineConnection machine;
  final String? cwd;

  /// The session's terminal pane: the sheet says `Lead` when it is the lead's.
  final String? paneId;

  @override
  Widget build(BuildContext context) {
    // A session hosted without the fleet (a preview, a test) has no records to show.
    final work = context.read<FleetRepository?>()?.work;
    if (work == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: work,
      builder: (context, _) {
        final slug = paneId == null ? null : machine.paneById(paneId!)?.workRecord;
        final r = work.recordFor(machine.profile.id, cwd, paneId: paneId, slug: slug);
        return r == null ? const SizedBox.shrink() : _block(context, r);
      },
    );
  }

  Widget _block(BuildContext context, WorkRecord r) {
    final ds = context.ds;
    final pr = r.pr;
    final p = r.progress;
    final planned = p != null && p.total > 0;
    final caption = Type.caption.copyWith(color: ds.textSecondary);
    final now = p?.firstOpen ?? (r.next.isEmpty ? null : r.next);
    final head = planned && now != null ? now : (r.status.isEmpty ? 'Work' : 'Work · ${r.statusWord}');
    // On the count row when there is one, so the task gets the whole width at 320 dp and large text.
    final prWord = pr == null
        ? null
        : Text('#${pr.number} ${ciWord(pr)}', style: Mono.fact.copyWith(color: ciInk(ds, pr)));
    final said = [
      head,
      if (pr != null) 'pull request ${pr.number}, ${ciWord(pr)}',
      if (planned) '${p.done} of ${p.total} tasks, ${phaseWord(p)}',
    ].join(', ');
    return PressBuilder(
      minTapSize: kMinTap,
      semanticLabel: 'Work details: $said',
      onTap: () => unawaited(showWorkSheet(context, machine, r.slug, paneId: paneId)),
      builder: (context, pressed) => Container(
        margin: const EdgeInsets.only(left: Gap.gutter, top: Gap.sm, right: Gap.gutter),
        padding: const EdgeInsets.symmetric(vertical: Gap.md),
        decoration: BoxDecoration(
          color: pressed ? ds.pressTint : null,
          border: Border.symmetric(horizontal: BorderSide(color: ds.hairline)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(
                  child: Text(
                    head,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Type.row.copyWith(color: ds.text),
                  ),
                ),
                if (!planned && prWord != null) ...[const SizedBox(width: Gap.sm), prWord],
              ],
            ),
            if (planned) ...[
              const SizedBox(height: Gap.xs),
              // The PR word moves under the count when both do not fit (320 dp, large text), never cut.
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.end,
                spacing: Gap.sm,
                children: [
                  Text.rich(
                    TextSpan(
                      text: '${p.done}',
                      style: Mono.count.copyWith(color: ds.text),
                      children: [
                        TextSpan(
                          text: ' of ${p.total} tasks',
                          style: Mono.fact.copyWith(color: ds.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  if (prWord != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Gap.hair),
                      child: prWord,
                    ),
                ],
              ),
              if (p.grid.isNotEmpty) ...[const SizedBox(height: Gap.sm), WorkBar(progress: p)],
              const SizedBox(height: Gap.sm),
              Text(
                'Phase ${p.phase} of ${p.phases}${p.phaseTitle.isEmpty ? '' : ', ${p.phaseTitle}'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: caption,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The record [slug] of [machine], kept current while the sheet is open.
/// [paneId]: the session it was opened from, when one.
Future<void> showWorkSheet(BuildContext context, MachineConnection machine, String slug, {String? paneId}) {
  final work = context.read<FleetRepository>().work;
  return showAppSheet<void>(
    context,
    builder: (ctx) => ListenableBuilder(
      listenable: work,
      builder: (context, _) {
        final read = work.of(machine.profile.id);
        final r = read?.records.where((x) => x.slug == slug).firstOrNull;
        if (r == null) {
          return const SheetScaffold(
            kind: SheetKind.list,
            child: EmptyState.inline('This work record is gone from the machine.'),
          );
        }
        final url = r.pr?.url;
        // No sheet title: the body leads with the desktop work panel's header
        // ('Work · machine', then the title large), where a list sheet's
        // title is a small grey label.
        return SheetScaffold(
          kind: SheetKind.list,
          actions: [
            if (url != null && url.startsWith('https://'))
              AppButton(
                label: 'Open PR',
                icon: LucideIcons.gitPullRequest,
                kind: AppButtonKind.secondary,
                onPressed: () => unawaited(openInBrowser(url)),
              ),
          ],
          child: _WorkSheetBody(record: r, machine: machine, read: read!, paneId: paneId),
        );
      },
    ),
  );
}

class _WorkSheetBody extends StatefulWidget {
  const _WorkSheetBody({required this.record, required this.machine, required this.read, this.paneId});

  final WorkRecord record;
  final MachineConnection machine;
  final MachineWork read;
  final String? paneId;

  @override
  State<_WorkSheetBody> createState() => _WorkSheetBodyState();
}

class _WorkSheetBodyState extends State<_WorkSheetBody> {
  /// The phase shown open: the current one until the person picks.
  String? _open;
  bool _picked = false;

  @override
  Widget build(BuildContext context) {
    final ds = context.ds;
    final r = widget.record;
    final pr = r.pr;
    final p = r.progress;
    final now = DateTime.now();
    // A lanes change has one phase list, the base's, whichever record on it
    // this is (base, lane or linked), as the desktop's Work tab.
    final base = laneBaseOf(widget.read.records, r);
    final lanes = {for (final l in base == null ? const <WorkLane>[] : workLanesOf(widget.read.records, base)) l.id: l};
    final onLanes = lanes.isNotEmpty;
    final own = r.lanePhases.toSet();
    final phases = onLanes ? base!.phases : r.phases;
    final shownProgress = onLanes ? base!.progress : p;
    final currentPhase = onLanes ? own.firstOrNull : phases.where((ph) => ph.tasks.any((t) => !t.done)).firstOrNull?.id;
    final open = _picked ? _open : currentPhase;
    // As the desktop's Work tab: `Lead` on the lead's own session, and a
    // lane's link to its lead.
    final isLead = widget.paneId != null && r.leadTerminal == widget.paneId;
    // The session it was opened from: its agent and model, as the desktop's
    // `Work · iki · sh · claude · opus 5.5` (f42efc1).
    final from = widget.paneId == null ? null : widget.machine.paneById(widget.paneId!);
    final model = from == null ? null : widget.read.models.of(FleetAgent.kindOf(from), from.cwd);
    final kind = from == null ? null : FleetAgent.kindOf(from);
    final agent = kind == null ? null : agentModelWords(kind, model);
    final parent = r.laneParent == null ? null : widget.read.records.where((x) => x.slug == r.laneParent).firstOrNull;
    final toLead = _paneTap(parent?.leadTerminal);
    final readAge = now.difference(widget.read.readAt);
    final label = Type.secondary.copyWith(color: ds.textMuted);
    final value = Type.secondary.copyWith(color: ds.text);

    Widget field(String name, Widget v) => Padding(
      padding: const EdgeInsets.only(bottom: Gap.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: Gap.xxl * 2 + Gap.sm,
            child: Text(name, style: label),
          ),
          const SizedBox(width: Gap.md),
          Expanded(child: v),
        ],
      ),
    );

    // A merged or closed PR is final: its state said once, no CI, review or
    // check age (it read `#21 closed · closed`, `stale · checked 25m ago`).
    final prOver = pr != null && (pr.state == 'merged' || pr.state == 'closed');
    final checked = prOver ? null : pr?.checkedAt;
    final prAge = checked == null ? null : now.difference(checked);
    final running = [...r.running, if (r.subagents > 0) r.subagents == 1 ? '1 subagent' : '${r.subagents} subagents'];
    // The sheet's own inset (4) plus 16 puts the header and rows on the
    // 20 gutter its actions use.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Gap.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  // As the desktop's `Lead · iki · ichi` and its Board cards: the
                  // computer, then the machine on it (desktop f8c53f4).
                  '${isLead ? 'Lead' : 'Work'} · ${[?_otherComputer(widget.machine.profile), widget.machine.profile.label, ?agent].join(' · ')}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Type.caption.copyWith(color: ds.textMuted),
                ),
              ),
              const SizedBox(width: Gap.md),
              Text(
                [r.statusWord, if (readAge > _readStaleAfter) 'read ${agoWord(readAge)}'].join(' · '),
                style: Type.captionStrong.copyWith(color: r.status == 'blocked' ? ds.blockedText : ds.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: Gap.xs),
          Semantics(
            header: true,
            child: Text(r.title, style: Type.title.copyWith(color: ds.text)),
          ),
          if (r.laneParent != null)
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Lane · phase ${r.lanePhases.firstOrNull ?? ''} of ${parent?.title ?? r.laneParent}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: label,
                  ),
                ),
                if (toLead != null) ...[
                  const SizedBox(width: Gap.md),
                  Semantics(
                    button: true,
                    label: 'Open the lead session',
                    excludeSemantics: true,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: toLead,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: kMinTap, minWidth: kMinTap),
                        child: Align(
                          alignment: Alignment.centerRight,
                          widthFactor: 1,
                          child: Text(
                            'Lead',
                            style: Type.secondary.copyWith(
                              color: ds.text,
                              decoration: TextDecoration.underline,
                              decorationColor: ds.text,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          if (r.summary.isNotEmpty) ...[
            const SizedBox(height: Gap.xs),
            Text(r.summary, style: Type.secondary.copyWith(color: ds.textSecondary)),
          ],
          const SizedBox(height: Gap.lg),
          field(
            'PR',
            pr == null
                ? Text('no PR', style: label)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: '#${pr.number}',
                              style: Mono.small.copyWith(color: ds.text),
                            ),
                            if (prOver)
                              TextSpan(
                                text: ' ${ciWord(pr)}',
                                // design-lint: allow(raw-type) colour only, the size and weight come from the line
                                style: TextStyle(color: ciInk(ds, pr)),
                              )
                            else ...[
                              TextSpan(text: ' ${pr.draft ? 'draft' : pr.state} · '),
                              TextSpan(
                                text: ciWord(pr),
                                // design-lint: allow(raw-type) colour only, the size and weight come from the line
                                style: TextStyle(color: ciInk(ds, pr)),
                              ),
                            ],
                            if (!prOver && pr.review.isNotEmpty) TextSpan(text: ' · ${pr.review.replaceAll('_', ' ')}'),
                            if (!prOver && pr.conflict)
                              TextSpan(
                                text: ' · conflict',
                                // design-lint: allow(raw-type) colour only, the size and weight come from the line
                                style: TextStyle(color: ds.dangerText),
                              ),
                          ],
                        ),
                        style: value,
                      ),
                      if (prAge != null)
                        Text(
                          prAge > _prStaleAfter ? 'stale · checked ${agoWord(prAge)}' : 'checked ${agoWord(prAge)}',
                          style: Type.caption.copyWith(color: prAge > _prStaleAfter ? ds.blockedText : ds.textMuted),
                        ),
                    ],
                  ),
          ),
          // No row for a ticket that is not there (desktop f8c53f4).
          if (r.tickets.isNotEmpty)
            field('Ticket', Text(r.tickets.join(', '), style: Mono.small.copyWith(color: ds.text))),
          if (r.branch.isNotEmpty) field('Branch', Text(r.branch, style: Mono.small.copyWith(color: ds.text))),
          // Work without an OpenSpec change has no progress to show; saying
          // so was a line of noise on most sheets (the desktop Board dropped it too).
          if (shownProgress != null)
            field(
              'Progress',
              Text(
                [
                  if (onLanes) ...[
                    if (lanes.values.where((l) => laneAtWork(l, _session(l))).length case final n when n > 0)
                      '${countOf(n, 'lane')} running',
                    '${lanes.values.where((l) => l.state == 'merged' || l.state == 'done').length}/${lanes.length} phases done',
                  ] else
                    'phase ${shownProgress.phase}/${shownProgress.phases}',
                  'tasks ${shownProgress.done}/${shownProgress.total}',
                  if (shownProgress.verified > 0) 'verified ${shownProgress.verified}',
                ].join(' · '),
                style: value,
              ),
            ),
          if (phases.isNotEmpty) ...[
            const SizedBox(height: Gap.sm),
            Text(
              shownProgress?.change == null
                  ? 'Phases'
                  : '${onLanes ? 'Phases' : 'OpenSpec'} · ${shownProgress!.change}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Type.labelStrong.copyWith(color: ds.textMuted),
            ),
            const SizedBox(height: Gap.xs),
            for (final ph in phases) ...[
              _PhaseRow(
                phase: ph,
                current: onLanes ? own.contains(ph.id) : ph.id == currentPhase,
                lane: lanes[ph.id],
                session: switch (lanes[ph.id]) {
                  final l? => _session(l),
                  null => null,
                },
                onLane: _laneTap(lanes[ph.id], own),
                open: ph.id == open,
                onTap: () => setState(() {
                  _picked = true;
                  _open = open == ph.id ? null : ph.id;
                }),
              ),
              if (ph.id == open) _PhaseTasks(phase: ph),
            ],
          ],
          const SizedBox(height: Gap.md),
          if (p?.firstOpen != null || r.next.isNotEmpty) field('Next', Text(p?.firstOpen ?? r.next, style: value)),
          if (running.isNotEmpty)
            field('Running', Text(running.join(' · '), style: Mono.small.copyWith(color: ds.text))),
          if (r.pending && r.handoffFor != null)
            field('Handoff', Text('waiting: ${r.handoffFor}', style: value))
          else if (r.handoffPolicy == 'auto')
            field(
              'Handoff',
              Text(
                r.handoffTokens == null
                    ? 'auto at phase end'
                    : 'auto at phase end or ${r.handoffTokens! ~/ 1000}k tokens',
                style: value,
              ),
            ),
          const SizedBox(height: Gap.md),
        ],
      ),
    );
  }

  /// Opens the session in pane [id] of this machine, when it is there.
  VoidCallback? _paneTap(String? id) {
    final pane = id == null ? null : widget.machine.paneById(id);
    if (pane == null) return null;
    return () {
      Navigator.of(context).pop();
      unawaited(openAgent(context, PaneAgent(widget.machine.profile.id, pane.id)));
    };
  }

  /// Opens the session of a lane other than this record's, when one of its
  /// panes is on this machine, as the desktop's lane state opens its tab.
  AgentStatus? _session(WorkLane l) => laneSession(l, widget.machine.snapshot.panes);

  VoidCallback? _laneTap(WorkLane? l, Set<String> own) {
    final wt = l?.record?.worktree;
    if (wt == null || own.contains(l!.id)) return null;
    final w = normWorkPath(wt);
    final pane = widget.machine.snapshot.panes.where((x) {
      final c = normWorkPath(x.cwd);
      return x.agent != null && (c == w || c.startsWith('$w/'));
    }).firstOrNull;
    if (pane == null) return null;
    return () {
      Navigator.of(context).pop();
      unawaited(openAgent(context, PaneAgent(widget.machine.profile.id, pane.id)));
    };
  }
}

class _PhaseRow extends StatelessWidget {
  const _PhaseRow({
    required this.phase,
    required this.current,
    required this.open,
    required this.onTap,
    this.lane,
    this.session,
    this.onLane,
  });

  final WorkPhase phase;

  /// What the lane's session does ([laneSession]): a lane that waits on the
  /// person says `needs you`, a live one whose session stopped says so.
  final AgentStatus? session;

  /// The phase the work is on; on a lanes change, this record's own lane.
  final bool current;

  /// Its lane on a lanes change: the state said on the row.
  final WorkLane? lane;

  /// Opens the lane's session (its state word is the target).
  final VoidCallback? onLane;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ds = context.ds;
    final l = lane;
    final complete = l != null
        ? l.state == 'merged' || l.state == 'done'
        : phase.tasks.isNotEmpty && phase.done == phase.tasks.length;
    final asks = l != null && session == AgentStatus.blocked;
    final stopped =
        l != null &&
        !asks &&
        liveLaneStates.contains(l.state) &&
        session != null &&
        session != AgentStatus.working &&
        session != AgentStatus.unknown;
    final word = l == null
        ? null
        : asks
        ? 'needs you'
        : stopped
        ? 'stopped'
        : (l.state == 'waiting' ? laneWaitWord(l.waits) : l.state);
    final wordInk = l == null
        ? null
        : asks
        ? ds.blockedText
        : stopped
        ? ds.textMuted
        : liveLaneStates.contains(l.state)
        ? ds.working
        : complete
        ? ds.done
        : ds.textMuted;
    // The agent the lane runs on (desktop fc78d7c), after the phase's name.
    final who = l?.record?.laneAgent;
    return Semantics(
      button: true,
      expanded: open,
      child: PressBuilder(
        onTap: onTap,
        builder: (context, pressed) => Container(
          constraints: const BoxConstraints(minHeight: kMinTap),
          padding: const EdgeInsets.symmetric(horizontal: Gap.md),
          decoration: BoxDecoration(
            color: pressed ? ds.fillPressed : (current ? ds.accentWash : ds.fill),
            borderRadius: BorderRadius.circular(Radii.xs),
          ),
          margin: const EdgeInsets.only(bottom: Gap.xs),
          child: Row(
            children: [
              SizedBox(
                width: IconSize.row,
                child: Icon(
                  open ? LucideIcons.chevronUp : LucideIcons.chevronDown,
                  size: IconSize.inline,
                  color: ds.textSecondary,
                ),
              ),
              const SizedBox(width: Gap.sm),
              Expanded(
                child: Text(
                  who == null ? phase.name : '${phase.name} · $who',
                  style: (current ? Type.secondaryStrong : Type.secondary).copyWith(
                    color: complete || current || liveLaneStates.contains(l?.state) ? ds.text : ds.textSecondary,
                  ),
                ),
              ),
              if (word != null) ...[
                const SizedBox(width: Gap.sm),
                Flexible(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onLane,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: kMinTap),
                      child: Align(
                        alignment: Alignment.centerRight,
                        widthFactor: 1,
                        child: Text(
                          word,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Type.caption.copyWith(
                            color: wordInk,
                            decoration: onLane == null ? null : TextDecoration.underline,
                            decorationColor: wordInk,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(width: Gap.sm),
              Text('${phase.done}/${phase.tasks.length}', style: Mono.small.copyWith(color: ds.textMuted)),
            ],
          ),
        ),
      ),
    );
  }
}

class _PhaseTasks extends StatelessWidget {
  const _PhaseTasks({required this.phase});

  final WorkPhase phase;

  @override
  Widget build(BuildContext context) {
    final ds = context.ds;
    final current = phase.tasks.where((t) => !t.done).firstOrNull;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.md, Gap.xs, Gap.md, Gap.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final t in phase.tasks)
            Padding(
              padding: const EdgeInsets.only(bottom: Gap.xs + Gap.hair),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: Gap.lg,
                    child: Text(
                      t.failed
                          ? '!'
                          : t == current
                          ? '›'
                          : (t.done ? '✓' : ''),
                      style: Mono.small.copyWith(
                        color: t.failed
                            ? ds.dangerText
                            : t == current
                            ? ds.working
                            : t.verified
                            ? ds.done
                            : t.done
                            ? Color.lerp(ds.done, ds.surface, .5)
                            : ds.textTertiary,
                      ),
                    ),
                  ),
                  const SizedBox(width: Gap.sm),
                  Text(t.id, style: Mono.small.copyWith(color: ds.textMuted)),
                  const SizedBox(width: Gap.sm),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          if (t.failed)
                            TextSpan(
                              text: 'Check failed · ',
                              style: Type.secondaryStrong.copyWith(color: ds.dangerText),
                            )
                          else if (t.checked && !t.done)
                            TextSpan(
                              text: 'Needs verification · ',
                              style: Type.secondaryStrong.copyWith(color: ds.text),
                            ),
                          TextSpan(text: t.title),
                        ],
                      ),
                      style: Type.secondary.copyWith(
                        color: t == current ? ds.text : (t.done ? ds.textSecondary : ds.textMuted),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Every machine's records, by machine: status, branch, PR and CI, phase and
/// tasks, and the lanes of a change run in parallel. Opened from the board's
/// footer; a record opens its sheet.
class WorkScreen extends StatelessWidget {
  const WorkScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ds = context.ds;
    final fleet = context.read<FleetRepository>();
    return Scaffold(
      backgroundColor: ds.bg,
      body: ListenableBuilder(
        listenable: fleet.work,
        builder: (context, _) {
          final now = DateTime.now();
          final machines = [
            for (final c in fleet.connections)
              if (fleet.work.of(c.profile.id) case final read?) (c, read),
          ];
          final all = [for (final (_, read) in machines) ...read.records.where((r) => r.laneParent == null)];
          // A machine never read and not reachable: its work is missing, not absent (desktop Board header).
          final unread = [
            for (final c in fleet.connections)
              if (!c.isLive && fleet.work.of(c.profile.id) == null) c.profile.label,
          ];
          final active = all.where((r) => r.status == 'active' || r.status == 'blocked').length;
          final review = all.where((r) => r.status == 'review').length;
          // Ready PRs lead the page across machines (the board's `PRs ready` lands here), once each, and
          // leave their machine's list.
          final seen = <String>{};
          final readyRows = [
            for (final (machine, read) in machines)
              for (final r in read.records)
                if (r.prReady && r.laneParent == null && seen.add(r.pr!.url ?? '${r.slug}#${r.pr!.number}'))
                  (machine, read, r),
          ];
          final ready = readyRows.length;
          return CustomScrollView(
            slivers: [
              SliverLargeTitle(
                title: 'Work',
                subtitle: Text(
                  [
                    if (ready > 0) '${countOf(ready, 'PR')} ready',
                    if (active > 0) '$active active',
                    if (review > 0) '$review review',
                    if (active + review == 0) countOf(all.length, 'record'),
                  ].join(' · '),
                  style: Type.secondary.copyWith(color: ds.textSecondary),
                ),
              ),
              if (machines.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: EmptyState(
                    title: 'No work records',
                    message: 'Machines whose work command has feed show their records here.',
                  ),
                ),
              if (readyRows.isNotEmpty) ...[
                const SliverToBoxAdapter(child: SectionLabel(label: 'Ready for you')),
                SliverList.list(
                  children: [
                    for (final (machine, read, r) in readyRows)
                      _WorkRow(
                        record: r,
                        machine: machine,
                        lanes: read.records.where((l) => l.laneParent == r.slug).toList(),
                      ),
                  ],
                ),
              ],
              for (final (machine, read) in machines) ...[
                SliverToBoxAdapter(
                  child: SectionLabel(
                    label: machine.profile.label,
                    trailing: Text(
                      !machine.isLive || now.difference(read.readAt) > _readStaleAfter
                          ? 'stale · read ${agoWord(now.difference(read.readAt))}'
                          : 'read ${agoWord(now.difference(read.readAt))}',
                      style: Type.caption.copyWith(
                        color: !machine.isLive || now.difference(read.readAt) > _readStaleAfter
                            ? ds.blockedText
                            : ds.textMuted,
                      ),
                    ),
                  ),
                ),
                SliverList.list(
                  children: [
                    for (final r in _ordered(read.records))
                      if (!r.prReady)
                        _WorkRow(
                          record: r,
                          machine: machine,
                          lanes: read.records.where((l) => l.laneParent == r.slug).toList(),
                        ),
                  ],
                ),
              ],
              // Its own section, as a read machine's, so the reason is never cut off in the subtitle.
              for (final label in unread)
                SliverToBoxAdapter(
                  child: SectionLabel(
                    label: label,
                    trailing: Text('unreachable, not shown', style: Type.caption.copyWith(color: ds.textMuted)),
                  ),
                ),
              SliverToBoxAdapter(child: SizedBox(height: MediaQuery.paddingOf(context).bottom + Gap.xl)),
            ],
          );
        },
      ),
    );
  }

  /// Parents only, what needs a person first: blocked, review, active, idle, done.
  static List<WorkRecord> _ordered(List<WorkRecord> records) {
    const rank = {'blocked': 0, 'review': 1, 'active': 2, 'idle': 3};
    return records.where((r) => r.laneParent == null).toList()
      ..sort((a, b) => (rank[a.status] ?? 4).compareTo(rank[b.status] ?? 4));
  }
}

class _WorkRow extends StatelessWidget {
  const _WorkRow({required this.record, required this.machine, required this.lanes});

  final WorkRecord record;
  final MachineConnection machine;
  final List<WorkRecord> lanes;

  @override
  Widget build(BuildContext context) {
    final ds = context.ds;
    final r = record;
    final pr = r.pr;
    final p = r.progress;
    final caption = Type.caption.copyWith(color: ds.textMuted);
    return PressRow(
      onTap: () => unawaited(showWorkSheet(context, machine, r.slug)),
      padding: const EdgeInsets.symmetric(horizontal: Gap.gutter - PressRow.inset, vertical: Gap.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  r.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Type.row.copyWith(color: ds.text),
                ),
              ),
              const SizedBox(width: Gap.sm),
              // The state is a fact, in Martian like every fact in the ledger; what is moving is bright.
              Text(
                // A finished row says the day, as the desktop's Done cards: `merged today`, `done Mon`.
                switch ((r.status, r.doneAt)) {
                  ('done', final at?) =>
                    '${pr?.state == 'merged' ? 'merged' : 'done'} ${formatDay(at, DateTime.now())}',
                  _ => r.statusWord,
                },
                style: Mono.fact.copyWith(
                  color: switch (r.status) {
                    'blocked' => ds.blockedText,
                    'active' => ds.text,
                    _ => ds.textMuted,
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: Gap.hair),
          // Outcome only: the branch is one tap down, in the sheet (beside the PR it was squeezed to `fe…`).
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        pr == null
                            ? 'no PR'
                            // A row in review says what its PR waits on, as the desktop's Review card.
                            : '#${pr.number} ${r.prReady || r.status == 'review' ? reviewWord(pr) : ciWord(pr)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: pr != null ? caption.copyWith(color: ciInk(ds, pr)) : caption,
                      ),
                    ),
                    if (p != null && p.total > 0) ...[
                      const SizedBox(width: Gap.sm),
                      Text(
                        p.phases > 1 ? '${p.phase}/${p.phases} · ${p.done}/${p.total}' : '${p.done}/${p.total}',
                        style: Mono.fact.copyWith(color: ds.textSecondary),
                      ),
                    ],
                  ],
                ),
              ),
              // A PR ready for the person opens from its row: the second tap from the board's `PRs ready`.
              if (r.prReady && (pr!.url?.startsWith('https://') ?? false))
                TextAction(label: 'Open PR', onTap: () => unawaited(openInBrowser(pr.url!))),
            ],
          ),
          for (final l in lanes)
            Padding(
              padding: const EdgeInsets.only(left: Gap.md, top: Gap.hair),
              child: Row(
                children: [
                  Text('p${l.lanePhases.join(',')}', style: Mono.small.copyWith(color: ds.textSecondary)),
                  const SizedBox(width: Gap.sm),
                  Expanded(
                    child: Text(
                      l.progress?.phaseTitle ?? l.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: caption,
                    ),
                  ),
                  Text(l.laneState, style: caption.copyWith(color: l.laneState == 'merged' ? ds.done : ds.textMuted)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// The header of the board's rows on one piece of work (a work group): the
/// work's title, how many sessions are on it, its branch and ticket, and its
/// work line. A tap opens the lead session ([onTap]), a long press the work.
class WorkGroupHeader extends StatelessWidget {
  const WorkGroupHeader({
    super.key,
    required this.record,
    required this.machine,
    required this.count,
    this.running,
    this.merged = 0,
    this.laneCount = 0,
    this.working = 0,
    this.queued = const [],
    this.handedOff = 0,
    required this.onTap,
    this.expanded = false,
    this.onToggle,
  });

  final WorkRecord record;
  final MachineConnection machine;
  final int count;

  /// Lanes at work, said in place of the session count on a lanes change,
  /// as the desktop's header does; null when the work runs no lanes.
  final int? running;

  /// Of [laneCount] lanes, those merged: said while none runs.
  final int merged;
  final int laneCount;

  /// Sessions at work, said in place of the count on work without lanes.
  final int working;

  /// Lanes no session runs yet. Said in the header, not as rows: a lane row
  /// looked like an agent (owner, redesign 2026-12). Merged lanes are done and quiet.
  final List<WorkLane> queued;

  /// Sessions that handed off and are not listed: said, so nothing is cut silently.
  final int handedOff;

  /// Opens the group's lead session: the person taps the work to reach its agent.
  final VoidCallback onTap;

  /// Shows or hides the group's session rows; [expanded] says which.
  final bool expanded;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    return ListRow(
      title: record.title,
      // The title is the only name of the work: one line cut it to a stub at
      // 320 dp and large text.
      titleMaxLines: 2,
      // The count leads the line, not a trailing slot: on a 320 dp phone at
      // large text a trailing word squeezed the work line under it to nothing.
      // The branch goes last: it is long and often the title's slug, so it is
      // what gets cut, not the ticket.
      subtitle: [
        // As the desktop: lanes at work, else how many merged, else
        // sessions at work, else sessions.
        if (running case final n? when n > 0)
          '$n running'
        else if (running != null && laneCount > 0)
          '$merged/$laneCount merged'
        else if (running == null && working > 0)
          '$working working'
        else
          countOf(count, 'session'),
        if (queued.isNotEmpty) _queuedWords(queued),
        if (handedOff > 0) '$handedOff handed off',
        ...record.tickets.take(1),
        if (record.branch.isNotEmpty) record.branch,
      ].join(' · '),
      below: WorkLine(record: record, machine: machine, showNow: false),
      trailing: onToggle == null
          ? null
          : CircleButton(
              icon: expanded ? LucideIcons.chevronUp : LucideIcons.chevronDown,
              tooltip: expanded ? 'Hide sessions' : 'Show sessions',
              onPressed: onToggle,
            ),
      onTap: onTap,
      onLongPress: () => unawaited(showWorkSheet(context, machine, record.slug)),
    );
  }
}

/// `2 lanes queued`, and what they wait for when they all wait for the same
/// phases (`after Foundation`); the Work sheet says it per phase.
String _queuedWords(List<WorkLane> queued) {
  final waits = queued.first.waits;
  final same = waits.isNotEmpty && queued.every((l) => l.waits.join('\n') == waits.join('\n'));
  return '${countOf(queued.length, 'lane')} queued${same ? ' ${laneWaitWord(waits)}' : ''}';
}

/// The board's last row: `Work · 4 active · 1 review`, opening the Work page.
/// Nothing while no machine has records, so a board without `work` looks as
/// it always did.
class WorkFooter extends StatelessWidget {
  const WorkFooter({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fleet = context.read<FleetRepository>();
    return ListenableBuilder(
      listenable: fleet.work,
      builder: (context, _) {
        final all = [
          for (final c in fleet.connections)
            ...?fleet.work.of(c.profile.id)?.records.where((r) => r.laneParent == null),
        ];
        if (all.isEmpty) return const SizedBox.shrink();
        final active = all.where((r) => r.status == 'active' || r.status == 'blocked').length;
        final review = all.where((r) => r.status == 'review').length;
        return Padding(
          padding: const EdgeInsets.only(top: Gap.md),
          child: ListRow(
            title: 'Work',
            subtitle: [
              if (active > 0) '$active active',
              if (review > 0) '$review review',
              if (active + review == 0) countOf(all.length, 'record'),
            ].join(' · '),
            onTap: onTap,
          ),
        );
      },
    );
  }
}

/// The computer [p] runs on when it is not the machine itself (`iki` for a
/// WSL distro `ichi` on it), else null ([MachineProfile.computer]).
String? _otherComputer(MachineProfile p) {
  final c = p.computer;
  return c == null || c == p.label.trim().toLowerCase() ? null : c;
}

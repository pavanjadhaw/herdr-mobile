# Desktop parity: work, lanes and the lead

The owner wants the phone to show what herdr desktop shows about work, always.
When a desktop work mod or a `work feed` field changes, diff it against this
list, change the phone the same day, check it on the S23 against a live run,
and update the row. Desktop code: the dotfiles' `windows/.config/herdr-app/mods`
(`host-side/main.js` the sidebar, `work-panel/main.js` + `data.js` the Work
tab, `host-bar/work.js` the feed reader). A live record to check against:
`wsl.exe -d <distro> -- bash -lc 'work feed'` and `hc get <address>` on the
machine that runs it.

| Desktop | Phone | How it was checked |
| --- | --- | --- |
| A work group: one header per change, its sessions under it | Board, `workGroups` (`agents_grouping.dart`) | Tests `agents_grouping_test.dart`; S23, live lanes run, 2026-12-17 |
| The lead (`work.role=lead` label, else `record.lead.terminal`) sorts first in its group, after what needs you | Board, `BoardLayout.together` | Test "the work's lead"; S23: lead row first, 2026-12-17 |
| The lead's row is named `Lead` (its tab title goes stale) and its state slot says its own state (`idle 40m`, working) | Board, `WorkGroup.names`; the time slot as any row | Test "the lead comes first, named Lead"; S23, 2026-12-18 |
| A lane row's state (reviewing, fixing, resolving) in its state slot; `running` shows the time | Same slot, same rule | Test `rev=Unit: l1 [reviewing]` |
| One row per lane while a reviewer replaces its session | `WorkGroup.hidden` | Test |
| Header `N running` counts lanes whose session here works (a lane with no session here, by its state); none running: `M/N merged`. Then `phase 7/7 · tasks 18/21` | `WorkGroupHeader` (`laneAtWork`, `WorkGroup.merged`) | Tests "a lane at work"; S23 against the desktop row, 2026-12-18 |
| Work tab header `Lead · <machine> · <computer>` from the lead's terminal, else `Work · …` | Work sheet header (`work_views.dart`): `Lead · ichi · iki` | S23 from the lead's pane and from a lane's, 2026-12-17 |
| A lane's Work tab: `Lane · phase N of <base>` with a `Lead` link | Work sheet, `Lead` opens the lead's pane | S23: the link opened the lead, 2026-12-17 |
| The change's phase list, each with its lane state or `after X`; a live lane whose session stopped says `stopped`, a lane that waits on the person `needs you` | Work sheet phases (`laneSession`) | Tests `work_groups_test.dart`, "a lane at work"; S23 (1-6 merged, 7 running) |
| Work tab progress `1 lane running · 6/7 phases done · tasks 19/21` | Work sheet Progress | Test "a lane's Work sheet" |
| A terminal's record: its `work.record` label, else its folder's, else a live record it leads (ca755e7, 388a878) | `workRecordFor`; the host sends the labels as `work_record`/`work_role` on hc panes | Tests `work_records_test.dart`, host `work_labels_name_the_record_and_role_of_a_terminal` |
| The `work.role=pr` session is the `Pull request` row (d089f4f) | Board row title (`agentRow`) | Test `agent_row_names_test.dart` |
| `lead.terminal` older records hold hc's JSON: ignored | `WorkRecord.leadTerminal` takes only an address | Test `work_records_test.dart` |
| A lead matches only terminals of `lead.machine` (`leadAddr`: on a machine, only when it is that one) | `WorkRecord.leadTerminal` honours the feed's `lead_here: false` (asked of `work feed`; only `work` knows this machine's hc name) | Test "a lead on another machine"; feed field pending, 2026-12-18 |
| Running now: main commands and subagents with `state: running` (the feed carries only those, text cut to 200 chars) | Work sheet Progress: running commands, `N subagents` | Test "only running subagents count"; the live feed had nothing running at the check |
| A blocked record (`work set status=blocked next=…`) needs you unless its session works: Needs you, the waiting count, the card shows `next`; Work tab says `needs you` | `FleetAgent.status` (#24): board, status line, triage, machine rows, notification `needs you · <next>`; no answer chips (prompts read only where herdr says blocked) | Test "a blocked record needs you"; S23 scratch record in and out of Needs you, 2026-12-18 |
| A lane's row and phase say its agent: `lane.agent`, else the `want` its phase asks for, none once merged (fc78d7c, 07fc17d) | Board lane row and Work sheet phase row `<phase> · codex` (`WorkRecord.laneAgent`) | Test "a lane row names its agent" |
| A session row and the Work tab header say its agent and model, `claude · opus 5.5`, lower case by the owner's choice, the agent alone when its folder has no session (f42efc1, b47b90b, 6330663), from the agents' own transcripts per folder | Helper `work.feed` answers `models` (`svc/models.rs`); board and machine rows `… · claude · opus 5.5`, Work sheet header `Work · iki · ichi · claude · opus 5.5` (`agentModelWords`) | Tests `work_records_test.dart` "models", host `models` tests; S23 (owner build 2026-12-18) |

## Known differences, on purpose

- **Lanes without a session (merged, waiting) are not board rows.** The
  desktop lists them under the group; the phone says them in the header
  (`N lanes queued after X`) and the Work sheet. Owner decision 2026-12-17: a
  lane row read as an agent.
- **The lead row comes from the record.** The desktop prefers the hc label
  `work.role=lead`; the phone marks the row from `lead.terminal`. `work handoff`
  moves both, so they agree.
- **Running now lists subagents as a count.** The desktop lists each running
  subagent and its running commands (six lines at most); the phone says
  `N subagents`, so the counts match, not the lines.
- **The machine has the phone's own name.** The header uses the saved
  machine's label and its computer from the ssh host (`MachineProfile.place`);
  the desktop uses its own map, so a machine the person labelled differently
  reads differently.

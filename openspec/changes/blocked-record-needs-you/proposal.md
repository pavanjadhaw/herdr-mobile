## Why

Agents now ask the owner by `work set status=blocked next='<question>'` and go idle (denkit d7d8d71). herdr desktop counts such a record as "needs you" (dotfiles 0afe273..709b6f5); the phone read needs-you only from herdr's pane status, so the question sat on the desktop and the phone said "all clear".

## What Changes

- `FleetAgent.status` is the one status every surface reads: herdr's, but `blocked` when the pane's work record is blocked and its agent is idle or done (a working agent is busy, not waiting). Board sections and rows, the status line count, triage, the Machines page and notifications follow it.
- A record's wait has no prompt on screen: the card shows the record's `next` as its question with Reply and never offers answer chips (prompts are read only where herdr's own status is blocked). The notification says `needs you · <next>`.
- The Work sheet and work rows say `needs you` for a blocked record, not `blocked`.

## Impact

`app/lib/data/repositories/fleet_agent.dart`, `attention_set.dart`, `attention_notifier.dart`, `fleet_repository.dart`, `ui/features/agents/agents_grouping.dart`, `agent_card.dart`, `ui/features/machines/machine_pane_rows.dart`, `ui/features/work/work_views.dart`, `data/models/work_record.dart`.

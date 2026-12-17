## Why
The lead agent of a piece of work shipped on herdr desktop and in denkit (2026-12-17, denkit `docs/lead-agent.md`): the session the owner talks to about a lanes change. `work feed` records carry `lead: {terminal, machine}`; the desktop lists the lead first in the work's group with the word "lead", heads its Work tab "Lead", and gives a lane's Work tab a "Lead" link. The phone showed none of it, so from the phone the person could not tell which session to talk to.

## What Changes
- Data: a record's `lead.terminal` (never a lane's) names the lead's pane: the hc pane id is the terminal's address. The desktop's `work.role=lead` hc label is not sent by the host; `work handoff` moves both, so the record suffices.
- Board group (the phone's session list): the lead's row comes first after whatever needs the person, and says `lead` where a lane says its state; a lead that needs the person says nothing extra (needs you wins).
- Work sheet: headed `Lead · <machine>` when opened from the lead's session; a lane's sheet has `Lane · phase N of <base>` with a `Lead` link that opens the lead's session when its pane is on the machine.
- Stacks on PR #20 (lanes on the phone).

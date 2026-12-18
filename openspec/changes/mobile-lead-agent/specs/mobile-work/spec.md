## ADDED Requirements

### Requirement: The work's lead is shown as a word
The board SHALL list a work's lead session first in its group, after any session that needs the person, saying `lead`; the Work sheet SHALL say `Lead` when opened from the lead's session, and a lane's Work sheet SHALL link to the lead. A lane is never the lead.

#### Scenario: The lead is idle while a lane works
- **WHEN** the record's `lead.terminal` names an idle session and a lane session is working
- **THEN** the group lists the lead's row first, saying `lead`

#### Scenario: A lane needs the person
- **WHEN** a lane waits for an answer
- **THEN** the lane's row comes before the lead's

#### Scenario: Open a lane's work
- **WHEN** the person opens the Work sheet from a lane whose base has a lead on this machine
- **THEN** the sheet shows `Lane · phase N of <base>` with a `Lead` link that opens the lead's session

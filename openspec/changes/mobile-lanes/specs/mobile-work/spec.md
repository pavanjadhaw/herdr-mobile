## ADDED Requirements

### Requirement: Lanes read as one piece of work
The board SHALL group every session of a lanes change under one header that counts running lanes, show one row per lane with its lane state, and say what queued lanes wait for.

#### Scenario: A lane is being reviewed
- **WHEN** a lane's implementer tab and its reviewer tab are both open and the lane state is `reviewing`
- **THEN** the group shows one row for that lane, saying `reviewing`

#### Scenario: Lanes wait on one phase
- **WHEN** two phases wait for `Foundation` and no session runs them
- **THEN** the header says `2 lanes queued after Foundation`

### Requirement: One phase list per lanes change
The Work sheet of any record on a lanes change SHALL list every phase of the change with its lane state, waiting phases saying what they wait for, and highlight the record's own lane.

#### Scenario: Open a lane's work
- **WHEN** the person opens the Work sheet from a lane's session
- **THEN** every phase of the change is listed, the lane's own phase highlighted and open

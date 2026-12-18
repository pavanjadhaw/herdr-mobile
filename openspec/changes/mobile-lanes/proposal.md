## Why
herdr desktop gained lanes support (dotfiles `lanes-in-herdr`, 2026-12-17): one piece of work per lanes change, one row per lane with its state, waiting phases that say what they wait for, a header that counts running lanes, and a Work tab with the whole change's phase list. The phone grouped lanes but counted sessions, listed a lane twice while a reviewer replaced its session, never said what a queued lane waits for, and its Work sheet showed only the record's own phase.

## What Changes
- Data: phases carry their `(after ...)` dependencies; lanes say what they wait for and list finished phases without a lane as `done`; any record on a lanes change finds its base (lane parent, the record itself, or the base that owns its change).
- Board: a lanes group's header counts running lanes; queued lanes say what they wait for when they wait on the same phases; one row per lane (the busiest session); a lane row says the lane's state (reviewing, fixing, resolving) unless it needs the person.
- Work sheet: any record on a lanes change shows the base's single phase list, each phase with its lane state or `after X`, this record's lane highlighted and open.
- Waiting lanes stay out of the board rows (owner decision 2026-12-17: a lane row read as an agent); the header and the Work sheet say them.

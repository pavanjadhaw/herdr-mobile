## ADDED Requirements

### Requirement: A blocked work record needs you
The phone SHALL count an agent as needing the person when its work record's status is `blocked` and the agent is idle or done, on every surface that counts or lists what needs the person, and SHALL NOT offer prompt answers for such a wait.

#### Scenario: Agent waits through its record
- **WHEN** an agent runs `work set status=blocked next='<question>'` and goes idle
- **THEN** its card is in Needs you, shows the question with Reply, and offers no answer chips

#### Scenario: Agent works again
- **WHEN** the agent of a blocked record is working
- **THEN** it is shown working, not needing the person

# mobile-work Specification

## Purpose
Keep work progress readable and actionable on a phone, from a single task to many phases.

## Requirements

### Requirement: Reach work details
The board SHALL expose work details through a target at least 44 dp high and preserve the task count.

#### Scenario: Inspect a plan
- **WHEN** the user taps progress
- **THEN** the work sheet opens with the plan

### Requirement: Keep typing accessible
A session SHALL keep the work ruler, count and phase visible outside compact typing mode.

#### Scenario: Type in landscape
- **WHEN** the keyboard opens in landscape
- **THEN** the work block yields its space until the keyboard closes

### Requirement: Group short plans
Task marks SHALL start at the leading edge with at most 4 dp between adjacent tasks and up to 16 dp between phases.

#### Scenario: Three tasks
- **WHEN** a plan contains three tasks on a wide phone
- **THEN** the marks stay together within 44 dp

### Requirement: Respect verification
The board, session and detail sheet SHALL count a task requiring verification as complete only when checked and verified.

#### Scenario: A checked task fails
- **WHEN** the first checked task has a failed required check
- **THEN** the ruler highlights that task and its phase opens with the failure visible

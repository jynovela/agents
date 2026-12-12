# One agent or planner plus coder

## Decision

Whether our coding assistant runs as one agent or as a planner agent that hands steps to a coder agent.

## Stakes

Stakes: medium. Switching setups takes an afternoon, and the team uses the assistant daily.

## Claim

The planner plus coder setup fixes more bugs than one agent.

## Decision rule

Use planner plus coder if it fixes at least 10 more of the 300 bugs than one agent does. Otherwise keep one agent, which costs half as much.

## What would change my mind

Planner plus coder fixing fewer than 10 more bugs.

## Arms

- A: one agent on Atlas-Pro.
- B: a planner agent on Atlas-Pro handing steps to a coder agent on Atlas-Pro.

Held the same across arms: model, tools, time limit of 20 minutes per bug, and the tests that decide if a bug is fixed.

## Test items

300 bugs from a well-known public set of GitHub issues from popular Python projects, fixed in 2021 and 2022, each with the tests the real fix made pass.

## Measures

- Primary: number of bugs where all the fix's tests pass.
- Cost and time: tokens and minutes per bug for each arm.

## Judges and raters

The project tests decide. No human or model judge.

## Runs

Each bug runs twice per arm, and a bug counts as fixed if both runs pass.

## Analysis

Compare the two fixed counts.

## Threats and limitations

None yet.

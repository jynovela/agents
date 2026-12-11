# no-cost

Severity: Major.

## Applies when

The decision depends on money, speed, or the person's time, and the plan
doesn't measure them for each arm.

## Doesn't apply when

The plan records cost per item, time per item, and any human hours for each
arm, or says why cost can't change the decision.

## How to check the plan

Read "Decision" and "Measures". If the decision mentions price, speed,
local versus hosted, or effort, look for a cost measure.

## Usual fix

Record tokens or dollars, wall-clock time, and human minutes per item for
every arm. Put the cost tradeoff into the decision rule.

## Sources

- [Liang et al. 2022, Holistic evaluation of language models](https://arxiv.org/abs/2211.09110).
  Measures efficiency next to accuracy so tradeoffs are visible.

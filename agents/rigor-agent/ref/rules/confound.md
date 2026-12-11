# confound

Severity: Fatal at every stakes level.

## Applies when

- The arms differ in two or more things, such as model and prompt, and the
  plan claims the result shows the effect of only one of them.
- One arm got more effort, more tuning rounds, or a better prompt writer.
- The arms ran at different times, on different items, or with different
  settings such as temperature or output length limits.

## Doesn't apply when

The plan compares whole pipelines on purpose and claims only "pipeline A is
better than pipeline B", not why. Say so in "Rules checked".

## How to check the plan

Read "Arms". List everything that differs between the arms. Every difference
beyond the one the claim is about is a confound unless the plan says why it
doesn't matter.

## Usual fix

Hold everything else the same, or change the claim to compare whole
pipelines. Give each arm the same tuning budget and the same items.

## Sources

- [Kapoor et al. 2024, REFORMS](https://reforms.cs.princeton.edu/). Its study
  design section asks what the comparison is and what else differs.

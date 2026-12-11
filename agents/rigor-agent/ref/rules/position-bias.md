# position-bias

Severity: Major.

## Applies when

A judge, model or human, compares two outputs side by side, and the plan
doesn't swap or randomize which one comes first.

## Doesn't apply when

Each pair is judged twice with the order swapped, or the order is random
per pair and recorded. Or outputs are scored one at a time.

## How to check the plan

Read "Judges and raters". Look for the order outputs are shown in.

## Usual fix

Judge each pair in both orders. Count a win only when both orders agree,
and a tie otherwise.

## Sources

- [Shi et al. 2024, Judging the judges: position bias in LLM-as-a-judge](https://arxiv.org/abs/2406.07791).
  Across 15 judges, position bias isn't random and grows when the two
  outputs are close in quality.
- [Zheng et al. 2023, Judging LLM-as-a-judge](https://arxiv.org/abs/2306.05685).
  Names position bias and proposes mitigations.

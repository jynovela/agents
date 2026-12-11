# rater-check

Severity: Major.

## Applies when

- One person rates everything, so nobody can tell their taste from real
  quality.
- Several people rate, but the plan doesn't measure how much they agree.
- A model judge is used and the plan has no agreement number between it and
  people.

## Doesn't apply when

Two or more raters score an overlapping sample and the plan reports their
agreement, or the person accepted one rater as a limitation under "Threats
and limitations".

## How to check the plan

Read "Judges and raters". Count the raters and look for an agreement
measure such as Cohen's kappa.

## Usual fix

Have a second rater score a sample, 30 items is a common start, and report
kappa. If only one rater is possible, accept it as a limitation and make
the decision rule need a larger gap.

## Sources

- [Thakur et al. 2024, Judging the judges](https://arxiv.org/abs/2406.12624).
  Recommends Cohen's kappa over percent agreement. Human-to-human kappa there
  was 96 against 84 for the best model judge.

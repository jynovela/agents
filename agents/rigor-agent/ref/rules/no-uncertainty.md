# no-uncertainty

Severity: Major.

## Applies when

The plan compares averages or win counts with no interval or test, so a
difference caused by noise would look like a real one.

## Doesn't apply when

The plan reports the difference between arms with a confidence interval or
a test, computed on paired items.

## How to check the plan

Read "Analysis". Look for an interval, a standard error, or a named test.

## Usual fix

Report the mean difference between arms on the same items, with a 95
percent interval from a paired test or a bootstrap. If items come in groups,
like several questions about one document, compute the interval by group.

## Sources

- [Miller 2024, Adding error bars to evals](https://arxiv.org/abs/2411.00640).
  Recommends standard errors, paired differences, and clustered standard
  errors. Clustered errors on popular evals came out over three times larger
  than naive ones.

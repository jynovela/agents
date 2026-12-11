# forking-paths

Severity: Major.

## Applies when

- The plan has several measures and doesn't say which one decides.
- The plan will look at subgroups, prompts, or settings after the run and
  pick the one that looks best.
- Exclusions or cleanup rules will be decided after seeing results.

## Doesn't apply when

One primary measure decides, named in advance. Other measures are labeled
secondary and can't change the decision on their own.

## How to check the plan

Read "Measures" and "Analysis". Count the measures and find the one named
primary.

## Usual fix

Name one primary measure. Label the rest secondary. Write exclusion rules
now. Report every comparison you run, not only the best.

## Sources

- [Gelman and Loken 2014, The statistical crisis in science](https://www.americanscientist.org/node/3579).
  Choices made after seeing the data create many possible comparisons, even
  without fishing.

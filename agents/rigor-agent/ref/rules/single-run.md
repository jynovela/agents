# single-run

Severity: Major.

## Applies when

The plan runs each item once per arm, and the outputs can change between
runs, because temperature is above zero or the provider doesn't promise the
same output.

## Doesn't apply when

The plan runs several samples per item and averages them, or shows that
outputs don't change between runs.

## How to check the plan

Read "Runs". Find the runs per item and the temperature.

## Usual fix

Run each item 3 to 5 times per arm and average per item before comparing
arms. Report how much the score moves between runs.

## Sources

- [Miller 2024, Adding error bars to evals](https://arxiv.org/abs/2411.00640).
  Recommends resampling answers several times per question to cut the noise
  that comes from sampling.

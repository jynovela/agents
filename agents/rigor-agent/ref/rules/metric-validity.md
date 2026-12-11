# metric-validity

Severity: Major.

## Applies when

- The primary measure is automatic, and the plan gives no evidence that it
  tracks what people care about for this task.
- The plan treats a small gap on an automatic measure as a real difference
  without checking how big a gap people notice.

## Doesn't apply when

The plan checks the measure against people on a sample of this task, or
cites a source that did so for the same kind of task and the same kind of
systems.

## How to check the plan

Read "Measures". For each automatic measure, look for how the plan knows it
matches human judgment here.

## Usual fix

Check the measure against people on a sample before trusting it. Or make
human rating the primary measure and the automatic one secondary.

## Sources

- [Kocmi et al. 2021, To ship or not to ship](https://arxiv.org/abs/2107.10821).
  Relying on BLEU alone led to poor deployment decisions in translation.
- [Kocmi et al. 2024, Navigating the metrics maze](https://arxiv.org/abs/2401.06760).
  In translation, a COMET22 gap of 0.56 points matches human judgment only
  about 80 percent of the time. Small metric gaps on any task need a human
  check.

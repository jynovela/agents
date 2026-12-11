# leakage

Severity: Fatal at every stakes level.

## Applies when

- Test items were used to write, tune, or pick prompts, few-shot examples,
  retrieval settings, or any other part of an arm.
- The person looked at outputs on the test items while building an arm.
- The test items are public text that a model may have seen in training,
  such as a published benchmark, a famous book, or popular web pages, and the
  plan doesn't address it.
- Reference answers or labels reach an arm, for example through retrieval.

## Doesn't apply when

The plan names separate tuning items and test items, says the test items
were set aside before any tuning, and the test items are new, private, or
created after the models' training cutoff.

## How to check the plan

Read "Test items" and "Arms". Find where each arm's prompts and settings came
from. If the plan doesn't say the test items were held out, treat that as
leakage.

## Usual fix

Split items into tuning and test sets before building anything, and never
look at test outputs until the final run. For public text, use items the
models can't have seen, such as text written after their cutoff or private
data, or say how the plan checks for memorization.

## Sources

- [Cheng, Chang and Wu 2025, A survey on data contamination for large language models](https://arxiv.org/abs/2502.14425).
  Lists contamination through pretraining, fine-tuning, and later use, and
  mitigations such as fresh data and dynamic test generation.
- [Kapoor et al. 2024, REFORMS](https://reforms.cs.princeton.edu/). Data
  leakage is one of its eight checklist sections for ML-based science.

# judge-is-contestant

Severity: Fatal at medium or high stakes, Major at low stakes.

## Applies when

- A model judge is the same model, or from the same family, as one of the
  arms it judges.
- A model judge decides the result and the plan never checks it against
  people on a sample of the same items.
- The judge's prompt or rubric was tuned on the test items.

## Doesn't apply when

The judge comes from another family and the plan checks it against people
on a sample, with an agreement number. Or people do all the judging.

## How to check the plan

Read "Judges and raters" and "Arms". Compare the judge model's name with
each arm's model.

## Usual fix

Use a judge from a different family than every arm, or two judges from
different families. Have people rate a sample, 30 to 50 items is a common
start, and report the judge's agreement with them as Cohen's kappa, not only
percent agreement.

## Sources

- [Wataoka et al. 2024, Self-preference bias in LLM-as-a-judge](https://arxiv.org/abs/2410.21819).
  Judges favor text that is familiar to them, which includes their own.
- [Zheng et al. 2023, Judging LLM-as-a-judge with MT-Bench and Chatbot Arena](https://arxiv.org/abs/2306.05685).
  Names self-enhancement bias. Strong judges agreed with people over 80
  percent of the time.
- [Thakur et al. 2024, Judging the judges](https://arxiv.org/abs/2406.12624).
  Judges with high percent agreement can still give very different scores.
  Kappa separates them better.

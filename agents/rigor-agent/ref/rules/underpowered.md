# underpowered

Severity: Fatal at medium or high stakes, Major at low stakes.

## Applies when

- The plan doesn't name the smallest difference that would change the
  decision.
- The plan has no sample-size reasoning: no number of items tied to that
  difference.
- The numbers given can't detect that difference. As a rough guide, a
  paired win rate on 30 items can't tell 55 percent from 50 percent.

## Doesn't apply when

The plan names the smallest difference that matters and a number of items
that is enough for it, with the reasoning shown.

## How to check the plan

Read "Analysis" and "Test items". Find the smallest difference and the item
count. If either is missing, this rule applies.

## Usual fix

Name the smallest difference that would change the decision. Use paired
comparisons on the same items, which need fewer items. Increase the items
until the planned interval is narrower than that difference, or accept that
only large differences can be seen and make the decision rule say so.

## Sources

- [Miller 2024, Adding error bars to evals](https://arxiv.org/abs/2411.00640),
  summarized in [Anthropic's write-up](https://www.anthropic.com/engineering/statistical-approach-to-model-evals).
  Recommends power analysis to pick the number of questions for a stated
  effect.

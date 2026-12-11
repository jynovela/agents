# decision-rule

Severity: Fatal at every stakes level.

## Applies when

- The plan doesn't say what the person will do differently for each result.
- There is no written rule that maps results to a choice, including what
  happens on a tie or a result in between.
- Nothing in "What would change my mind" names a result the person could
  actually get.
- The Stakes line is missing.

## Doesn't apply when

The rule is written with numbers before any data exists, even if you would
pick different numbers. Disagreeing with a threshold is not this rule. If the
threshold can't be reached with the planned sample, that is `underpowered`.

## How to check the plan

Read "Decision", "Decision rule", and "What would change my mind". Imagine
three results: arm A clearly wins, arm B clearly wins, and they are close.
The plan must say what happens in each.

## Usual fix

Write the rule as `If <measure> for <arm> is at least <number> better than
<other arm>, use <arm>. Otherwise use <default arm>.` Make the default the
cheaper or simpler option, so a tie costs nothing.

## Sources

- [van Miltenburg, Lee and Krahmer 2021, Preregistering NLP research](https://arxiv.org/abs/2103.06944).
  Its template asks for the goal, hypotheses, variables, and analysis before
  data is collected.
- [Gelman and Loken 2014, The statistical crisis in science](https://www.americanscientist.org/node/3579).
  Analysis choices made after seeing data make results look stronger than
  they are, even without bad intent.

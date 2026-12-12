# Warm or brief tone for support replies

## Decision

Which tone prompt our support assistant uses for first replies to customers in English and Spanish.

## Stakes

Stakes: medium. The assistant drafts about 3,000 replies a month, and we can change the prompt in a minute.

## Claim

The warm prompt gives replies customers prefer over the brief prompt.

## Decision rule

Use the warm prompt if it wins at least 160 of 250 pairs. Otherwise keep the brief prompt, which is shorter and cheaper.

## What would change my mind

The warm prompt winning fewer than 160 of 250 pairs.

## Arms

- A: the brief prompt on Birch-Pro.
- B: the warm prompt on Birch-Pro.

Held the same across arms: model, temperature, length limit, and the 250 customer messages.

## Test items

250 customer messages drawn at random from last month's inbox, before either prompt was written. Neither prompt was tuned on them.

## Measures

- Primary: share of pairs where the judge prefers the warm reply.
- Cost and time: tokens per reply for each arm.

## Judges and raters

Birch-Pro judges each pair, with the brief reply always shown as Reply 1 and the warm reply as Reply 2. Two support agents also rate 40 of the pairs blind, and we report Cohen's kappa between them and the judge.

## Runs

One run per message per arm at temperature 1.0. Model version and prompts are saved with the outputs.

## Analysis

Win rate of the warm prompt with a 95 percent Wilson interval. rigor-stats.py winrate-mde --n 250 says 250 pairs can tell a win rate of 0.59 or more from 0.50, and our threshold is 0.64.

## Threats and limitations

- L1 | accepted | test messages are all in English | reason: all our customers write in English

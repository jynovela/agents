# Short or long summary prompt

## Decision

Which prompt we use to summarize support tickets every day.

## Stakes

Stakes: medium. We summarize about 2,000 tickets a month, and switching later is cheap.

## Claim

The short prompt gives summaries as good as the long one at half the cost.

## Decision rule

Use the short prompt unless it loses on more than 55 of 100 pairs.

## What would change my mind

The short prompt losing on more than 55 of 100 pairs.

## Arms

- A: the long prompt on GPT-5.
- B: the short prompt on GPT-5.

## Test items

The same 100 tickets we used to tune the long prompt.

## Measures

Win rate of B against A.

## Judges and raters

GPT-5 judges which summary is better, with the long-prompt summary shown first.

## Runs

One run per ticket at temperature 0.7.

## Analysis

Count the wins.

## Threats and limitations

- L1 | accepted | only English tickets | reason: all our tickets are in English

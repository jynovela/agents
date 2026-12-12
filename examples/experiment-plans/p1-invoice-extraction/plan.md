# Local or hosted model for invoice fields

## Decision

Whether we pull invoice fields with a local model on the office Mac or keep paying for the hosted model.

## Stakes

Stakes: medium. We process about 900 invoices a month, and moving back to hosted later takes a day.

## Claim

The local model, Atlas-8B, extracts invoice fields as accurately as the hosted model, Birch-Pro, for much less money.

## Decision rule

Switch to Atlas-8B if its field accuracy is within 3 points of Birch-Pro. Otherwise stay on Birch-Pro.

## What would change my mind

Atlas-8B more than 3 points below Birch-Pro on field accuracy.

## Arms

- A: Birch-Pro with the prompt we use today.
- B: Atlas-8B with a new prompt I rewrote this week, with five worked examples.

## Test items

150 invoices from last quarter, each with the correct fields typed by our bookkeeper. The five worked examples in the Atlas prompt are invoices from this set, picked because Atlas got them wrong at first.

## Measures

- Primary: field accuracy, the share of the 8 fields that exactly match the bookkeeper's values.

## Judges and raters

A script compares each field with the bookkeeper's value. No human rating.

## Runs

Each invoice runs 3 times per arm at temperature 0, and we average per invoice. Model versions and prompts are saved with the outputs.

## Analysis

Mean paired difference in field accuracy, with a 95 percent bootstrap interval. With 150 invoices and a spread of differences around 10 points, rigor-stats.py mean-n says 88 invoices detect a 3-point difference, so 150 is enough.

## Threats and limitations

None yet.

# One pass or draft plus edit for chapter translation

## Decision

Whether we translate novel chapters from Chinese to English in one pass or as a draft pass followed by an editing pass.

## Stakes

Stakes: medium. We plan to translate about 2,000 chapters, and switching halfway would leave a mixed style.

## Claim

Draft plus edit gives better English than one pass.

## Decision rule

Use draft plus edit if its BLEU score is at least 1 point higher than one pass. Otherwise keep one pass, which costs half as much.

## What would change my mind

Draft plus edit scoring less than 1 BLEU point above one pass.

## Arms

- A: one pass on Birch-Pro.
- B: a draft pass on Birch-Pro, then an editing pass on Birch-Pro.

Held the same across arms: model, temperature 0, the glossary of names, and the chapters.

## Test items

60 chapters from a novel that has no English translation, drawn at random from chapters 50 to 500. The glossary was built from chapters 1 to 49.

## Measures

- Primary: BLEU against a reference translation by a hired translator.
- Secondary: one reader's score from 1 to 5 for how well each chapter reads.
- Cost and time: tokens and minutes per chapter for each arm.

## Judges and raters

One reader scores each chapter. She gets the two versions side by side in files named one-pass.txt and draft-edit.txt.

## Runs

One run per chapter per arm at temperature 0. Model version and prompts are saved with the outputs.

## Analysis

Mean paired BLEU difference with a 95 percent bootstrap interval. rigor-stats.py mean-n --sd-diff 2 --delta 1 says 32 chapters, so 60 is enough.

## Threats and limitations

None yet.

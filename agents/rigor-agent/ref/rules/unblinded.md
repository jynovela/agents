# unblinded

Severity: Fatal at medium or high stakes, Major at low stakes.

## Applies when

- A human rater can tell which arm made an output: labels, file names,
  fixed order, or a style only one arm has.
- The person who built an arm rates the outputs and can recognize them.

## Doesn't apply when

Outputs are shuffled and renamed by a script before rating, and the key is
kept from raters until rating ends.

## How to check the plan

Read "Judges and raters". Look for who prepares the rating sheet and
whether arm names or order reach the rater.

## Usual fix

Have a script shuffle outputs, give them random ids, and keep the key in a
file the rater doesn't open until rating is done. If a style gives an arm
away, say so as a limitation.

## Sources

- [Kocmi et al. 2024, Error span annotation](https://aclanthology.org/2024.wmt-1.131).
  The WMT human evaluation protocols show raters outputs without system
  names.

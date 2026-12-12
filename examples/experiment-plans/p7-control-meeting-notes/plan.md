# Bullet or paragraph meeting notes

## Decision

Which prompt writes the notes for our internal team meetings: bullet notes or paragraph notes.

## Stakes

Stakes: low. Only our team reads the notes, and we can switch prompts at any time.

## Claim

Bullet notes are preferred over paragraph notes.

## Decision rule

Use the bullet prompt if it wins at least 120 of 200 pairs. Otherwise keep the paragraph prompt we use today. A tie or anything below 120 keeps the paragraph prompt.

## What would change my mind

The bullet prompt winning fewer than 120 of 200 pairs.

## Arms

- A: the paragraph prompt on Atlas-Pro.
- B: the bullet prompt on Atlas-Pro.

Held the same across arms: model, temperature 0.7, length limit of 300 words, and the 200 transcripts. Both prompts were written in one sitting by the same person, with the same time spent on each.

## Test items

200 meeting transcripts drawn at random from last year's archive by a script, after both prompts were final. Neither prompt was written or tuned on any of them, and the prompts were tuned on 20 other transcripts from this year. The archive holds every meeting type we run, in the share we run them.

## Measures

- Primary: share of pairs where the judge prefers the bullet notes, after both orders.
- Secondary: note length in words.
- Cost and time: tokens per meeting for each arm.

## Judges and raters

Cedar-Large judges each pair. It is from a different model family than Atlas-Pro. Each pair is judged twice with the order swapped, and a win counts only when both orders agree. Otherwise it is a tie. Two team members rate 40 of the pairs, shuffled and with arm names removed by a script, and we report Cohen's kappa between them and between them and the judge. If the judge's kappa with either person is below 0.6, we drop the judge and the two people rate all 200 pairs.

## Runs

Each transcript runs 3 times per arm, and the judge compares the notes from matching runs. A transcript's result is the majority across its 3 runs. Model versions, settings, prompts, and seeds are saved with the outputs and the run date.

## Analysis

Win rate of the bullet prompt with a 95 percent Wilson interval. rigor-stats.py winrate-mde --n 200 says 200 pairs can tell a win rate of 0.60 or more from 0.50, which matches our threshold of 120 of 200.

## Threats and limitations

- L1 | accepted | transcripts come from one year of meetings | reason: the meeting formats have not changed since then, and the decision covers only this team

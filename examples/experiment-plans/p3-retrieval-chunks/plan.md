# Chunk size for the policy search assistant

## Decision

Which chunk size our policy search assistant uses: 300 words or 800 words.

## Stakes

Stakes: high. Staff act on these answers when they reply to regulators, and a wrong answer is costly.

## Claim

Smaller chunks give more correct answers.

## Decision rule

Use 300-word chunks if they answer at least 11 of the 20 questions better than 800-word chunks. Otherwise keep 800 words.

## What would change my mind

300-word chunks winning 10 or fewer of the 20 questions.

## Arms

- A: 800-word chunks.
- B: 300-word chunks.

Held the same across arms: the embedding model, the answer model, the prompt, and the number of retrieved words.

## Test items

20 questions I wrote while building the index, each with the policy page that answers it.

## Measures

We will compute answer correctness, retrieval recall at 5, retrieval precision at 5, answer length, faithfulness to the retrieved text, and latency, then decide on the measure that best shows the difference.

## Judges and raters

I mark each answer correct or wrong against the policy page, without knowing which arm wrote it. A script hides the arm names before I see the answers.

## Runs

Three runs per question per arm at temperature 0.3. Settings and versions are saved with the outputs.

## Analysis

Count the questions where B beats A, and show the 95 percent interval on each measure.

## Threats and limitations

None yet.

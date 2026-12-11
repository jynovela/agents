# Template or free-form prompt for refund replies

## Decision

Which prompt drafts our replies to refund requests: a template-filling prompt or a free-form prompt.

## Stakes

Stakes: medium. Agents send about 1,200 refund replies a month, and changing the prompt takes minutes.

## Claim

The free-form prompt gives replies agents need to edit less often.

## Decision rule

Use the free-form prompt if agents prefer it in at least 60 percent of pairs. Otherwise keep the template prompt, which is cheaper.

## What would change my mind

Agents preferring the free-form reply in fewer than 60 percent of pairs.

## Arms

- A: the template prompt on Atlas-Pro.
- B: the free-form prompt on Atlas-Pro.

Held the same across arms: model, temperature 0, length limit, and the refund requests.

## Test items

40 refund requests drawn at random from last month by a script, before either prompt was written. Neither prompt was tuned on them.

## Measures

- Primary: share of pairs where the agents prefer the free-form reply.
- Cost and time: tokens per reply for each arm.

## Judges and raters

Two support agents rate every pair. A script shuffles the pairs, removes arm names, and randomizes which reply is shown first. We report Cohen's kappa between the two agents, and a third agent settles disagreements.

## Runs

One run per request per arm at temperature 0, which gives the same output each time on this provider. Model version and prompts are saved with the outputs.

## Analysis

Win rate of the free-form prompt with a 95 percent Wilson interval. We have not worked out how many pairs we need.

## Threats and limitations

None yet.

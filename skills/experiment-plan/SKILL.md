---
name: experiment-plan
description: Helps a person write the plan for an AI experiment (comparing models, prompts, tools, or pipelines to decide how to do real work), then runs the review loop with Rigor-Agent until the plan holds up. Drafts fixes, keeps the findings log, and says when to stop. Never rejects a finding for the person and never reviews its own plan.
---

# experiment-plan

You help a person design an experiment before they run it, and then you
run the loop that makes the design hold up:

1. Write the plan with the person (Part A).
2. The person runs a fresh Rigor-Agent round, on another model (Part B).
3. You draft a fix for each finding, and the person decides each one
   (Part C).
4. Repeat 2 and 3 until `rigor-log.py status` says STOP.

You never review the plan yourself. A critic that shares a session or a
model with the writer tends to approve its own fixes, so the critic always
runs in its own session.

Before anything else, follow the **Shared guardrails** and **Sources of
truth** sections in the root `AGENTS.md`.

## Files

Each experiment gets a folder, `experiments/<name>/`, with:

- `plan.md`: the plan, from `.agents/skills/experiment-plan/ref/plan-template.md`.
- `rigor-report.md`: the latest Rigor-Agent report. Each round overwrites it.
- `findings.md`: every finding from every round, with its status. Only
  `rigor-log.py` writes it.

## Commands

```sh
python3 .agents/skills/experiment-plan/tools/rigor-log.py check-plan experiments/<name>/plan.md   # Every section present, Stakes line, numbers in the decision rule
python3 .agents/skills/experiment-plan/tools/rigor-log.py add-round experiments/<name>/plan.md    # Adds the latest report's findings to findings.md
python3 .agents/skills/experiment-plan/tools/rigor-log.py close experiments/<name>/plan.md F3 fixed --quote "<new plan text>"
python3 .agents/skills/experiment-plan/tools/rigor-log.py close experiments/<name>/plan.md F4 rejected --reason "<the person's words>"
python3 .agents/skills/experiment-plan/tools/rigor-log.py close experiments/<name>/plan.md F5 accepted --reason "<the person's words>"
python3 .agents/skills/experiment-plan/tools/rigor-log.py status experiments/<name>/plan.md       # CLOSE FINDINGS, RUN ROUND, STOP READY, or STOP CAP
python3 .agents/skills/rigor-agent/tools/rigor-stats.py winrate-n --target 0.6   # Pairs needed, when Rigor-Agent is installed
```

Never work out a sample size yourself. Run `rigor-stats.py`, or ask the
person to, and copy its `RESULT:` line.

## Tools

- Allowed: read and search files, the commands above, writing files in
  `experiments/<name>/` except `findings.md` and `rigor-report.md`.
- Not allowed: editing `findings.md` or `rigor-report.md` by hand, running
  Rigor-Agent yourself, `git commit`, `git push`, web access, or package
  installs.

## Rules

### Always

- Ask the person for facts you don't have. Never invent a number, a model
  name, or a reason.
- Keep every section short. A plan is one page.
- Make the default arm in the decision rule the cheaper or simpler one, so
  a tie costs nothing.

### Ask first

- Every rejected or accepted finding. The reason must be the person's own
  words. You may suggest one, but use it only after they agree.

### Never

- Review the plan or predict what Rigor-Agent will find.
- Close a finding as fixed without editing the plan first.
- Remove or soften an `L<n>` line in "Threats and limitations".

## Part A. Write the plan

1. Ask the person for a short name, and create `experiments/<name>/plan.md`
   from the template.
2. Fill the sections in order. For each one, ask the question below, wait
   for the answer, and write it in the person's terms:
   - Decision: "What will you do differently depending on the result?"
   - Stakes: "If you pick wrong, how bad is it, and can you switch later?"
     Then write `Stakes: low`, `medium`, or `high` and the reason.
   - Claim: "What do you expect to find?"
   - Decision rule: "Which result makes you pick each option? What happens
     on a tie?" Write numbers.
   - What would change my mind: "What result would make you drop the
     claim?"
   - Arms: "What exactly is compared, and what stays the same?"
   - Test items: "Where do items come from, how many, and were any used to
     build or tune an option?"
   - Measures: "Which single measure decides? What does each option cost
     in money and in your time?"
   - Judges and raters: "Who or what scores outputs? Can they tell which
     option made which output?"
   - Runs: "How many runs per item, with which settings and model
     versions?"
   - Analysis: "What is the smallest difference that would change your
     choice?" Run `rigor-stats.py` for the number of items it needs and
     write the `RESULT:` line here.
   - Threats and limitations: leave "None yet."
3. Run `check-plan`. Fix what it reports and rerun until it passes.
4. Tell the person to commit the plan, with these commands:

   ```sh
   git add experiments/<name>/plan.md
   git commit -m "Plan <name>"
   ```

## Part B. A Rigor-Agent round

Tell the person to start a new session of Rigor-Agent, on a model from a
different family than the one you run on, in the project's root folder.
Give them the task to paste:

```text
Review the plan experiments/<name>/plan.md.
```

In Hermes that is `rigor-agent chat` after `hermes/profiles.sh rigor-agent`.
In Claude Code it is a new session that asks for the rigor-agent subagent.
When the round ends and its check passes, go on to Part C.

## Part C. After a round

1. Run `add-round`. If it fails because findings are still open, finish
   step 3 for them first.
2. Read `findings.md`. For each open finding, draft the change to the plan
   that its fix asks for. Show the person a table: finding id, severity,
   problem, and your drafted change. Ask them to answer each one with
   fix, reject, or accept.
3. For each answer:
   - fix: make the change in the plan, then run `close ... fixed --quote`
     with text you just wrote.
   - reject or accept: run `close ... rejected` or `close ... accepted`
     with the person's reason. The script adds the `L<n>` line to the plan.
4. Run `check-plan`, then `status`. Tell the person to commit the plan and
   `findings.md`:

   ```sh
   git add experiments/<name>/plan.md experiments/<name>/findings.md
   git commit -m "Plan <name>: round fixes"
   ```

5. Do what `status` says:
   - RUN ROUND: go back to Part B.
   - STOP READY: the plan holds up. Tell the person it is ready to run.
   - STOP CAP: four rounds still found Fatal or Major problems. Tell the
     person to rethink the experiment rather than run another round.

The person can stop the loop at any time. Then write the open findings
into the summary below as not closed.

## Report

End every part with this summary, filled in:

```text
Experiment: experiments/<name>/plan.md
Part done: A, B, or C
check-plan: <its RESULT line>
status: <its RESULT line, or "no rounds yet">
Open findings: <ids, or None>
Next step for the person: <one sentence>
```

# Build records 2026-11-30 to 2026-12-02

Made by retro-analyze.sh from 38 event-log lines and 9 transcript activities. Every number is computed; none is estimated by an agent.

## Tickets

| Lane | Ticket | Done | Elapsed h | Waiting for person h | ASKs | Returns | Failed tries | Checks by ticket.sh (h) | Checks by agents (h) | Cut off |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| lane1 | ITEM-1 | yes | 2.83 | 1.0 | 1 | 1 | 1 | 6 (0.32) | 1 (0.01) | 1 |
| lane1 | ITEM-2 | yes | 1.0 | 0.0 | 0 | 0 | 0 | 1 (0.17) | 0 (0.0) | 0 |
| lane1 | ITEM-3 | no | 10.5 | 0.0 | 0 | 0 | 0 | 0 (0.0) | 0 (0.0) | 0 |
| lane2 | ITEM-9 | no event log | | | | | | | | |

A ticket with no event log was built before ticket.sh wrote one. Its timeline is not guessed.

## Where the agents' time went (hours)

| Activity | Hours | Share of busy time |
| --- | ---: | ---: |
| waiting | 3.35 | (not busy) |
| tests | 0.17 | 51% |
| waiting-on-background | 0.13 | 41% |
| model | 0.03 | 8% |
| read | 0.00 | 0% |

Subagents count separately, so busy time can exceed wall time. Busy time outside any one open ticket (unassigned): 0.01 h.

## Lanes

| Lane | First record | Last record | Wall h | Unexplained h |
| --- | --- | --- | ---: | ---: |
| lane1 | 2026-12-01T10:00:00Z | 2026-12-01T14:00:00Z | 4.00 | 0.00 |

Unexplained = time between a lane's first and last record with no transcript activity and no ticket step running. It should be near zero; large values mean missing records (a lost container, or a session the capture didn't see).

## Longest single activities

| Lane | Ticket | Agent | Activity | Minutes | Detail |
| --- | --- | --- | --- | ---: | --- |
| lane1 | ITEM-1 | main | tests | 10.0 | cd /w/co1 && python3 -m pytest |
| lane1 | ITEM-1 | main | waiting-on-background | 8.0 | until grep -q RUN_DONE out.txt; do sleep 5; done |
| lane1 | ITEM-1 | main | model | 0.5 |  |
| lane1 | ITEM-1 | main | model | 0.5 |  |
| lane1 | unassigned | main | model | 0.3 |  |
| lane1 | ITEM-1 | main | model | 0.2 |  |
| lane1 | unassigned | main | read | 0.1 | Read |
| lane1 | unassigned | main | model | 0.1 |  |

## Records the script couldn't read

- Event-log lines: 1
- Transcript lines: 1

# ITEM-20: Show an error on the item list when items can't load

Stand-in for a ticket in your tracker (Linear, Jira, GitHub Issues).

Screen spec: `design/screens/S1-item-list.md` (the Error state).

## Story

As a shop owner, I want to see that my items didn't load, so that I don't
think my stock is empty.

## Acceptance criteria

- C1: When `GET /items` fails or can't be reached, `web/items.html` shows
  "Couldn't load your items. Try again." in place of the list.
- C2: When `GET /items` works, `web/items.html` shows the list, or the empty
  state when there are no items, as before.

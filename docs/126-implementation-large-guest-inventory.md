# Large guest inventory browsing (0.1.83)

This finishes the locally testable code and regression work for the large
guest inventory slice of M2/UX-03. The representative Android phone
performance criterion (AC-15) is separate.

- Guest search normalizes searchable values and reads favorite membership once
  for each live inventory/favorites combination. Typing narrows the current
  sorted results without re-sorting, and identical criteria reuse the last
  result. Sorting again is needed only when the sort mode or input changes.
- The index is in memory, is replaced on inventory, favorite, or session
  changes, and is not used for offline display or operation decisions.
- Long sets of node, tag, or pool choices open a searchable, lazily built
  picker rather than an oversized block of chips. Short lists keep the inline
  controls. Matching the picker query is case-insensitive, while choosing a
  filter retains the source value and existing exact-match rules. Back cancels
  the picker; Apply still commits the outer sheet's draft. Changing session
  clears connection-scoped choices from both screens and discards the draft.
- No PVE requests, network behavior, persistence rules, credential handling,
  or mutation preflights changed.

Local tests use 5,000 synthetic guests to check index reuse, exact filtering,
and favorite lookup cost. A 200-workload widget regression at 320dp and 200%
text covers search, the long tag picker, inventory replacement, and favorites.
This does not measure frames or replace TalkBack or live PVE checks. Record
frame timings and spoken traversal on a representative Android phone before
marking AC-15 and physical accessibility complete.

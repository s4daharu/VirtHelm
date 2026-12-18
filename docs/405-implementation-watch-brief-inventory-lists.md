# Watch Brief inventory lists

The [Watch Brief pilot](402-implementation-watch-brief-pilot.md) expands to
**Home → Browse nodes** and the **Guests** tab. These lists share the pilot's
warm paper light palette and neutral charcoal dark palette. The design uses
flat, ruled rows and written statuses rather than relying on color alone.

Browse nodes keeps its search, favorite control, reported metrics and Back
navigation. Its cached list remains visibly separate from current evidence.
Guests keeps its filters, saved views, search, refresh and exact guest
navigation, with distinct live, last observed, and cached states. The Home
preview rows, Tasks list, Settings and individual Node and Guest detail pages
are not restyled by this follow-up.

This changes presentation only. It adds no request, persistence path,
capability, or server operation. Synthetic widget checks include small screens
and large text. Physical Android accessibility and live acceptance are
separate.

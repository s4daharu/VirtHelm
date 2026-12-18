# Watch Brief visual pilot

The pilot covers **Home**, **Incidents**, and **Task details**. It introduces
paper light and neutral charcoal dark surfaces, with slate and copper
accents. System text scaling, AMOLED black and high-contrast preferences
continue to apply. Status uses words and icons as well as color.

Home puts the existing local incident review ahead of the inventory summary.
Cached, stale and partial observations keep their existing labels and limits.
An empty local review queue is not a cluster-health result. Incidents keeps
local acknowledgement separate from the state reported by Proxmox. Task
details makes the worker's reported result easier to see without changing
log pagination, guarded clipboard behavior or the sanitized handoff.

The pilot changes presentation, not request timing, permissions, server
operations, data persistence, or recovery readiness. The shell preserves the
five destinations and mounted tab state. Guest inventory, task list, Nodes,
Settings and other independent routes retain the existing design. The
physical Android accessibility matrix and live server acceptance are separate.

The subsequent [inventory-list extension](405-implementation-watch-brief-inventory-lists.md)
applies Watch Brief to Browse nodes and Guests without changing the detail routes.

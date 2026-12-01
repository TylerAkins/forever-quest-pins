## 1.3.1 - 2026-12-01

- Add `/fqp taint capture on` for blocked map actions. It records the map and tracker fields Blizzard reads before its protected pin calls without installing hooks.
- Map navigation writes now use secure calls and verify the resulting state.
- Document the Blizzard map and quest-log calls addons must not make.

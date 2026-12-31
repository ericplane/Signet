# Performance ledger

Every accepted baseline of the performance gates, newest last. [README.md](README.md) explains the gates and how a
baseline is updated. A gate's `--update --reason="..."` adds its row here. A baseline changed by
`lune run lune/check-perf -- --update` is recorded with `lune run lune/check-ledger -- --record=perf --reason="..."`.
`lune run lune/check-ledger` fails when a baseline file differs from the hash in its newest row.

| Date | Gate | Baseline file | File hash | Signet source | Lune | Reason |
|---|---|---|---|---|---|---|
| 2026-12-25 | perf | `bench/gates/budgets.json` | `07ebaf36f3fb` | `ecec1890a93b` | 0.11.2+748 | first public baseline |
| 2026-12-30 | wire | `bench/gates/wire.json` | `3c0cc1e67b3e` | `a52217c2ac87` | 0.11.2+748 | first public baseline |
| 2026-12-31 | native | `bench/gates/native.json` | `b65600f8a0cc` | `319eedb3257f` | 0.11.2+748 | first public baseline |
| 2026-12-31 | loopback | `bench/gates/loopback.json` | `246dd601bc0f` | `319eedb3257f` | 0.11.2+748 | first public baseline |

# Account lookup benchmark

Measures how much the binary ledger lookup keys from
[#20172](https://github.com/MinaProtocol/mina/pull/20172) speed up transaction
application. Three commits on this branch give the three builds to compare:

| Build | Commit | Lookup keys |
|---|---|---|
| `before` | `7a56227ebe` | sexp, before #20172 |
| `after-sexp` | `7208721bf2` | sexp, with #20172 merged |
| `after-binary` | `450288fc3b` | binary |

`450288fc3b` is for benchmarking only: it makes existing databases unreadable.

## Running

For each build, check out its commit, then build and keep the executable:

```
git checkout <commit>
git submodule update --init --recursive
dune build src/lib/mina_ledger/lookup_bench/lookup_bench.exe
mkdir -p /tmp/lookup-bench
cp -f _build/default/src/lib/mina_ledger/lookup_bench/lookup_bench.exe /tmp/lookup-bench/<build>.exe
```

Then run it, pinned to one core:

```
MINA_PROFILE=dev taskset -c 4 /tmp/lookup-bench/<build>.exe -dir /tmp/lookup-bench/db-<build> -rounds 2
```

The first run creates the database in `-dir`; later runs reuse it. Use a
separate `-dir` for each build, and a new one after changing `-accounts`,
`-blocks`, `-block-size` or `-depth`. Run the builds one at a time, alternating
between them. Each output line is `case,round,microseconds per operation`.

## Results

Medians in µs per operation, over 3 processes of 2 rounds for each build, on an
i7-13700H:

| Case | `before` | `after-sexp` | `after-binary` | Saved, `before` to `after-binary` |
|---|---|---|---|---|
| `lookup-hit` | 17.08 | 17.25 | 4.43 | 12.6 (74%) |
| `lookup-miss` | 16.48 | 16.41 | 4.13 | 12.4 (75%) |
| `pack/payment-existing` | 1217 | 1217 | 1180 | 37 (3.1%) |
| `pack/payment-new` | 1249 | 1248 | 1196 | 53 (4.2%) |
| `pack/zkapp-existing` | 4416 | 4435 | 4344 | 72 (1.6%) |
| `apply/payment-existing` | 4370 | 4374 | 4356 | 14 (0.3%) |
| `apply/payment-new` | 4297 | 4322 | 4287 | 11 (0.2%) |
| `apply/zkapp-existing` | 7453 | 7512 | 7458 | none measured |

- `pack` is block production: no merkle hashing, and a mask per transaction.
- `apply` is block application: accounts are preloaded, and merkle hashes are
  maintained.
- `before` and `after-sexp` use the same keys but differ by up to 0.8% on the
  `apply` cases, so the savings measured there are within the noise.
- The ledger has 200,000 synthetic accounts at depth 35, and the caches are
  warm, so slow disk reads are not covered.
- Every sender in a block is distinct. Repeated senders would need fewer
  database lookups, and so would save less.

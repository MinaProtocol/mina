# Rosetta connectivity test

`mina-rosetta-connectivity-test` joins devnet or mainnet and checks Rosetta
against the live chain.

It only puts tools together:

- `Mina_automation` (`src/lib/testing/mina_automation`) fills the archive database
  (`Archive_db`), and starts and stops the daemon, archive and Rosetta.
- `Rosetta_load` (`src/lib/rosetta_load`) sends the sanity calls and the load
  run through `Rosetta_client`. The same checks run standalone against any
  Rosetta with `mina-rosetta-load` (`src/app/rosetta/load`).

## What a run does

1. **Setup.** It restores the network's newest public dump (at most 5 days
   old) from `mina-archive-dumps` into the database `--postgres-uri` names.
   The caller provides that database, empty, on a running server. Then it
   starts two Rosetta instances (online and offline), an archive node and a
   daemon that joins the network.
2. **Sync.** It waits until Rosetta reports `Synced` and the newest block in
   the archive (Rosetta's `current_block_timestamp`) is less than 4 hours old
   (`Rosetta_load.Sync`, the same wait as `mina-rosetta-load --wait-for-sync`).
3. **Sanity.** It sends one call per endpoint, about a random canonical
   block, MINA account and transaction taken from the archive.
4. **Load.** Each endpoint gets requests at a fixed rate, whether or not
   earlier requests have answered (an open loop). The request arguments are
   sampled from the archive. The run fails on any wrong response and on a p95
   latency above the endpoint's limit. The test samples the resident memory
   of postgres, the archive and Rosetta, and does not check it against a
   limit. `--memory-output-file` writes it as a record for
   `mina-bench-upload`; in CI, the `Perf: Rosetta devnet load memory` job
   compares the record with earlier runs (soft fail).
5. **Compatibility.** It runs `upgrade.sql` twice, then `downgrade.sql` and
   `upgrade.sql` twice. After each round, the archive must write a new block.

On failure, the service logs, the daemon status and the daemon's top-level
logs go to `--artifacts-dir`.

## Local run

Run it from the repository root. Each service binary is taken from
`_build/default` when it is there, else from `PATH` by its installed name
(`mina`, `mina-archive`, `mina-rosetta`).

The daemon and the keypair step need `libp2p_helper`. `make libp2p_helper`
builds it at `src/app/libp2p_helper/result/bin/libp2p_helper`, where a run from
the repository root finds it. To use another copy, set
`MINA_LIBP2P_HELPER_PATH` to its path.

```sh
docker run -d --name rosetta-pg -p 127.0.0.1:5433:5432 \
  -e POSTGRES_USER=pguser -e POSTGRES_PASSWORD=pguser \
  -e POSTGRES_DB=archive postgres:17

make libp2p_helper
dune build src/test/rosetta_connectivity_test src/app/cli/src/mina.exe \
  src/app/archive/archive.exe src/app/rosetta/rosetta.exe
MINA_PROFILE=devnet \
  _build/default/src/test/rosetta_connectivity_test/rosetta_connectivity_test.exe \
  --network devnet \
  --postgres-uri postgres://pguser:pguser@127.0.0.1:5433/archive \
  --compatibility
```

Build with `DUNE_PROFILE=devnet` (or `mainnet`).

## Tuning

- `--load-rates endpoint=rps,...` and `--p95-limits endpoint=ms,...`
  override the defaults in `Rosetta_load.Load.Config`.
- Endpoint names: `network_status`, `network_options`, `block`,
  `account_balance`, `payment_transaction`, `zkapp_transaction`.

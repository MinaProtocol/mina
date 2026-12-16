## Summary
[summary]: #summary

The archive node writes the blocks that it is given. It does not look for a block itself. When a
block is missing, a different program, `mina-missing-blocks-guardian`, finds the gap and fills it
from a bucket of *precomputed blocks* (a precomputed block is a JSON document that holds one block
and the account data that the archive needs to store it).

This RFC proposes to move that program into the archive node, and then to let the archive get its
blocks from a source other than the daemon. It sets one requirement above all others:

> **Serving the daemon must never wait for background work.** The daemon holds a block until the
> archive answers. If the archive answers too slowly, the daemon drops the block. A dropped block is
> a gap, and a gap is what the background work exists to repair. That loop must be impossible by
> construction, not avoided by tuning.

The RFC describes five stages, in the order in which they must land, and states what each stage can
and cannot assume. Stage 1 is done. The audit of an archive database is one module of the guardian
library, and the guardian is the only program that runs it.

## Motivation
[motivation]: #motivation

Three facts from the code decide the design.

**1. The archive accepts blocks from any sender.** `src/app/archive/lib/rpc.ml` declares four RPCs:
`Send_archive_diff`, `Send_precomputed_block`, `Send_versioned_precomputed_block` and
`Send_extensional_block`. `Processor.setup_server` implements all four on the server port of the
archive. `mina advanced archive-blocks` and the GraphQL API of the daemon use the last three. Thus a
new feeder needs no change to the archive node.

**2. The daemon feed carries nothing more that the archive uses.**
`Archive_lib.Diff.Transition_frontier.Breadcrumb_added` carries the block, `accounts_accessed`,
`accounts_created`, `tokens_used` and `sender_receipt_chains_from_parent_ledger`. The `run` loop
reads it as `{ block; accounts_accessed; accounts_created; tokens_used; _ }`, so the receipt chains
are not used, and every other diff goes to a branch that returns `Deferred.unit`. A precomputed
block carries the four fields that are used. Thus an archive that is fed from precomputed blocks
gets the same data through a different transport.

**3. The canonical status does not come from the daemon.** `Processor.Block.update_chain_status`
works from the block height and `genesis_constants.protocol.k` only. Its only other input is a
start point: when `get_highest_canonical_block_opt` returns `None`, it does nothing. The start point
is the genesis block, which `add_genesis_accounts` writes as canonical from `--config-file`. An
archive that starts from genesis, or from a hard fork block, and then gets its blocks from a bucket,
marks its own chain canonical with no daemon.

One hazard stands against these three facts. It is the reason for the order of the stages.

**The sender waits.** `Send_archive_diff` is a write to a `Strict_pipe` that is `Synchronous`. A
`Synchronous` write is not acknowledged until the reader takes the value, and the reader writes one
block fully before it reads again. Thus the RPC call of the daemon is held for as long as the
archive needs. The limit is the RPC heartbeat timeout of 60 seconds
(`Node_config_unconfigurable_constants.rpc_heartbeat_timeout_sec`). After that,
`Archive_client.dispatch` tries again, five times in all, with no wait between the tries. Then the
daemon logs `Could not send breadcrumb to archive` and **drops the block**. The daemon has no
durable queue.

The archive also has three writers that run at the same time: `setup_server` starts one reader for
each of its three pipes, and each reader writes its blocks independently. A fourth writer would make
the hazard larger. The design adds a queue, not a writer.

## Detailed design
[detailed-design]: #detailed-design

### Stage 1 — measure the time that the sender waits (done)

Done in PR #19566, in the releases from 4.0.2.

The archive has a histogram, `Coda_Archive_ingest_duration_ms`, with the label `source` (`diff`,
`precomputed` or `extensional`). It records the time from the moment the archive accepts an ingest
call to the moment the call returns. The call returns when the ingest loop takes the block off its
queue. Thus the value is the time that the block waited behind the blocks that the loop was
writing. It does not include the write of the block itself. The archive must run with
`--metrics-port`.

This is not the database write time. It is the time that the sender waits, which is the one number
that states the requirement. Each later stage is judged against it.

**Baseline.** These are the values of three production archives on 2026-12-04, for the source
`diff`, since the start of each process. No guardian runs in these archives.

| Archive | Version | Requests | Waited more than 16384 ms |
| --- | --- | --- | --- |
| mainnet, cluster 1 | 4.0.4 | 3276 | 22 (0.7 %) |
| mainnet, cluster 2 | 4.0.5-beta1 | 1292 | 8 (0.6 %) |
| devnet | 4.0.5-beta1 | 605 | 0 |

Thus some daemon requests wait for many seconds today, with no background work in the archive. The
cause is not examined here.

**One change is necessary before Stage 2 is judged.** The buckets of the histogram are 1, 4, 16, ...
16384 ms, and the daemon stops at 60000 ms. A wait of 17 seconds and a wait of 59 seconds go to the
same bucket. One more bucket (65536 ms) shows the waits that are near the limit.

### Stage 2 — one writer, daemon blocks first

Replace the three reader loops with one loop that reads the three pipes in a fixed order, the daemon
diff first. A read that does not block gives the order:

```
loop ():
  match Pipe.read_now live with
  | `Ok block          -> write block; loop ()
  | `Nothing_available -> choose [ live becomes readable ; another source has a block ]
```

`Pipe.read_now` answers the question "is a daemon block waiting?" and does not yield. Thus the loop
takes a block of lower priority only when the answer is no.

This stage has no new feature and no guardian. It has these results:

- it removes the concurrent writes that the archive has today;
- one case of the `SELECT`-then-`INSERT` race (PR #19404, issue #19449) becomes impossible between
  these sources, because they do not run at the same time;
- the histogram of Stage 1 shows that the stage did no harm.

**Guarantee.** A daemon block waits for at most **one** insert of lower priority: the insert that is
in progress. It does not wait for a queue, a batch or a full pass. `SET LOCAL statement_timeout` on
the background transaction sets a limit on that one insert. The upgrade script of the archive
(`src/app/archive/upgrade.sql`) sets `statement_timeout` for the same purpose.

### Stage 3 — the guardian in the archive node

**The code today.** `src/app/missing_blocks_guardian` holds one library and one program:

| Part | Content | Depends on `archive_lib` |
| --- | --- | --- |
| `missing_blocks_guardian_lib` | `Audit` (the checks of an archive database, PRs #20144 and #20145), `Recovery`, `Bucket`, `Download`, `Sql`, `Archive_blocks`, `Cli`, `Config` | yes, through `archive_blocks_lib` |
| `mina-missing-blocks-guardian` | the commands `audit`, `single-run` and `daemon` | yes |

The recovery loop does not depend on the method that writes a block:

```
Recovery.restore ~logger ~add_block ~check blocks parent
```

- `check` finds the next missing parent. The program gives `Audit.check ~logger ~pool`, which runs
  the missing-blocks check of the audit in the process.
- `add_block` writes one block file. The program gives `Archive_blocks.add_block`, which calls
  `Archive_blocks_lib.Block_file.add`, and that function calls
  `Processor.add_block_aux_precomputed`: the function that the precomputed block handler of the
  archive calls.

Thus the archive can call the recovery as a library, with no child program and no new channel.

**Precondition: the guardian library must not depend on `archive_lib`.** The archive node cannot
link `missing_blocks_guardian_lib` today, because that library depends on `archive_blocks_lib`,
which depends on `archive_lib`: a dependency cycle. Only one module causes this dependency:
`Archive_blocks`, the 36 lines that give `add_block` to the recovery. `Audit`, `Recovery`,
`Bucket`, `Download`, `Sql`, `Cli` and `Config` need only the HTTP client, the database pool, the
shared health queries (`archive_health_queries`), the command-line helpers (`cli_lib`) and the
logger. Thus `Archive_blocks` moves out of the library and into the program
`mina-missing-blocks-guardian`, and the archive node gives its own `add_block`. The guardian stays
one library. This is a move with no change in behaviour, in a PR of its own.

**The split of the work.** Stage 2 makes a boundary. The work of the guardian goes on the two sides
of it:

| Work | Where it runs | Cost |
| --- | --- | --- |
| audit, download, decode | the guardian loop, not on the write path | network, CPU, database reads |
| write of the block | the one writer, lowest priority | database writes |

In the archive, `add_block` puts the decoded block on the queue of lowest priority and waits for the
result. `Block_file.add` reads the file, decodes it and writes it in one call. It must become two
steps, so that the decode stays in the guardian loop.

The decode is the one step where the guardian can stop the scheduler: the conversion from JSON is
synchronous OCaml code with no point where it yields. `Scheduler.yield_every`, or `run_in_thread` if
a measurement shows the need, prevents that. OCaml 4.14 has one runtime lock, so a thread gives
interleaving at safepoints and not parallelism.

**Flags.** One new flag, `--missing-blocks-source URI`. The guardian program has four settings; in
the archive they become:

| Guardian setting | In the archive |
| --- | --- |
| `--precomputed-blocks-url` | `--missing-blocks-source` |
| `--block-format` | precomputed, for a bucket |
| `--interval` | stays; it controls the speed of the guardian, not the safety |
| `--network` | see the unresolved questions |

A wrong `--interval` makes the guardian slow. It does not make the daemon wait: Stage 2 gives the
safety.

**Limits that the recovery needs.** The recovery of the program follows the first missing parent
until the audit finds none. It has no lower limit on the height and no limit on the number of blocks
in one run. In the archive it needs two things:

- a lower limit: the fork point of the archive, from `runtime_config_opt`, so that it does not look
  for blocks below the first block of the chain;
- batches: some blocks, then a pause, then more blocks. There is **no** maximum size of a gap. A
  long outage is not a reason to refuse the repair. `Audit` logs the size of each gap
  (`missing_blocks_gap`); the archive reports it as a warning with an estimate of the time, so that
  an operator can restore a dump as an alternative.

**Two statements for operators.**

1. **It changes what the archive is.** Today the archive writes only what it is given. With the flag
   set, it makes requests to the network. For that reason the flag is off by default, and the
   program `mina-missing-blocks-guardian` continues to work from the same library. From the release
   that has the flag, the program logs a deprecation warning at start. It stays for some releases
   after that, so that a deployment moves when its operator decides, and then it is removed.
2. **One guardian for each database.** The priority queue is in one process. Two archive nodes on
   one database, each with the guardian on, bring back the concurrent writes that Stage 2 removed. A
   guardian job that runs outside the archive on the same database has the same effect, so it is
   stopped when the flag is set.

**The path of a deployment.** The deployments move in three steps, and each step is independent of
the stages above:

1. from the bash script `missing-blocks-guardian.sh`, which starts `mina-missing-blocks-auditor` and
   reads its log, to `mina-missing-blocks-guardian single-run` (releases from 4.0.5-beta1). A job
   must do this step before it gets a release with PR #20145: without the auditor program, the
   script reports an archive with no missing blocks;
2. `mina-missing-blocks-guardian audit` replaces `mina-missing-blocks-auditor`, with the same checks
   and the same exit code, and the auditor program is removed (PR #20145);
3. from the guardian job to the flag of this stage. The guardian program is deprecated from that
   release and removed some releases later.

### Stage 4 — ask a peer archive, do not build a file name

The guardian finds a block by the name `<network>-<height>-<state hash>.json`. A wrong network name
gives a 404, which is the same answer as for a block that the bucket does not hold. The guardian
program now checks the bucket at start and explains how it built the URL, but it cannot tell the
two cases apart.

An archive database holds all that is necessary to build a block in extensional form:
`mina-extract-blocks` does it today, with `accounts_accessed`, `accounts_created` and `tokens_used`.
`Block_file.add` accepts the extensional format. Thus one RPC with a request and a response is
sufficient:

```
Get_extensional_block : state_hash -> Extensional.Block.t option
```

The archive serves it. The guardian calls it as one more source of blocks, with the bucket and the
directory. There is no name that can be wrong, and "I do not hold it" is an explicit `None`.

A daemon cannot serve this RPC for old blocks. To build the account data, it needs the ledger at
that block (`Precomputed_block.of_block` reads `Staged_ledger.ledger`), and a daemon holds ledgers
only for the blocks in its transition frontier. For a repair of old blocks, the peer must be an
archive.

**Versions.** `src/app/archive/lib/diff.ml` states that the diff types have no version and that the
daemon and the archive must be built from the same sources. A peer RPC is called across versions at
the times when it is most necessary: during a hard fork, or in a repair from an older archive. It
must accept older versions. `Send_versioned_precomputed_block` shows the method: it carries the
block as JSON with a version tag, and the receiver reads each version that it supports with
`Precomputed.Versioned.of_yojson`.

### Stage 5 — a feeder, outside the archive

By fact 1, a process that reads a bucket, or subscribes to a topic, and calls
`Send_versioned_precomputed_block` needs no change to the archive. By fact 3, such an archive marks
its own chain canonical, if it started from a genesis block or a hard fork block.

The difficult part is to find the blocks, not to write them. The guardian can find a block because a
block with no parent gives it the height and the hash of that parent. In the forward direction, the
hash of the next block is not known, and its existence is not known. The feeder needs a list by
prefix, an index object or a notification.

Two limits:

- **Delay.** The upload to the bucket is later than the tip, and `k` confirmations add to that. An
  archive that is fed from a bucket is always behind an archive that is fed from a daemon.
- **Trust.** The daemon feed comes from a node that verified the block.
  `add_block_aux_precomputed` does not verify the proof. Today the operator selects the bucket, so
  this is acceptable. It becomes a stated assumption when the bucket is the primary source.

## Drawbacks
[drawbacks]: #drawbacks

Stage 2 changes the ingest path of a production archive node, and operators see no benefit from it.
Its justification is that Stage 3 needs it, and that it removes concurrent writes.

Stages 3 to 5 each add to the work of the archive process. During an incident, an archive that gets
its own blocks is more difficult to understand than an archive that only writes what it is given.
Stage 1 exists in part so that the analysis can use metrics.

## Unresolved questions
[unresolved-questions]: #unresolved-questions

**The start point of the canonical status.** In each stage, a block stays `pending` until
`update_chain_status` has a canonical block to measure from. An archive that is restored from a dump
that does not go back to genesis has no such block. This is a precondition of all the stages and
this RFC does not solve it.

**The network name of the block files.** The name of a block file starts with the network name. The
runtime configuration has `network_id`, but the field is optional. Stage 3 must decide: a second
flag, or a required field. Stage 4 removes the question for a peer archive.

**The cost of the audit in the archive process.** The recovery runs `Audit.missing_blocks` after
each block that it restores. Its queries read the `blocks` table on the same database as the writer.
They are not on the write path of the daemon, but their load on a mainnet database is not measured.

**What is not proposed.** No schema change, no change to the RPCs that exist, and no change to the
daemon. This keeps each stage small enough for the operators of archive nodes to review.

## Testing
[testing]: #testing

The requirement in the Summary can be tested, and Stage 1 makes that possible. Run a repair of some
thousands of blocks on an archive that also gets blocks from a daemon. The 99th percentile of
`Coda_Archive_ingest_duration_ms{source="diff"}` must not move. The histogram needs the bucket of
65536 ms for this test, so that a wait near the limit of the daemon is visible.

That is the test for Stage 3. It fails if the reasoning in this RFC is wrong.

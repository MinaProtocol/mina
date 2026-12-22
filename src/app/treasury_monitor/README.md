Treasury Monitor
================

`treasury_monitor` reports the state of the Mina decentralised treasury from
an archive database, and raises an alert when something is wrong. The contracts
are in
[MinaFoundation/decentralised-treasury](https://github.com/MinaFoundation/decentralised-treasury).

It only reads. It connects to the archive database and to nothing else, unless
`--fetch-staking-ledgers` or `--ntfy` is given.

The check of the tally
----------------------

The tally decides whether a proposal is paid, and it is the largest circuit of
the treasury. The monitor does not trust it. Whenever a proposal becomes
approved or rejected, or a tally says so, the monitor counts the votes again:

1. It reads the votes from the actions in the archive, and checks that they
   hash to the action state of the proposal's account. A missing or changed
   vote fails this check.
2. It reads the voting weights from an exported staking ledger, and checks
   that its root is the staking ledger of the proposal, and that the chain
   used that ledger with that total currency.
3. It counts the first vote of each key, and applies the acceptance rule of
   the contract.

The rule uses the participation limits of the Test Phase treasury, 1% to 2.5%.
They are part of the contract's verification key, so a treasury deployed with
other limits needs a change to `acceptance.ml`.

An approval that this count does not support is an exploit. So is a tally that
claims other votes than those cast. An approval that cannot be checked also
raises a critical alert.

The count of a proposal without a result is part of the report, so the result
that the tally must have is known before it happens.

Reacting to an exploit
----------------------

An approved proposal can be paid from the start of the next lifecycle. A tally
has no deadline, so when it comes after that start, the payment can follow at
once. Until the payment, three of the five signers of the pause controller can
stop it: they can pause the proposal or the whole treasury.

Unpausing a proposal makes it undecided again, whatever it was before, and it
can then be tallied again. The monitor checks each result.

Alerts
------

- An approval or a rejection that the votes do not support, a tally that claims
  other votes, a result without a tally, or an approval that cannot be checked.
- A warning when the votes of a proposal without a result cannot be counted,
  for example because its staking ledger is missing. This comes before the
  tally, while there is time to repair it.
- A withdrawal from the treasury that is not the execution of a proposal.
  `--acknowledge` silences one that is known.
- An archive that is behind, that lacks blocks of the best chain, or that has
  no treasury or pause controller.

Usage
-----

The profile must be that of the network, for example `MINA_PROFILE=mainnet`.

```shell
$ treasury_monitor.exe status \
    --archive-uri postgres://user:password@localhost:5432/archive \
    --treasury-owner B62qqsNRuugc26j4zx746eyWfUa61rtsW4hMFkB8ri7mFzjuJVXqhNM \
    --from-height 583888 \
    --staking-ledgers ./staking-ledgers
```

- `status` prints the state once. It exits with 0 when there is no alert, 2
  when there is one, and 1 when the check fails.
- `watch` checks every `--interval` seconds. It prints the state when it
  changes, and each alert when it starts and when it is over.

Notifications
-------------

`watch --ntfy https://ntfy.sh/<topic>` also sends each alert to a topic of an
[ntfy](https://ntfy.sh) server, when it starts and when it is over. Critical
alerts have the highest priority. A notification that fails is sent again at
the next check. After a restart, `watch` sends the current alerts again.

Anyone who knows the name of a public topic can read it and write to it, so
choose a name that cannot be guessed. The notifications have the text of the
alerts, but not the errors in the output, which can name files and hosts of the
machine.

Nothing is sent when the monitor itself stops.

Staking ledgers
---------------

The archive does not hold the balances of the staking ledger, so the monitor
needs an export of it for each epoch in which a proposal is created.

With `--fetch-staking-ledgers`, it downloads a missing one with `curl` when a
proposal needs it, and keeps it in the directory of `--staking-ledgers`. The
source is the public bucket `mina-staking-ledgers`, which gets an export of
mainnet every day. Each file is about 300 MB. `watch` tries again at the next
check when a download fails.

Without it, export the ledger yourself. A daemon exports the ledgers of the
current epoch and the next one only. The file must have the name of
the ledger's hash, which `status` prints as `Staking ledger`:

```shell
$ mina ledger export staking-epoch-ledger > staking-ledgers/<ledger hash>.json
```

The monitor computes the root of the file, so the file can come from a source
that is not trusted. This takes about a minute on mainnet. `watch` does it once
for each ledger.

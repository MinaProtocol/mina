## Replayer component test

This folder holds static data which is used when testing replayer component. Name 'component' is used in context of test since it is not na unit tests but also not interfere with other mina components, so it cannot be called integration test. Basically test production version of replayer against manually prepared data and input config file using command:

```
mina-replayer --archive-uri {connection_string} --input-file input.json
```

It expects success

### Ledger hashes

The data is written by the latest release, whose accounts can have another
format than those of this code. `patch_archive_fixture` gives the blocks in the
database the ledger hashes that the replayer computes now; run it after loading
`archive_db.sql`:

```
patch_archive_fixture.exe --archive-uri {connection_string} --network-data-folder src/test/archive/sample_db
```

It only reads the release's precomputed block version, so regenerate the data
with the release, not with this code.

### Genesis block

`genesis_block.json` is the genesis block of the local network that produced
`precomputed_blocks.tar.xz`, under the devnet profile, as a versioned
precomputed block, and its state hash is the parent hash of the height 2
blocks in `precomputed_blocks.tar.xz`. It is built from that network's full
config rather than from `genesis.json`, which keeps only its ledger and
genesis timestamp. Tests send it to
the archive ahead of those blocks, so that their chain reaches genesis even
when the archive, built from newer code, hashes the genesis block it computes
from `genesis.json` differently. It holds no accounts, so a change to the
account format does not affect it.

It must be regenerated along with `precomputed_blocks.tar.xz`, by code whose
latest precomputed block version is the one those blocks were produced at.
`./scripts/regenerate-archive.sh` does so with
`src/test/archive/precomputed_genesis_block`, from the network's
`daemon.json`.

### Regenerate data

The data can be regenerated with the script `./scripts/regenerate-archive.sh`

You can also regenerate it manually.
Mina local network script (./script/mina-local-network/mina-local-network.sh) can be used to bootstrap small network and generate archive data. For example below command is usually used:

```
./scripts/mina-local-network/mina-local-network.sh -a -r -pu postgres -ppw postgres -zt -vt
```

where:
- `-a` run archive (it will automatically create 'archive' schema)
- `-r` removes any artifacts from previous run to have clear situation
- `-pu -ppw` are database connection parameters
- `-zt` ran zkapp transactions
- `-vt` ran simple value transfer transactions

> :warning: Prior to mina-local-network run you need to build mina, archive, zkapp_transaction, logproc apps

It is important to mention that properly generated archive data should have at least 10 canonical blocks as we run replayer tests only on canonical blocks.

After we are satisfied with data generation process. We can dump archive data and prepare input replayer file from genesis_ledger.json file from our local network

#### Full script

Disclaimer: I'm a nix user and has already setup nix on my machine

```
nix develop mina

dune build src/app/cli/src/mina.exe src/app/archive/archive.exe src/app/zkapp_test_transaction/zkapp_test_transaction.exe src/app/logproc/logproc.exe

./scripts/mina-local-network/mina-local-network.sh -a -r -pu postgres -ppw postgres -zt -vt

# archive_db.sql
pg_dump -U postgres -d archive > archive_db.sql

# input file
cp ./scripts/mina-local-network/annotated_ledger.json _tmp.json
echo '{ "genesis_ledger": { "accounts": '$(cat _tmp.json | jq '.accounts')', "num_accounts": '$(cat _tmp.json | jq '.num_accounts')' }}' \
  | jq > ./src/test/archive/sample_db/replayer_input_file.json
rm _tmp.json


```

#### Alternatives

As mentioned in previous section we need to have some canonical blocks in archive database. The more the better. However, with current value of K parameter (responsible for converting pending block into canonical) this process can take a lot of time (> 7hours). Fortunately there are alternative solutions  for this problem.

a) We can alter input config and use `target_epoch_ledgers_state_hash` property in replayer input file to inform replayer that we want to replay also pending blocks. Example:

```
{
    "target_epoch_ledgers_state_hash": "3NLbZ28M72eewCxYUCE3CwQo5c7wPzoiGcNC5Bbe8oEnrutXtZt9",
    "genesis_ledger": {
    "name": "release",
    "num_accounts": 250,
    "accounts": [
     {
      "pk": "B62qkamwHMkTvY3t9wu4Aw4LJTDJY4m6Sk48pJ2kSMtV1fxKP2SSzWq",
   .....

```

b) Convert pending chain to canonical blocks using helper script:

`./src/test/archive/sample_db/convert_chain_to_canonical.sh postgres://postgres:postgres@localhost:5432/archive '3NLbZ28M72eewCxYUCE3CwQo5c7wPzoiGcNC5Bbe8oEnrutXtZt9'`

As a result archive database will now have blocks which are a part of chain from genesis block to target block, converted to canonical. All blocks which are not a part of mentioned chain and have height smaller than target blocks will be orphaned. Rest will be left intact as pending. DO NOT USE on production.

### Dependencies

Replayer component tests uses postgres database only. It need to be accessible from host machine



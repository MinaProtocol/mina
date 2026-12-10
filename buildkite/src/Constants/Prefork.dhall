-- The prefork release: the release the network runs before the fork. Its
-- packages (the prefork daemon and the prefork genesis ledger tool) come from
-- the legacy root of the CI cache. The packaging and the docker images read
-- this one version.
--
-- sourceFormat is the account format of that release, and so of the state dump
-- that the hardfork package is built from. This one value selects how the
-- ledgers are built and how they are verified:
--
--   Mesa     The dump has zkapp_version and this branch's accounts do not.
--            mina-create-genesis reads the dump with --from-mesa, the packaged
--            ledger hashes differ from those of the fork block by design, and
--            the block check does not compare them (--ledger-migration).
--   Current  The dump is in this branch's account format. mina-create-genesis
--            reads it with --identity-conversion, which checks that the
--            accounts hash to the dump's ledger hashes, and the block check
--            compares the packaged ledger hashes with the fork block.
--
-- Change it to Current when the prefork release has this branch's account
-- format.

let SourceFormat = < Mesa | Current >

let sourceFormat = SourceFormat.Mesa

in  { version = "4.0.3-73134bf"
    , SourceFormat = SourceFormat
    , sourceFormat = sourceFormat
    , sourceFormatName =
        merge { Mesa = "mesa", Current = "current" } sourceFormat
    }

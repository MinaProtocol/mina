let Network = ../Network.dhall

let Profile = ../Profiles.dhall

let Package
    : Type
    = < Profile
      | DaemonGeneric
      | DaemonConfig
      | DaemonHardforkConfig
      | DaemonAutomode
      | DaemonPostfork
      | DaemonPrefork
      | DaemonStorageToolbox
      | PreforkGenesisLedger
      | Archive
      | ArchiveGeneric
      | RosettaGeneric
      | Rosetta
      | LogProc
      | DelegationVerifier
      >

let buildToken =
          \(package : Package)
      ->  \(profile : Profile.Type)
      ->  \(network : Network.Type)
      ->  merge
            { Profile = "profile_${Profile.lowerName profile}"
            , DaemonGeneric = "daemon_generic"
            , DaemonConfig = "daemon_${Network.lowerName network}_config"
            , DaemonHardforkConfig =
                "daemon_${Network.lowerName network}_hardfork_config"
            , DaemonAutomode = "daemon_${Network.lowerName network}_automode"
            , DaemonPostfork = "daemon_${Network.lowerName network}_postfork"
            , DaemonPrefork = "daemon_${Network.lowerName network}_prefork"
            , DaemonStorageToolbox = "daemon_storage_toolbox"
            , PreforkGenesisLedger =
                "prefork_${Network.lowerName network}_genesis_ledger"
            , Archive = "archive_${Network.lowerName network}"
            , ArchiveGeneric = "archive_generic"
            , RosettaGeneric = "rosetta_generic"
            , Rosetta = "rosetta_${Network.lowerName network}"
            , LogProc = "logproc"
            , DelegationVerifier = "delegation_verify"
            }
            package

let test_profile_token =
        assert
      :     "profile_lightnet"
        ===  buildToken
               Package.Profile
               Profile.Type.Lightnet
               Network.Type.Devnet

let test_daemon_config_token =
        assert
      :     "daemon_devnet_config"
        ===  buildToken
               Package.DaemonConfig
               Profile.Type.Devnet
               Network.Type.Devnet

in  { Type = Package, buildToken = buildToken }

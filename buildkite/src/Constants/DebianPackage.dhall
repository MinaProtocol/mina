let Network = ./Network.dhall

let Profile = ./Profiles.dhall

let Package
    : Type
    = < Daemon | Archive | Rosetta | LogProc >

let MainPackages =
      [ Package.Daemon, Package.Archive, Package.LogProc, Package.Rosetta ]

let AuxiliaryPackages = [] : List Package

let capitalName =
          \(package : Package)
      ->  merge
            { Daemon = "Daemon"
            , Archive = "Archive"
            , LogProc = "Logproc"
            , Rosetta = "Rosetta"
            }
            package

let lowerName =
          \(package : Package)
      ->  merge
            { Daemon = "daemon"
            , Archive = "archive"
            , LogProc = "logproc"
            , Rosetta = "rosetta"
            }
            package

let debianName =
          \(package : Package)
      ->  \(profile : Profile.Type)
      ->  \(network : Network.Type)
      ->  merge
            { Daemon =
                "mina-${Network.lowerName network}${Profile.toLabelSegment
                                                      profile}"
            , Rosetta =
                "mina--rosetta-${Network.lowerName
                                   network}${Profile.toLabelSegment profile}"
            , Archive = "mina-archive"
            , LogProc = "mina-logproc"
            }
            package

in  { Type = Package
    , MainPackages = MainPackages
    , AuxiliaryPackages = AuxiliaryPackages
    , capitalName = capitalName
    , lowerName = lowerName
    , debianName = debianName
    }

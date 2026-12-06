let Network = ../Network.dhall

let Profile
    : Type
    = < Devnet | Mainnet | Lightnet >

let capitalName =
          \(profile : Profile)
      ->  merge
            { Devnet = "Devnet", Mainnet = "Mainnet", Lightnet = "Lightnet" }
            profile

let lowerName =
          \(profile : Profile)
      ->  merge
            { Devnet = "devnet", Mainnet = "mainnet", Lightnet = "lightnet" }
            profile

let duneProfile =
          \(profile : Profile)
      ->  merge
            { Devnet = "devnet", Mainnet = "mainnet", Lightnet = "lightnet" }
            profile

let fromNetwork =
          \(network : Network.Type)
      ->  merge { Devnet = Profile.Devnet, Mainnet = Profile.Mainnet } network

let toSuffixUppercase =
          \(profile : Profile)
      ->  merge
            { Devnet = "Devnet", Mainnet = "Mainnet", Lightnet = "Lightnet" }
            profile

let toSuffixLowercase =
          \(profile : Profile)
      ->  merge
            { Devnet = "devnet", Mainnet = "mainnet", Lightnet = "lightnet" }
            profile

let toLabelSegment =
          \(profile : Profile)
      ->  merge
            { Devnet = "-devnet", Mainnet = "-mainnet", Lightnet = "-lightnet" }
            profile

let toExtraLabelSegment =
          \(profile : Profile)
      ->  merge { Devnet = "", Mainnet = "", Lightnet = "-lightnet" } profile

let profileName =
          \(profile : Profile)
      ->  merge
            { Devnet = "mina-devnet-profile"
            , Mainnet = "mina-mainnet-profile"
            , Lightnet = "mina-lightnet"
            }
            profile

in  { Type = Profile
    , capitalName = capitalName
    , lowerName = lowerName
    , duneProfile = duneProfile
    , toSuffixUppercase = toSuffixUppercase
    , fromNetwork = fromNetwork
    , toSuffixLowercase = toSuffixLowercase
    , toLabelSegment = toLabelSegment
    , toExtraLabelSegment = toExtraLabelSegment
    , profileName = profileName
    }

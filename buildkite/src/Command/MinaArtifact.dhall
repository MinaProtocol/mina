let B = ../External/Buildkite.dhall

let B/If = B.definitions/commandStep/properties/if/Type

let Prelude = ../External/Prelude.dhall

let List/map = Prelude.List.map

let List/concatMap = Prelude.List.concatMap

let Optional/default = Prelude.Optional.default

let Text/concatSep = Prelude.Text.concatSep

let Command = ./Base.dhall

let Cmd = ../Lib/Cmds.dhall

let Pipeline = ../Pipeline/Dsl.dhall

let PipelineTag = ../Pipeline/Tag.dhall

let PipelineScope = ../Pipeline/Scope.dhall

let JobSpec = ../Pipeline/JobSpec.dhall

let Size = ./Size.dhall

let DockerImage = ./DockerImage.dhall

let DebianVersions = ../Constants/DebianVersions.dhall

let DebianRepo = ../Constants/DebianRepo.dhall

let DockerPublish = ../Constants/Docker/Publish.dhall

let DockerRepo = ../Constants/DockerRepo.dhall

let DebianChannel = ../Constants/DebianChannel.dhall

let Profiles = ../Constants/Profiles.dhall

let Network = ../Constants/Network.dhall

let BuildFlags = ../Constants/BuildFlags.dhall

let CacheVariant = ../Constants/CacheVariant.dhall

let Docker = ../Constants/Docker/Package.dhall

let DockerCommand = ./Docker/Type.dhall

let BaseImage = ../Constants/Docker/BaseImage.dhall

let Artifact = ../Constants/Artifact/Artifacts.dhall

let Toolchain = ../Constants/Toolchain.dhall

let Arch = ../Constants/Arch.dhall

let Prefork = ../Constants/Prefork.dhall

let Expr = ../Pipeline/Expr.dhall

let PackagingSpec =
      { Type =
          { prefix : Text
          , artifacts : List Artifact.Type
          , debVersion : DebianVersions.DebVersion
          , buildFlags : BuildFlags.Type
          , toolchainSelectMode : Toolchain.SelectionMode
          , extraBuildEnvs : List Text
          , scope : List PipelineScope.Type
          , tags : List PipelineTag.Type
          , channel : DebianChannel.Type
          , debianRepo : DebianRepo.Type
          , buildScript : Text
          , arch : Arch.Type
          , deb_legacy_version : Text
          , deb_legacy_githash_config : Text
          , docker_repo : DockerRepo.Type
          , generic : Bool
          , suffix : Optional Text
          , if_ : Optional B/If
          , includeIf : List Expr.Type
          , excludeIf : List Expr.Type
          }
      , default =
          { prefix = "MinaArtifact"
          , artifacts = [ Artifact.Type.LogProc ]
          , buildScript = "./buildkite/scripts/build-release.sh"
          , debVersion = DebianVersions.DebVersion.Bookworm
          , buildFlags = BuildFlags.Type.None
          , toolchainSelectMode = Toolchain.SelectionMode.ByDebianAndArch
          , tags = [ PipelineTag.Type.Long, PipelineTag.Type.Release ]
          , scope = PipelineScope.Full
          , channel = DebianChannel.Type.Unstable
          , debianRepo = DebianRepo.Type.Unstable
          , extraBuildEnvs = [] : List Text
          , suffix = None Text
          , deb_legacy_version = Prefork.version
          , deb_legacy_githash_config = ""
          , arch = Arch.Type.Amd64
          , docker_repo = DockerRepo.Type.InternalEurope
          , generic = False
          , if_ = None B/If
          , includeIf = [] : List Expr.Type
          , excludeIf = [] : List Expr.Type
          }
      }

let AppsSpec =
    -- What an app build actually needs, and nothing else.
    --
    -- The app build compiles EVERYTHING: build-artifact.sh runs a fixed set of
    -- make targets and never looks at an artifact list. Nor does anything
    -- downstream of it -- the apps cache variant is derived from arch and build
    -- flags alone (there is one cache per codename/arch/flags, not per network
    -- or profile). So an app build has no artifacts, no network and no profile:
    -- those describe what gets PACKAGED from the binaries afterwards, which is
    -- the packaging job's business.
    --
    -- nameSegment exists only so a second app job can be told apart by name; it
    -- is not a network selector. There is nothing network-specific to select.
      { Type =
          { prefix : Text
          , nameSegment : Text
          , debVersion : DebianVersions.DebVersion
          , buildFlags : BuildFlags.Type
          , arch : Arch.Type
          , toolchainSelectMode : Toolchain.SelectionMode
          , extraBuildEnvs : List Text
          , scope : List PipelineScope.Type
          , tags : List PipelineTag.Type
          , if_ : Optional B/If
          , includeIf : List Expr.Type
          , excludeIf : List Expr.Type
          }
      , default =
          { prefix = "MinaArtifact"
          , nameSegment = ""
          , debVersion = DebianVersions.DebVersion.Bookworm
          , buildFlags = BuildFlags.Type.None
          , arch = Arch.Type.Amd64
          , toolchainSelectMode = Toolchain.SelectionMode.ByDebianAndArch
          , extraBuildEnvs = [] : List Text
          , scope = PipelineScope.Full
          , tags = [ PipelineTag.Type.Long, PipelineTag.Type.Release ]
          , if_ = None B/If
          , includeIf = [] : List Expr.Type
          , excludeIf = [] : List Expr.Type
          }
      }

let appsLabelSuffix
    : AppsSpec.Type -> Text
    =     \(spec : AppsSpec.Type)
      ->  "${DebianVersions.capitalName
               spec.debVersion} ${BuildFlags.toSuffixUppercase
                                    spec.buildFlags}${Arch.labelSuffix
                                                        spec.arch}"

let appsSpecVariant
    : AppsSpec.Type -> Text
    =     \(spec : AppsSpec.Type)
      ->  merge
            { None = merge { Amd64 = "", Arm64 = "arm64" } spec.arch
            , Instrumented =
                merge
                  { Amd64 = "instrumented", Arm64 = "instrumented-arm64" }
                  spec.arch
            }
            spec.buildFlags

let appsSpecTreeVariant
    : AppsSpec.Type -> Text
    =     \(spec : AppsSpec.Type)
      ->  "${DebianVersions.lowerName
               spec.debVersion}${BuildFlags.toLabelSegment
                                   spec.buildFlags}${Arch.toSuffixLowercase
                                                       spec.arch}"

let appsBuildEnvs =
    -- Deliberately excludes MINA_BUILD_MAINNET and the PREFORK_* pair that the
    -- packaging envs carry: MINA_BUILD_MAINNET is read by nothing at all, and
    -- PREFORK_LEGACY_VERSION / PREFORK_GITHASH_CONFIG are read only by
    -- scripts/debian/builder-helpers.sh when it assembles the prefork packages.
    -- None of them influence compilation.
          \(spec : AppsSpec.Type)
      ->    [ "AWS_ACCESS_KEY_ID"
            , "AWS_SECRET_ACCESS_KEY"
            , "MINA_BRANCH=\$BUILDKITE_BRANCH"
            , "MINA_COMMIT_SHA1=\$BUILDKITE_COMMIT"
            , "MINA_DEB_CODENAME=${DebianVersions.lowerName spec.debVersion}"
            , "ARCHITECTURE=${Arch.lowerName spec.arch}"
            ]
          # BuildFlags.buildEnvs spec.buildFlags
          # spec.extraBuildEnvs
          # DebianVersions.overrideEnvs

let primaryNetwork
    : PackagingSpec.Type -> Network.Type
    =     \(spec : PackagingSpec.Type)
      ->  Optional/default
            Network.Type
            Network.Type.Devnet
            (List/head Network.Type (Artifact.networks spec.artifacts))

let networkSegment
    : PackagingSpec.Type -> Text
    =
      -- What a packaging job builds: Devnet, Mainnet or Generic (the
      -- network-less packages). Named in both the job name and the label.
          \(spec : PackagingSpec.Type)
      ->        if spec.generic

          then  "Generic"

          else  Network.capitalName (primaryNetwork spec)

let labelSuffix
    : PackagingSpec.Type -> Text
    =     \(spec : PackagingSpec.Type)
      ->  "${networkSegment
               spec} ${DebianVersions.capitalName
                         spec.debVersion} ${BuildFlags.toSuffixUppercase
                                              spec.buildFlags}${Arch.labelSuffix
                                                                  spec.arch}"

let baseNameSuffix
    : PackagingSpec.Type -> Text
    =     \(spec : PackagingSpec.Type)
      ->  "${DebianVersions.capitalName
               spec.debVersion}${BuildFlags.toSuffixUppercase
                                   spec.buildFlags}${Arch.nameSuffix spec.arch}"

let nameSuffix
    : PackagingSpec.Type -> Text
    =     \(spec : PackagingSpec.Type)
      ->  "${networkSegment spec}${baseNameSuffix spec}"

let selfName
    : PackagingSpec.Type -> Text
    = \(spec : PackagingSpec.Type) -> "${spec.prefix}${nameSuffix spec}"

let genericBuildName
    : PackagingSpec.Type -> Text
    = \(spec : PackagingSpec.Type) -> "${spec.prefix}${baseNameSuffix spec}"

let genericPackagingName
    : PackagingSpec.Type -> Text
    =
      -- The job that builds the network-less packages of a codename:
      -- mina-generic, mina-archive-generic, mina-rosetta-generic and the
      -- tools. Every image of that codename installs some of them, whatever
      -- network it is for, so they belong to one job rather than to whichever
      -- network happened to also build them.
      --
      -- Not genericBuildName, which has no Generic segment and names the APP
      -- build.
          \(spec : PackagingSpec.Type)
      ->  "${spec.prefix}Generic${baseNameSuffix spec}"

let DockerService =
      { service : Docker.Type, network : Network.Type, profile : Profiles.Type }

let expandDockerServices =
          \(artifact : Artifact.Type)
      ->  let net = Artifact.resolvedNetwork artifact

          let prof = Artifact.profile artifact

          let mk =
                    \(svc : Docker.Type)
                ->  { service = svc, network = net, profile = prof }

          let none = [] : List DockerService

          in  merge
                { Daemon =
                        \(_ : { network : Network.Type })
                    ->  [ mk (Docker.Type.Daemon { network = net }) ]
                , DaemonGeneric = [ mk Docker.Type.DaemonGeneric ]
                , DaemonProfiled =
                        \(_ : { profile : Profiles.Type })
                    ->  [ mk (Docker.Type.DaemonProfiled { profile = prof }) ]
                , DaemonLegacyHardfork =
                        \(_ : { network : Network.Type })
                    ->  [ mk
                            (Docker.Type.DaemonLegacyHardfork { network = net })
                        ]
                , DaemonAutoHardfork =
                        \(_ : { network : Network.Type })
                    ->  [ mk (Docker.Type.DaemonAutoHardfork { network = net })
                        ]
                , DaemonPrefork = \(_ : { network : Network.Type }) -> none
                , DaemonPostfork = \(_ : { network : Network.Type }) -> none
                , CreatePreforkGenesis =
                    \(_ : { network : Network.Type }) -> none
                , DaemonStorageToolbox = none
                , LogProc = none
                , ArchiveGeneric = none
                , Archive =
                        \(_ : { network : Network.Type })
                    ->  [ mk (Docker.Type.Archive { network = net }) ]
                , RosettaGeneric = none
                , Rosetta =
                        \(_ : { network : Network.Type })
                    ->  [ mk Docker.Type.RosettaGeneric
                        , mk (Docker.Type.Rosetta { network = net })
                        ]
                , DelegationVerifier = [ mk Docker.Type.DelegationVerifier ]
                , Toolchain = none
                }
                artifact

let appsVariant
    : PackagingSpec.Type -> Text
    =     \(spec : PackagingSpec.Type)
      ->  merge
            { None = merge { Amd64 = "", Arm64 = "arm64" } spec.arch
            , Instrumented =
                merge
                  { Amd64 = "instrumented", Arm64 = "instrumented-arm64" }
                  spec.arch
            }
            spec.buildFlags

let tents
    : PackagingSpec.Type -> Text
    =
      -- profileTents plus the mina-<network> tents. The latter are left out of
      -- instrumented builds: the tent carries no suffix, so both jobs of one
      -- codename would write the same .deb into one cache directory.
          \(spec : PackagingSpec.Type)
      ->  let networkTents =
                merge
                  { None = Artifact.networkTents spec.artifacts
                  , Instrumented = [] : List Text
                  }
                  spec.buildFlags

          in  Text/concatSep
                " "
                (Artifact.profileTents spec.artifacts # networkTents)

let build_artifacts
    : PackagingSpec.Type -> Command.Type
    =     \(spec : PackagingSpec.Type)
      ->  let nets = Artifact.networks spec.artifacts

          let debianTokens =
                Text/concatSep
                  " "
                  ( List/map
                      Artifact.Type
                      Text
                      Artifact.toDebianToken
                      spec.artifacts
                  )

          let appsCacheWrite =
                Cmd.run
                  "./buildkite/scripts/apps/write_to_cache.sh ${DebianVersions.lowerName
                                                                  spec.debVersion} ${appsVariant
                                                                                       spec}"

          in  Command.build
                Command.Config::{
                , commands =
                      Toolchain.select
                        Toolchain.Spec::{
                        , mode = spec.toolchainSelectMode
                        , debVersion = spec.debVersion
                        , arch = spec.arch
                        , submodules = True
                        }
                        (   [ "AWS_ACCESS_KEY_ID"
                            , "AWS_SECRET_ACCESS_KEY"
                            , "MINA_BRANCH=\$BUILDKITE_BRANCH"
                            , "MINA_COMMIT_SHA1=\$BUILDKITE_COMMIT"
                            , "MINA_DEB_CODENAME=${DebianVersions.lowerName
                                                     spec.debVersion}"
                            , "ARCHITECTURE=${Arch.lowerName spec.arch}"
                            , Network.foldMinaBuildMainnetEnv nets
                            , "PREFORK_LEGACY_VERSION=${spec.deb_legacy_version}"
                            , "PREFORK_GITHASH_CONFIG=${spec.deb_legacy_githash_config}"
                            , "MINA_DEB_RELEASE=${DebianChannel.effective
                                                    spec.channel}"
                            ]
                          # BuildFlags.buildEnvs spec.buildFlags
                          # spec.extraBuildEnvs
                          # DebianVersions.overrideEnvs
                        )
                        "${spec.buildScript} ${debianTokens} ${tents spec}"
                    # [ Cmd.run
                          "./buildkite/scripts/debian/write_to_cache.sh ${DebianVersions.lowerName
                                                                            spec.debVersion} ${CacheVariant.segment
                                                                                                 spec.buildFlags
                                                                                                 spec.arch}"
                      , Cmd.run
                          "./buildkite/scripts/release/write_build_record.sh packaging ${DebianVersions.lowerName
                                                                                           spec.debVersion} ${CacheVariant.segment
                                                                                                                spec.buildFlags
                                                                                                                spec.arch}"
                      , appsCacheWrite
                      ]
                , label = "Debian: Build ${labelSuffix spec}"
                , key = "build-deb-pkg${Optional/default Text "" spec.suffix}"
                , target = Size.Multi
                , if_ = spec.if_
                , retries =
                  [ Command.Retry::{
                    , exit_status = Command.ExitStatus.Code +2
                    , limit = Some 2
                    }
                  ]
                }

let commonBuildEnvs =
    -- MINA_DEB_RELEASE is the channel: the apt component the packages are
    -- published into. builder-helpers.sh checks it against the known channels
    -- and defaults it to "unstable".
          \(spec : PackagingSpec.Type)
      ->  let nets = Artifact.networks spec.artifacts

          in    [ "AWS_ACCESS_KEY_ID"
                , "AWS_SECRET_ACCESS_KEY"
                , "MINA_BRANCH=\$BUILDKITE_BRANCH"
                , "MINA_COMMIT_SHA1=\$BUILDKITE_COMMIT"
                , "MINA_DEB_CODENAME=${DebianVersions.lowerName
                                         spec.debVersion}"
                , "ARCHITECTURE=${Arch.lowerName spec.arch}"
                , "FORCE_DOCKER_OVERWRITE"
                , Network.foldMinaBuildMainnetEnv nets
                , "PREFORK_LEGACY_VERSION=${spec.deb_legacy_version}"
                , "PREFORK_GITHASH_CONFIG=${spec.deb_legacy_githash_config}"
                , "MINA_DEB_RELEASE=${DebianChannel.effective spec.channel}"
                , "MINA_APPS_CACHE_ROOT"
                ]
              # BuildFlags.buildEnvs spec.buildFlags
              # spec.extraBuildEnvs
              # DebianVersions.overrideEnvs

let treeVariant =
          \(spec : PackagingSpec.Type)
      ->  "${DebianVersions.lowerName
               spec.debVersion}${BuildFlags.toLabelSegment
                                   spec.buildFlags}${Arch.toSuffixLowercase
                                                       spec.arch}"

let appsJobName
    : PackagingSpec.Type -> Text
    =
      -- genericBuildName, not selfName: the app build carries no network (see
      -- AppsSpec), so every packaging job of one codename/flags/arch shares the
      -- single network-less app job.
      \(spec : PackagingSpec.Type) -> "${genericBuildName spec}Apps"

let build_apps
    : AppsSpec.Type -> Command.Type
    =     \(spec : AppsSpec.Type)
      ->  let appsCacheWrite =
                Cmd.run
                  "./buildkite/scripts/apps/write_to_cache.sh ${DebianVersions.lowerName
                                                                  spec.debVersion} ${appsSpecVariant
                                                                                       spec}"

          in  Command.build
                Command.Config::{
                , commands =
                      Toolchain.select
                        Toolchain.Spec::{
                        , mode = spec.toolchainSelectMode
                        , debVersion = spec.debVersion
                        , arch = spec.arch
                        , submodules = True
                        }
                        (appsBuildEnvs spec)
                        "./buildkite/scripts/build-artifact.sh"
                    # [ appsCacheWrite
                      , Cmd.run
                          "./buildkite/scripts/apps/write_build_manifest_to_cache.sh ${DebianVersions.lowerName
                                                                                         spec.debVersion} ${appsSpecTreeVariant
                                                                                                              spec}"
                      , Cmd.run
                          "./buildkite/scripts/release/write_build_record.sh binaries ${DebianVersions.lowerName
                                                                                          spec.debVersion} ${appsSpecVariant
                                                                                                               spec}"
                      ]
                , label = "Build apps: ${appsLabelSuffix spec}"
                , key = "build-apps"
                , target = Size.Multi
                , if_ = spec.if_
                , retries =
                  [ Command.Retry::{
                    , exit_status = Command.ExitStatus.Code +2
                    , limit = Some 2
                    }
                  ]
                }

let debianTokens
    : PackagingSpec.Type -> Text
    =     \(spec : PackagingSpec.Type)
      ->  Text/concatSep
            " "
            (List/map Artifact.Type Text Artifact.toDebianToken spec.artifacts)

let buildDebianFromApps
    : PackagingSpec.Type -> Text -> List Cmd.Type
    =     \(spec : PackagingSpec.Type)
      ->  \(tokens : Text)
      ->  Toolchain.select
            Toolchain.Spec::{
            , mode = spec.toolchainSelectMode
            , debVersion = spec.debVersion
            , arch = spec.arch
            , submodules = False
            }
            (commonBuildEnvs spec)
            "APPS_VARIANT=${appsVariant
                              spec} ./buildkite/scripts/debian/build-from-cache.sh ${treeVariant
                                                                                       spec} ${tokens}"

let appsFromAnotherBuild
    : Optional Text
    =
      -- Set when MINA_APPS_CACHE_ROOT names an earlier build, which is what a
      -- packaging-only pipeline does. See restore_build_tree.sh.
      Some env:MINA_APPS_CACHE_ROOT as Text ? None Text

let genericFromAnotherBuild
    : Optional Text
    =
      -- Set when MINA_GENERIC_CACHE_ROOT names the build that made the
      -- network-less packages (the PackagingAmd64Generic stage). The network
      -- jobs then read those .debs from it (read_all_from_cache.sh) and take the
      -- generic image from the registry, so neither is built a second time with
      -- the same version.
      Some env:MINA_GENERIC_CACHE_ROOT as Text ? None Text

let buildCacheDir
    : Text -> Text
    =
      -- Packaging never pushes. It writes its images here (build.sh
      -- --build-cache-dir), and the publish stage pushes them after the gate
      -- (publish_from_cache.sh), as it publishes the debians.
      \(build : Text) -> "/var/storagebox/${build}/docker-images"

let ownBuildCacheDir = buildCacheDir "\\\${BUILDKITE_BUILD_ID}"

let genericBuildCacheDir
    : Text
    =
      -- The -generic images: built by this build, or by the generic stage
      -- when MINA_GENERIC_CACHE_ROOT names it.
      merge
        { Some = buildCacheDir, None = ownBuildCacheDir }
        genericFromAnotherBuild

let dependsOnGenericJob
    : List Command.TaggedKey.Type -> List Command.TaggedKey.Type
    =
      -- Nothing to wait for when the generic packages came from another build.
          \(deps : List Command.TaggedKey.Type)
      ->  Prelude.Optional.fold
            Text
            genericFromAnotherBuild
            (List Command.TaggedKey.Type)
            (\(_ : Text) -> [] : List Command.TaggedKey.Type)
            deps

let dependsOnApps
    : PackagingSpec.Type -> List Command.TaggedKey.Type
    =
      -- Nothing to wait for when the apps came from an earlier build.
      --
      -- The dependency names a job by key, and a packaging-only pipeline does
      -- not select the app build at all, so the key is absent and Buildkite
      -- leaves every packaging step in waiting_failed: no job runs, no job
      -- fails, and the build reports failure with nothing in it to look at.
          \(spec : PackagingSpec.Type)
      ->  Prelude.Optional.fold
            Text
            appsFromAnotherBuild
            (List Command.TaggedKey.Type)
            (\(_ : Text) -> [] : List Command.TaggedKey.Type)
            [ { name = appsJobName spec, key = "build-apps" } ]

let build_debian
    : PackagingSpec.Type -> Command.Type
    =     \(spec : PackagingSpec.Type)
      ->  Command.build
            Command.Config::{
            , commands =
                  buildDebianFromApps spec "${debianTokens spec} ${tents spec}"
                # [ Cmd.run
                      "./buildkite/scripts/debian/write_to_cache.sh ${DebianVersions.lowerName
                                                                        spec.debVersion} ${CacheVariant.segment
                                                                                             spec.buildFlags
                                                                                             spec.arch}"
                  , Cmd.run
                      "./buildkite/scripts/release/write_build_record.sh packaging ${DebianVersions.lowerName
                                                                                       spec.debVersion} ${CacheVariant.segment
                                                                                                            spec.buildFlags
                                                                                                            spec.arch}"
                  ]
            , label = "Debian: Build ${labelSuffix spec}"
            , key = "build-deb-pkg${Optional/default Text "" spec.suffix}"
            , depends_on = dependsOnApps spec
            , target = Size.Multi
            , if_ = spec.if_
            , retries =
              [ Command.Retry::{
                , exit_status = Command.ExitStatus.Code +2
                , limit = Some 2
                }
              ]
            }

let docker_step
    : DockerService -> PackagingSpec.Type -> List DockerImage.Step.Type
    =     \(entry : DockerService)
      ->  \(spec : PackagingSpec.Type)
      ->  let network = entry.network

          let profile = entry.profile

          let netSeg = "-${Network.lowerName network}-docker-image"

          let genericJobDebs
              : List Command.TaggedKey.Type
              =
                -- Every image of a codename installs its .deb files out of ONE
                -- directory of the build cache, which every packaging job of
                -- that codename writes into. So a mainnet image needs the
                -- packages of the network-less job as well as its own: the
                -- mainnet archive image installs mina-archive-generic, and the
                -- mainnet job builds archive_mainnet and not archive_generic.
                --
                -- That was already true and nothing said so. Both jobs happened
                -- to run and the file happened to be there in time. A selection
                -- that asks for mainnet alone does not run the other job at
                -- all, so the package would simply not exist.
                --
                -- The Generic job itself needs nothing added.
                      if spec.generic

                then  [] : List Command.TaggedKey.Type

                else  dependsOnGenericJob
                        [ { name = genericPackagingName spec
                          , key = "build-deb-pkg"
                          }
                        ]

          let deps
              : List Command.TaggedKey.Type
              =   [ { name = selfName spec, key = "build-deb-pkg" } ]
                # genericJobDebs

          let withDocker =
                    \(dep : Docker.Type)
                ->    deps
                    # [ { name = selfName spec
                        , key = "${Docker.lowerName dep}${netSeg}"
                        }
                      ]

          let genericNetwork = Network.Type.Devnet

          let baseImage =
              -- Only the services whose Dockerfile is assembled from the shared
              -- base-deps fragment take this; the *-configured/-profiled images
              -- are FROM an already-built mina image, and rosetta has its own
              -- (postgres-heavy) base.
                Some (BaseImage.imageFor spec.debVersion spec.arch)

          let dependsOnGeneric =
                      if spec.generic

                then  deps

                else    deps
                      # dependsOnGenericJob
                          [ { name = genericPackagingName spec
                            , key =
                                "${Docker.lowerName
                                     Docker.Type.DaemonGeneric}-${Network.lowerName
                                                                    genericNetwork}-docker-image"
                            }
                          ]

          let size = Size.XLarge

          let daemonProfiled =
                DockerImage.ReleaseSpec::{
                , deps = dependsOnGeneric
                , service = Docker.Type.DaemonProfiled { profile = profile }
                , base_cache_dir = Some genericBuildCacheDir
                , network = network
                , deb_codename = spec.debVersion
                , deb_profile = profile
                , build_flags = spec.buildFlags
                , deb_install_mode = DockerImage.DebianInstallMode.DownloadOnly
                , arch = spec.arch
                , size = size
                }

          in  merge
                { DaemonAutoHardfork =
                        \(args : { network : Network.Type })
                    ->  [ DockerImage.Step::{
                          , image = DockerImage.ReleaseSpec::{
                            , deps =
                                withDocker
                                  (Docker.Type.Daemon { network = network })
                            , service =
                                Docker.Type.DaemonAutoHardfork
                                  { network = network }
                            , network = network
                            , base_image = baseImage
                            , deb_codename = spec.debVersion
                            , deb_profile = profile
                            , build_flags = spec.buildFlags
                            , deb_legacy_version = spec.deb_legacy_version
                            , size = size
                            }
                          }
                        ]
                , DaemonLegacyHardfork =
                        \(args : { network : Network.Type })
                    ->  [ DockerImage.Step::{
                          , image = DockerImage.ReleaseSpec::{
                            , deps =
                                withDocker
                                  ( Docker.Type.DaemonLegacyHardfork
                                      { network = network }
                                  )
                            , service =
                                Docker.Type.DaemonLegacyHardfork
                                  { network = network }
                            , network = network
                            , base_image = baseImage
                            , deb_codename = spec.debVersion
                            , deb_profile = profile
                            , build_flags = spec.buildFlags
                            , deb_legacy_version = spec.deb_legacy_version
                            , arch = spec.arch
                            , size = size
                            }
                          }
                        ]
                , DaemonGeneric =
                  [ DockerImage.Step::{
                    , image = DockerImage.ReleaseSpec::{
                      , deps = deps
                      , service = Docker.Type.DaemonGeneric
                      , network = genericNetwork
                      , base_image = baseImage
                      , deb_codename = spec.debVersion
                      , deb_profile = profile
                      , build_flags = spec.buildFlags
                      , deb_legacy_version = spec.deb_legacy_version
                      , generic = True
                      , verify = True
                      , arch = spec.arch
                      , size = size
                      }
                    }
                  ]
                , DaemonProfiled =
                        \(args : { profile : Profiles.Type })
                    ->  [ DockerImage.Step::{ image = daemonProfiled } ]
                , Daemon =
                        \(args : { network : Network.Type })
                    ->  [ DockerImage.Step::{
                          , image = DockerImage.ReleaseSpec::{
                            , deps =
                                  dependsOnGeneric
                                # [ { name = selfName spec
                                    , key = DockerImage.stepKey daemonProfiled
                                    }
                                  ]
                            , service = Docker.Type.Daemon { network = network }
                            , base_cache_dir = Some ownBuildCacheDir
                            , network = network
                            , deb_codename = spec.debVersion
                            , deb_profile = profile
                            , build_flags = spec.buildFlags
                            , deb_install_mode =
                                DockerImage.DebianInstallMode.DownloadOnly
                            , arch = spec.arch
                            , size = size
                            }
                          }
                        ]
                , DelegationVerifier =
                  [ DockerImage.Step::{
                    , image = DockerImage.ReleaseSpec::{
                      , deps = deps
                      , service = Docker.Type.DelegationVerifier
                      , network = network
                      , deb_codename = spec.debVersion
                      , deb_profile = profile
                      , build_flags = spec.buildFlags
                      , deb_legacy_version = spec.deb_legacy_version
                      , arch = spec.arch
                      , if_ = spec.if_
                      , size = size
                      }
                    }
                  ]
                , Archive =
                        \(args : { network : Network.Type })
                    ->  [ DockerImage.Step::{
                          , image = DockerImage.ReleaseSpec::{
                            , deps = deps
                            , service =
                                Docker.Type.Archive { network = network }
                            , network = network
                            , base_image = baseImage
                            , deb_codename = spec.debVersion
                            , deb_profile = profile
                            , build_flags = spec.buildFlags
                            , deb_legacy_version = spec.deb_legacy_version
                            , verify = True
                            , arch = spec.arch
                            , if_ = spec.if_
                            , size = size
                            }
                          }
                        ]
                , RosettaGeneric =
                  [ DockerImage.Step::{
                    , build_first =
                      [ DockerImage.ReleaseSpec::{
                        , service =
                            Docker.Type.RosettaSlim { network = network }
                        , network = network
                        , deb_codename = spec.debVersion
                        , deb_profile = profile
                        , build_flags = spec.buildFlags
                        , deb_legacy_version = spec.deb_legacy_version
                        , verify = True
                        , arch = spec.arch
                        , size = size
                        }
                      ]
                    , image = DockerImage.ReleaseSpec::{
                      , deps = deps
                      , service = Docker.Type.RosettaGeneric
                      , network = network
                      , deb_codename = spec.debVersion
                      , deb_profile = profile
                      , build_flags = spec.buildFlags
                      , deb_legacy_version = spec.deb_legacy_version
                      , generic = True
                      , verify = True
                      , arch = spec.arch
                      , if_ = spec.if_
                      , size = size
                      }
                    }
                  ]
                , Rosetta =
                        \(args : { network : Network.Type })
                    ->  [ DockerImage.Step::{
                          , image = DockerImage.ReleaseSpec::{
                            , deps = withDocker Docker.Type.RosettaGeneric
                            , service =
                                Docker.Type.Rosetta { network = network }
                            , base_cache_dir = Some ownBuildCacheDir
                            , network = network
                            , deb_profile = profile
                            , build_flags = spec.buildFlags
                            , image_name = Some
                                ( Docker.dockerName
                                    (Docker.Type.Rosetta { network = network })
                                )
                            , deb_codename = spec.debVersion
                            , deb_install_mode =
                                DockerImage.DebianInstallMode.DownloadOnly
                            , arch = spec.arch
                            , size = size
                            }
                          }
                        ]
                , RosettaSlim =
                        \(args : { network : Network.Type })
                    ->  [] : List DockerImage.Step.Type
                , Toolchain = [] : List DockerImage.Step.Type
                , Base = [] : List DockerImage.Step.Type
                }
                entry.service

let docker_commands
    : PackagingSpec.Type -> List Command.Type
    =     \(spec : PackagingSpec.Type)
      ->  let services =
                List/concatMap
                  Artifact.Type
                  DockerService
                  expandDockerServices
                  spec.artifacts

          let flattened_docker_steps =
                List/concatMap
                  DockerService
                  DockerImage.Step.Type
                  (\(e : DockerService) -> docker_step e spec)
                  services

          let withPackagingOptions =
                    \(s : DockerImage.ReleaseSpec.Type)
                ->      s
                    //  { deb_release = DebianChannel.effective spec.channel
                        , docker_repo = DockerRepo.effective spec.docker_repo
                        , docker_publish =
                            DockerPublish.effective DockerPublish.Type.Disabled
                        , build_cache_dir = Some ownBuildCacheDir
                        }

          in  List/map
                DockerImage.Step.Type
                Command.Type
                (     \(step : DockerImage.Step.Type)
                  ->  DockerImage.generateStepOf
                        { build_first =
                            List/map
                              DockerImage.ReleaseSpec.Type
                              DockerImage.ReleaseSpec.Type
                              withPackagingOptions
                              step.build_first
                        , image = withPackagingOptions step.image
                        }
                )
                flattened_docker_steps

let pipelineBuilder
    : PackagingSpec.Type -> List Command.Type -> Pipeline.Config.Type
    =     \(spec : PackagingSpec.Type)
      ->  \(steps : List Command.Type)
      ->  Pipeline.Config::{
          , spec = JobSpec::{
            , dirtyWhen = DebianVersions.dirtyWhen spec.debVersion
            , path = "Release"
            , name = selfName spec
            , tags = spec.tags
            , scope = spec.scope
            , includeIf = spec.includeIf
            , excludeIf = spec.excludeIf
            }
          , steps = steps
          }

let onlyDebianPipeline
    -- The one job that still compiles AND packages in a single step
    -- (build_artifacts), rather than restoring the tree an app build produced.
    -- So this is the one place PackagingSpec drives a compile too; splitting it
    -- like the other codenames would make the name exact.
    : PackagingSpec.Type -> Pipeline.Config.Type
    =     \(spec : PackagingSpec.Type)
      ->  pipelineBuilder spec [ build_artifacts spec ]

let appsPipeline
    : AppsSpec.Type -> Pipeline.Config.Type
    =     \(spec : AppsSpec.Type)
      ->  Pipeline.Config::{
          , spec = JobSpec::{
            , dirtyWhen = DebianVersions.dirtyWhen spec.debVersion
            , path = "Release"
            , name =
                "${spec.prefix}${spec.nameSegment}${DebianVersions.capitalName
                                                      spec.debVersion}${BuildFlags.toSuffixUppercase
                                                                          spec.buildFlags}${Arch.nameSuffix
                                                                                              spec.arch}Apps"
            , tags = spec.tags
            , scope = spec.scope
            , includeIf = spec.includeIf
            , excludeIf = spec.excludeIf
            }
          , steps = [ build_apps spec ]
          }

let packagePipeline
    : PackagingSpec.Type -> Pipeline.Config.Type
    =     \(spec : PackagingSpec.Type)
      ->  Pipeline.Config::{
          , spec = JobSpec::{
            , dirtyWhen = DebianVersions.packageDirtyWhen
            , path = "Release"
            , name = selfName spec
            , tags = spec.tags
            , scope = spec.scope
            , includeIf = spec.includeIf
            , excludeIf = spec.excludeIf
            }
          , steps =
              let reused =
                        \(root : Text)
                    ->  [ Command.build
                            Command.Config::{
                            , commands =
                              [ Cmd.run
                                  "echo Generic packages are not built here: they come from build ${root}"
                              ]
                            , label = "Generic: reused from build ${root}"
                            , key = "generic-reused"
                            , target = Size.Small
                            , docker = None DockerCommand.Type
                            }
                        ]

              let built = [ build_debian spec ] # docker_commands spec

              in        if spec.generic

                  then  Prelude.Optional.fold
                          Text
                          genericFromAnotherBuild
                          (List Command.Type)
                          reused
                          built

                  else  built
          }

in  { onlyDebianPipeline = onlyDebianPipeline
    , appsPipeline = appsPipeline
    , packagePipeline = packagePipeline
    , PackagingSpec = PackagingSpec
    , AppsSpec = AppsSpec
    , labelSuffix = labelSuffix
    , buildArtifacts = build_artifacts
    , buildApps = build_apps
    , buildDebian = build_debian
    , buildDebianFromApps = buildDebianFromApps
    , debianTokens = debianTokens
    , ownBuildCacheDir = ownBuildCacheDir
    }

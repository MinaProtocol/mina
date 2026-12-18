-- Execute Docker artifact release script according to build scoped DOCKER_DEPLOY_ENV

let Prelude = ../External/Prelude.dhall

let B = ../External/Buildkite.dhall

let B/If = B.definitions/commandStep/properties/if/Type

let Command = ./Base.dhall

let Size = ./Size.dhall

let Profiles = ../Constants/Profiles.dhall

let Docker = ../Constants/Docker/Package.dhall

let BuildFlags = ../Constants/BuildFlags.dhall

let CacheVariant = ../Constants/CacheVariant.dhall

let Cmd = ../Lib/Cmds.dhall

let DockerLogin = ../Command/DockerLogin/Type.dhall

let DockerRepo = ../Constants/DockerRepo.dhall

let DebianVersions = ../Constants/DebianVersions.dhall

let Network = ../Constants/Network.dhall

let DockerPublish = ../Constants/Docker/Publish.dhall

let VerifyDockers = ../Command/Packages/VerifyDockers.dhall

let Arch = ../Constants/Arch.dhall

let Prefork = ../Constants/Prefork.dhall

let DebianInstallMode
    : Type
    = < NoInstall | DownloadOnly >

let ciDockerCacheMountedRoot = "/var/storagebox/docker-cache"

let ReleaseSpec =
      { Type =
          { deps : List Command.TaggedKey.Type
          , network : Network.Type
          , service : Docker.Type
          , version : Text
          , branch : Text
          , repo : Text
          , arch : Arch.Type
          , no_cache : Bool
          , deb_install_mode : DebianInstallMode
          , deb_codename : DebianVersions.DebVersion
          , deb_release : Text
          , deb_version : Text
          , deb_root_folder : Text
          , deb_legacy_version : Text
          , docker_target : Optional Text
          , base_image : Optional Text
          , deb_suffix : Optional Text
          , deb_profile : Profiles.Type
          , build_flags : BuildFlags.Type
          , step_key_suffix : Text
          , docker_publish : DockerPublish.Type
          , docker_repo : DockerRepo.Type
          , save_to_ci_cache : Bool
          , build_cache_dir : Optional Text
          , base_cache_dir : Optional Text
          , image_name : Optional Text
          , generic : Bool
          , also_build : List Docker.Type
          , verify : Bool
          , size : Size
          , if_ : Optional B/If
          }
      , default =
          { deps = [] : List Command.TaggedKey.Type
          , network = Network.Type.Devnet
          , arch = Arch.Type.Amd64
          , version = "\\\${MINA_DOCKER_TAG}"
          , service = Docker.Type.Daemon { network = Network.Type.Devnet }
          , branch = "\\\${BUILDKITE_BRANCH}"
          , repo = "\\\${BUILDKITE_REPO}"
          , deb_install_mode = DebianInstallMode.DownloadOnly
          , deb_root_folder = "\\\${BUILDKITE_BUILD_ID}"
          , deb_codename = DebianVersions.DebVersion.Bookworm
          , deb_release = "unstable"
          , deb_version = "\\\${MINA_DEB_VERSION}"
          , deb_legacy_version = Prefork.version
          , docker_target = None Text
          , base_image = None Text
          , deb_profile = Profiles.Type.Devnet
          , build_flags = BuildFlags.Type.None
          , docker_publish = DockerPublish.Type.Essential
          , no_cache = False
          , save_to_ci_cache = False
          , build_cache_dir = None Text
          , base_cache_dir = None Text
          , docker_repo = DockerRepo.Type.InternalEurope
          , step_key_suffix = "-docker-image"
          , verify = False
          , deb_suffix = None Text
          , image_name = None Text
          , if_ = None B/If
          , generic = False
          , also_build = [] : List Docker.Type
          }
      }

let stepKey =
          \(spec : ReleaseSpec.Type)
      ->  let segment =
                      if Docker.isProfiled spec.service

                then  Profiles.lowerName spec.deb_profile

                else  Network.lowerName spec.network

          in  "${Docker.lowerName
                   spec.service}-${segment}${spec.step_key_suffix}"

let stepLabel =
          \(spec : ReleaseSpec.Type)
      ->  "Docker: ${Docker.capitalName
                       spec.service} ${Network.capitalName
                                         spec.network} ${DebianVersions.capitalName
                                                           spec.deb_codename} ${Profiles.toSuffixUppercase
                                                                                  spec.deb_profile} ${BuildFlags.toSuffixUppercase
                                                                                                        spec.build_flags} ${Arch.capitalName
                                                                                                                              spec.arch}"

let generateStep =
          \(spec : ReleaseSpec.Type)
      ->  let exportMinaDebCmd =
                "export MINA_DEB_CODENAME=${DebianVersions.lowerName
                                              spec.deb_codename}"

          let exportBranchNameCmd = "export BRANCH_NAME=${spec.branch}"

          let maybeCacheOption = if spec.no_cache then "--no-cache" else ""

          let debVariant = CacheVariant.segment spec.build_flags spec.arch

          let maybeFetchLocalDebs =
                merge
                  { DownloadOnly =
                      " && ROOT=${spec.deb_root_folder} DEB_VARIANT=${debVariant} LOCAL_DEB_FOLDER=\"dockerfiles\" ./buildkite/scripts/debian/read_all_from_cache.sh "
                  , NoInstall =
                      " && echo Skipping local debian package download "
                  }
                  spec.deb_install_mode

          let debSuffix =
                merge
                  { None = if spec.generic then " --deb-suffix generic" else ""
                  , Some = \(s : Text) -> " --deb-suffix " ++ s
                  }
                  spec.deb_suffix

          let imageNameArg =
                merge
                  { None = ""
                  , Some = \(name : Text) -> " --image-name " ++ name
                  }
                  spec.image_name

          let archCustomSuffix =
                merge
                  { Arm64 = " --custom-suffix arm64 ", Amd64 = "" }
                  spec.arch

          let customSuffixFor =
              -- Only Daemon/Rosetta ("*-config" images) need an arch marker
              -- baked into the custom suffix build-arg on top of --platform;
              -- --platform alone already derives -arm64 for everyone else
              -- (scripts/docker/helper.sh get_platform_suffix).
                    \(service : Docker.Type)
                ->  merge
                      { Base = ""
                      , DaemonGeneric = ""
                      , DaemonProfiled =
                          \(args : { profile : Profiles.Type }) -> ""
                      , Daemon =
                              \(args : { network : Network.Type })
                          ->  archCustomSuffix
                      , DaemonLegacyHardfork =
                          \(args : { network : Network.Type }) -> ""
                      , DaemonAutoHardfork =
                          \(args : { network : Network.Type }) -> ""
                      , Archive = \(args : { network : Network.Type }) -> ""
                      , RosettaGeneric = ""
                      , RosettaSlim = \(args : { network : Network.Type }) -> ""
                      , Rosetta =
                              \(args : { network : Network.Type })
                          ->  archCustomSuffix
                      , DelegationVerifier = ""
                      , Toolchain = ""
                      }
                      service

          let imageRefFile = "docker-image-id"

          let ownedRefsFile =
              -- The images this job built or loaded. The EXIT trap removes
              -- them from the agent after the verify, and also when the job
              -- fails; disk-cleanup.sh keeps every tagged image.
                "docker-owned-refs"

          let removeOwnedImages =
                    "trap './buildkite/scripts/docker/remove-owned-images.sh ${ownedRefsFile}' EXIT"
                ++  " && "

          let verifies =
              -- The check runs on the image this step built, never a pulled
              -- one, so it does not depend on the image being pushed.
                spec.verify

          let maybeVerifyFor =
                    \(service : Docker.Type)
                ->  \(refFile : Text)
                ->        if verifies

                    then      " && "
                          ++  VerifyDockers.verify
                                VerifyDockers.Spec::{
                                , service = service
                                , arch = spec.arch
                                , imageRefFile = refFile
                                }

                    else  ""

          let pruneDockerImages =
              -- Single source of truth for the prune (see disk-cleanup.sh).
              -- THRESHOLD=0 forces it before every build (builds are the heavy
              -- disk consumers); the script is concurrency-safe (dangling-only,
              -- keeps tagged images for co-located jobs) and honours
              -- SKIP_DOCKER_PRUNE itself.
                "DISK_PRUNE_THRESHOLD=0 ./buildkite/scripts/docker/disk-cleanup.sh"

          let loadOnlyArgFor =
                    \(service : Docker.Type)
                ->        if DockerPublish.shouldPublish
                               spec.docker_publish
                               service

                    then  ""

                    else  " --load-only "

          let maybeSaveToCacheArg =
                      if spec.save_to_ci_cache

                then  " --save-to-ci-cache ${ciDockerCacheMountedRoot} "

                else  ""

          let dockerTargetArg =
                merge
                  { Some = \(t : Text) -> " --docker-target ${t}", None = "" }
                  spec.docker_target

          let baseImageArg =
                merge
                  { Some = \(i : Text) -> " --base-image ${i}", None = "" }
                  spec.base_image

          let maybeLoadBaseImage =
              -- Preload the published mina-base image from the storagebox cache
              -- so the staged build can start FROM it instead of re-running the
              -- base-deps stage. Non-fatal on purpose: a miss (nothing published
              -- for this pin yet, or a janitored cache) must not fail the build,
              -- it just falls back to inlining the fragment in build.sh.
                merge
                  { Some =
                          \(i : Text)
                      ->      "( ./buildkite/scripts/docker/load_from_cache.sh ${i}"
                          ++  " || echo mina-base-not-in-ci-cache-inlining-base-deps-stage )"
                          ++  " && "
                  , None = ""
                  }
                  spec.base_image

          let Image =
              -- What differs between the images one step builds. The step's
              -- version, network, codename, profile, flags, registry, platform
              -- and build cache apply to all of them.
                { service : Docker.Type
                , target : Text
                , base : Text
                , suffix : Text
                , name : Text
                , baseCache : Text
                , refFile : Text
                }

          let buildDockerCmdFor =
                    \(image : Image)
                ->      "./scripts/docker/build.sh"
                    ++  " --service ${Docker.serviceName image.service}"
                    ++  " --network ${Network.debianSuffix spec.network}"
                    ++  " --version ${spec.version}"
                    ++  " --branch ${spec.branch}"
                    ++  " ${maybeCacheOption} "
                    ++  " --deb-codename ${DebianVersions.lowerName
                                             spec.deb_codename}"
                    ++  " --deb-release ${spec.deb_release}"
                    ++  " --deb-version ${spec.deb_version}"
                    ++  " --deb-profile ${Profiles.lowerName spec.deb_profile}"
                    ++  " --deb-build-flags ${BuildFlags.lowerName
                                                spec.build_flags}"
                    ++  " --deb-legacy-version ${spec.deb_legacy_version}"
                    ++  image.target
                    ++  image.base
                    ++  image.suffix
                    ++  " --repo ${spec.repo}"
                    ++  " --platform ${Arch.platform spec.arch}"
                    ++  " --docker-registry ${DockerRepo.show spec.docker_repo}"
                    ++  (       if     DockerRepo.hashTag spec.docker_repo
                                   ||  Docker.pinnedByHashTag image.service

                          then  ""

                          else  " --no-hash-tag"
                        )
                    ++  loadOnlyArgFor image.service
                    ++  customSuffixFor image.service
                    ++  image.name
                    ++  maybeSaveToCacheArg
                    ++  (       if verifies

                          then  " --image-ref-file ${image.refFile}"

                          else  ""
                        )
                    ++  merge
                          { Some = \(dir : Text) -> " --build-cache-dir ${dir}"
                          , None = ""
                          }
                          spec.build_cache_dir
                    ++  image.baseCache
                    ++  " --owned-refs-file ${ownedRefsFile}"

          let mainImage =
                { service = spec.service
                , target = dockerTargetArg
                , base = baseImageArg
                , suffix = debSuffix
                , name = imageNameArg
                , baseCache =
                    merge
                      { Some = \(dir : Text) -> " --base-cache-dir ${dir}"
                      , None = ""
                      }
                      spec.base_cache_dir
                , refFile = imageRefFile
                }

          let alsoBuildCmds =
              -- also_build: more images built in this step, before the main
              -- one, with the step's common options and none of the main
              -- image's own (target, base image, deb suffix, image name, base
              -- cache). A layered main image reuses their layers from the
              -- build cache of this agent.
                Prelude.Text.concatMap
                  Docker.Type
                  (     \(service : Docker.Type)
                    ->  let refFile =
                              "${imageRefFile}-${Docker.lowerName service}"

                        in      buildDockerCmdFor
                                  { service = service
                                  , target = ""
                                  , base = ""
                                  , suffix = ""
                                  , name = ""
                                  , baseCache = ""
                                  , refFile = refFile
                                  }
                            ++  maybeVerifyFor service refFile
                            ++  " && "
                  )
                  spec.also_build

          let commands =
                [ Cmd.run
                    (     removeOwnedImages
                      ++  exportMinaDebCmd
                      ++  " && "
                      ++  exportBranchNameCmd
                      ++  " && "
                      ++  pruneDockerImages
                      ++  maybeFetchLocalDebs
                      ++  " && source ./buildkite/scripts/export-git-env-vars.sh "
                      ++  " && "
                      ++  maybeLoadBaseImage
                      ++  alsoBuildCmds
                      ++  buildDockerCmdFor mainImage
                      ++  maybeVerifyFor spec.service imageRefFile
                    )
                ]

          let target =
                merge { Arm64 = Size.XLarge, Amd64 = Size.XLarge } spec.arch

          in  Command.build
                Command.Config::{
                , commands = commands
                , label = "${stepLabel spec}"
                , key = "${stepKey spec}"
                , target = target
                , docker_login = Some DockerLogin::{=}
                , depends_on = spec.deps
                , if_ = spec.if_
                }

in  { generateStep = generateStep
    , DebianInstallMode = DebianInstallMode
    , ReleaseSpec = ReleaseSpec
    , stepKey = stepKey
    , stepLabel = stepLabel
    }

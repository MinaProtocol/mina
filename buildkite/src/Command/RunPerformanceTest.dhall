{-|
## RunPerformanceTest Module

A reusable Buildkite command for performance/benchmark jobs that keep their
results as build artifacts.

The benchmark itself is expressed as `runCommands` — arbitrary command(s) that
produce one or more `*.perf` files (InfluxDB line protocol) under `/workdir`.
After them it runs `buildkite/scripts/bench/memory-gate.sh verdict`, which exits
with `MemoryGate.exitStatus` if a benchmark recorded a failed memory gate, which
fails the job.

`runCommands` is intentionally open: a job can run its benchmark however it needs
(plain toolchain, `RunWithPostgres`, a Docker container, several steps, …).
Everything else (label, key, size, artifacts, dependencies, docker, soft-fail) is
a `Spec` field with a sensible default.

### Example

    RunPerformanceTest.command
      RunPerformanceTest.Spec::{
      , key = "my-bench"
      , label = "My benchmark"
      , runCommands =
        [ RunWithPostgres.runInDockerWithPostgresConn env init image "./my-bench.sh" ]
      }
-}

let Command = ./Base.dhall

let Cmd = ../Lib/Cmds.dhall

let Docker = ./Docker/Type.dhall

let Size = ./Size.dhall

let SelectFiles = ../Lib/SelectFiles.dhall

let B = ../External/Buildkite.dhall

let B/SoftFail = B.definitions/commandStep/properties/soft_fail/Type

let Spec =
      { Type =
          { key : Text
          , label : Text
          , runCommands : List Cmd.Type
          , size : Size
          , artifactPaths : List SelectFiles.Type
          , dependsOn : List Command.TaggedKey.Type
          , docker : Optional Docker.Type
          , softFail : Optional B/SoftFail
          }
      , default =
          { size = Size.Large
          , artifactPaths = [ SelectFiles.contains "*.perf" ]
          , dependsOn = [] : List Command.TaggedKey.Type
          , docker = None Docker.Type
          , softFail = None B/SoftFail
          }
      }

let command
    : Spec.Type -> Command.Type
    =     \(spec : Spec.Type)
      ->  Command.build
            Command.Config::{
            , commands =
                  spec.runCommands
                # [ Cmd.run "./buildkite/scripts/bench/memory-gate.sh verdict" ]
            , label = spec.label
            , key = spec.key
            , target = spec.size
            , docker = spec.docker
            , soft_fail = spec.softFail
            , artifact_paths = spec.artifactPaths
            , depends_on = spec.dependsOn
            }

in  { Spec = Spec, command = command }

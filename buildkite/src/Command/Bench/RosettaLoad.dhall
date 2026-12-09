-- Memory regression check of the Rosetta load run. The connectivity test of
-- the network writes rosetta-memory.json (generic-json format) to the cache;
-- this job compares it with the earlier runs of the mainline branches.

let BenchBase = ../../Command/Bench/Base.dhall

let SelectFiles = ../../Lib/SelectFiles.dhall

let Pipeline = ../../Pipeline/Dsl.dhall

let PipelineScope = ../../Pipeline/Scope.dhall

let Network = ../../Constants/Network.dhall

let Cmd = ../../Lib/Cmds.dhall

let makeRosettaLoadBench =
          \(name : Text)
      ->  \(network : Network.Type)
      ->  \(scope : List PipelineScope.Type)
      ->  let net = Network.lowerName network

          let connectKey = "rosetta-${net}-connectivity-test"

          in  Pipeline.build
                ( BenchBase.pipeline
                    BenchBase.Spec::{
                    , additionalDirtyWhen =
                      [ SelectFiles.strictlyStart
                          (SelectFiles.contains "src/lib/rosetta_load")
                      , SelectFiles.exactly
                          "buildkite/src/Command/Bench/RosettaLoad"
                          "dhall"
                      , SelectFiles.exactly
                          "buildkite/src/Command/Rosetta/Connectivity"
                          "dhall"
                      ]
                    , path = "Bench"
                    , name = name
                    , label = "Rosetta ${net} load memory"
                    , key = "rosetta-${net}-load-perf"
                    , bench = "rosetta-load"
                    , dependsOn =
                      [ { name = "Rosetta${Network.capitalName network}Connect"
                        , key = connectKey
                        }
                      ]
                    , preCommands =
                      [ Cmd.run
                          "buildkite-cache-manager read ${connectKey}/rosetta-memory.json ."
                      ]
                    , yellowThreshold = 0.15
                    , redThreshold = 0.3
                    , scope = scope
                    }
                )

in  { makeRosettaLoadBench = makeRosettaLoadBench }

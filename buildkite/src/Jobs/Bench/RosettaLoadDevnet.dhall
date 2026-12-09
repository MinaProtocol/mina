let RosettaLoadBench = ../../Command/Bench/RosettaLoad.dhall

let PipelineScope = ../../Pipeline/Scope.dhall

let Network = ../../Constants/Network.dhall

in  RosettaLoadBench.makeRosettaLoadBench
      "RosettaLoadDevnet"
      Network.Type.Devnet
      PipelineScope.AllButPullRequest

let SimpleUnitTestJob = ../../Lib/SimpleUnitTestJob.dhall

let PipelineTag = ../../Pipeline/Tag.dhall

let Size = ../../Command/Size.dhall

in  SimpleUnitTestJob.build
      { name = "ReplayerUnitTest"
      , keyPrefix = "replayer"
      , label = "Replayer unit tests"
      , testProfile = "dev"
      , testPath = "src/app/replayer"
      , tags =
        [ PipelineTag.Type.Fast
        , PipelineTag.Type.Test
        , PipelineTag.Type.Stable
        ]
      , cmdTarget = Size.Small
      , submodules = True
      }

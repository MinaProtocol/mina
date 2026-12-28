Stop shipping the Rosetta test executables in mina-rosetta-generic

`mina-rosetta-indexer-test` and `mina-rosetta-search-test` are no longer part of the `mina-rosetta-generic` package, or of the Rosetta Docker images built from it. They are test-only, and took about 300 MB of the package's 748 MB installed size. The Rosetta integration tests that run them now take them straight from the build, so no package ships them.

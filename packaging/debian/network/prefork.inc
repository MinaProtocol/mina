; Included by the directory of each network. The directory sets DEB_NETWORK
; (devnet or mainnet) in its (env) stanza.
;
; The daemon binaries in /usr/lib/mina/berkeley, the directory of the runtime
; that runs before the hard fork. mina-<network>-postfork-mesa has the
; dispatcher that starts them.
;
; libp2p_helper is a Go binary that dune does not build: `make libp2p_helper`
; puts it in src/app/libp2p_helper/result/bin before the packages are built.

(rule
 (enabled_if
  (= %{context_name} deb))
 (alias debs)
 (targets
  mina-%{env:DEB_NETWORK=}-prefork-mesa_%{env:MINA_DEB_VERSION=0.0.0-experimental}_%{architecture}.deb)
 (deps
  (:mkdeb ../mkdeb.sh)
  (:defaults ../defaults.json)
  (:mina %{workspace_root}/src/app/cli/src/mina.exe)
  (:runtime_genesis_ledger
   %{workspace_root}/src/app/runtime_genesis_ledger/runtime_genesis_ledger.exe)
  (:generate_keypair
   %{workspace_root}/src/app/generate_keypair/generate_keypair.exe)
  (:validate_keypair
   %{workspace_root}/src/app/validate_keypair/validate_keypair.exe)
  (:run_snark_worker
   %{workspace_root}/src/lib/snark_worker/standalone/run_snark_worker.exe)
  (:rocksdb_scanner
   %{workspace_root}/src/app/rocksdb-scanner/rocksdb_scanner.exe)
  (:mina_healthcheck
   %{workspace_root}/src/app/mina_healthcheck/mina_healthcheck.exe)
  (:mina_graphql_client
   %{workspace_root}/src/app/mina_graphql_client/mina_graphql_client_app.exe)
  (:libp2p_helper
   %{workspace_root}/src/app/libp2p_helper/result/bin/libp2p_helper)
  /etc/os-release
  (env_var MINA_COMMIT_SHA1)
  (env_var BUILDKITE_BUILD_URL))
 (action
  (run
   %{mkdeb}
   --output
   %{targets}
   --deb-toolkit
   %{bin:deb-toolkit}
   --defaults
   %{defaults}
   --package
   mina-%{env:DEB_NETWORK=}-prefork-mesa
   --version
   %{env:MINA_DEB_VERSION=0.0.0-experimental}
   --architecture
   %{architecture}
   --description
   "Mina Protocol Client and Daemon for prefork under network %{env:DEB_NETWORK=}"
   --depends
   "tzdata, mina-logproc, curl"
   --suggests
   "jq, wget"
   --githash
   %{env:MINA_COMMIT_SHA1=}
   --buildurl
   %{env:BUILDKITE_BUILD_URL=}
   %{mina}:/usr/lib/mina/berkeley/mina
   %{runtime_genesis_ledger}:/usr/lib/mina/berkeley/mina-create-genesis
   %{generate_keypair}:/usr/lib/mina/berkeley/mina-generate-keypair
   %{validate_keypair}:/usr/lib/mina/berkeley/mina-validate-keypair
   %{run_snark_worker}:/usr/lib/mina/berkeley/mina-standalone-snark-worker
   %{rocksdb_scanner}:/usr/lib/mina/berkeley/mina-rocksdb-scanner
   %{mina_healthcheck}:/usr/lib/mina/berkeley/mina-healthcheck
   %{mina_graphql_client}:/usr/lib/mina/berkeley/mina-graphql-client
   %{libp2p_helper}:/usr/lib/mina/berkeley/coda-libp2p_helper)))

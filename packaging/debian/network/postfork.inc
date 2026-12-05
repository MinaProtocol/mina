; Included by the directory of each network. The directory sets DEB_NETWORK
; (devnet or mainnet) in its (env) stanza.
;
; The daemon binaries in /usr/lib/mina/mesa, the directory of the runtime that
; runs after the hard fork, and the dispatcher. The programs in /usr/local/bin
; are links to the dispatcher, which starts the program of the same name in
; the runtime that /etc/default/mina-dispatch and the fork state select.
;
; The package has the files of mina-generic in /usr/local/bin, so the two
; cannot be installed together.
;
; PREFORK_GITHASH_CONFIG is the 8-character commit hash of the prefork daemon.
; That daemon reads config_<hash>.json. When the variable is set, and is not
; GITHASH_CONFIG (the hash mina-<network>-config has a config for), the
; package has the genesis config of the network under that name.
;
; libp2p_helper is a Go binary that dune does not build: `make libp2p_helper`
; puts it in src/app/libp2p_helper/result/bin before the packages are built.

(rule
 (enabled_if
  (= %{context_name} deb))
 (targets mina-dispatch.default)
 (action
  (write-file
   %{targets}
   "MINA_NETWORK=mesa\nMINA_PROFILE=%{env:DEB_NETWORK=}\nRUNTIMES_BASE_PATH=\"/usr/lib/mina\"\nMINA_LIBP2P_ENVVAR_NAME=\"MINA_LIBP2P_HELPER_PATH\"\n")))

(rule
 (enabled_if
  (= %{context_name} deb))
 (targets prefork-config.args)
 (deps
  (env_var PREFORK_GITHASH_CONFIG)
  (env_var GITHASH_CONFIG))
 (action
  (with-stdout-to
   %{targets}
   (system
    "if [ -n \"${PREFORK_GITHASH_CONFIG:-}\" ] && [ \"$PREFORK_GITHASH_CONFIG\" != \"${GITHASH_CONFIG:-}\" ]; then echo \"%{workspace_root}/genesis_ledgers/%{env:DEB_NETWORK=}.json:/var/lib/coda/config_${PREFORK_GITHASH_CONFIG}.json\"; fi"))))

(rule
 (enabled_if
  (= %{context_name} deb))
 (alias debs)
 (targets
  mina-%{env:DEB_NETWORK=}-postfork-mesa_%{env:MINA_DEB_VERSION=0.0.0-experimental}_%{architecture}.deb)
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
  (:create_runtime_config
   %{workspace_root}/scripts/hardfork/create_runtime_config.sh)
  (:verify_packaged_fork_config
   %{workspace_root}/scripts/hardfork/mina-verify-packaged-fork-config)
  (:dispatcher %{workspace_root}/scripts/hardfork/dispatcher.sh)
  (:dispatch_default mina-dispatch.default)
  (:genesis %{workspace_root}/genesis_ledgers/%{env:DEB_NETWORK=}.json)
  prefork-config.args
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
   mina-%{env:DEB_NETWORK=}-postfork-mesa
   --version
   %{env:MINA_DEB_VERSION=0.0.0-experimental}
   --architecture
   %{architecture}
   --description
   "Mina Protocol Client and Daemon"
   --depends
   "tzdata, mina-logproc, curl, mina-%{env:DEB_NETWORK=}-profile (=@VERSION@)"
   --suggests
   "jq, wget"
   --replaces
   mina-generic
   --breaks
   mina-generic
   --githash
   %{env:MINA_COMMIT_SHA1=}
   --buildurl
   %{env:BUILDKITE_BUILD_URL=}
   %{mina}:/usr/lib/mina/mesa/mina
   %{runtime_genesis_ledger}:/usr/lib/mina/mesa/mina-create-genesis
   %{generate_keypair}:/usr/lib/mina/mesa/mina-generate-keypair
   %{validate_keypair}:/usr/lib/mina/mesa/mina-validate-keypair
   %{run_snark_worker}:/usr/lib/mina/mesa/mina-standalone-snark-worker
   %{rocksdb_scanner}:/usr/lib/mina/mesa/mina-rocksdb-scanner
   %{mina_healthcheck}:/usr/lib/mina/mesa/mina-healthcheck
   %{mina_graphql_client}:/usr/lib/mina/mesa/mina-graphql-client
   %{libp2p_helper}:/usr/lib/mina/mesa/coda-libp2p_helper
   %{dispatcher}:/usr/local/bin/mina-dispatch
   %{dispatch_default}:/etc/default/mina-dispatch
   %{create_runtime_config}:/usr/local/bin/mina-hf-create-runtime-config
   %{verify_packaged_fork_config}:/usr/local/bin/mina-verify-packaged-fork-config
   --symlink
   /usr/local/bin/coda-libp2p_helper:mina-dispatch
   --symlink
   /usr/local/bin/mina-create-genesis:mina-dispatch
   --symlink
   /usr/local/bin/mina-generate-keypair:mina-dispatch
   --symlink
   /usr/local/bin/mina-validate-keypair:mina-dispatch
   --symlink
   /usr/local/bin/mina-standalone-snark-worker:mina-dispatch
   --symlink
   /usr/local/bin/mina-rocksdb-scanner:mina-dispatch
   --symlink
   /usr/local/bin/mina:mina-dispatch
   --dir
   /usr/lib/mina/berkeley
   --symlink
   /usr/local/bin/mina-create-legacy-genesis:../../lib/mina/berkeley/mina-create-genesis
   %{read-lines:prefork-config.args})))

; The package as describe-deb.sh prints it, and the comparison of that with
; the file `expected` of the directory. The config of the prefork daemon is
; not in the output, because the environment decides if the package has it.

(rule
 (enabled_if
  (= %{context_name} deb))
 (targets listing)
 (deps
  (:describe ../describe-deb.sh)
  (:deb
   (glob_files *.deb)))
 (action
  (with-stdout-to
   %{targets}
   (run
    %{describe}
    --omit
    /var/lib/coda/config_%{env:PREFORK_GITHASH_CONFIG=}.json
    %{deb}))))

(rule
 (enabled_if
  (= %{context_name} deb))
 (alias deb-check)
 (action
  (diff expected listing)))

; Included by the directory of each network. The directory sets DEB_NETWORK
; (devnet or mainnet) in its (env) stanza.

(rule
 (enabled_if
  (= %{context_name} deb))
 (alias debs)
 (targets
  mina-create-%{env:DEB_NETWORK=}-prefork-genesis-ledger_%{env:MINA_DEB_VERSION=0.0.0-experimental}_%{architecture}.deb)
 (deps
  (:mkdeb ../mkdeb.sh)
  (:defaults ../defaults.json)
  (:runtime_genesis_ledger
   %{workspace_root}/src/app/runtime_genesis_ledger/runtime_genesis_ledger.exe)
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
   mina-create-%{env:DEB_NETWORK=}-prefork-genesis-ledger
   --version
   %{env:MINA_DEB_VERSION=0.0.0-experimental}
   --architecture
   %{architecture}
   --description
   "Utility to verify post hardfork ledger for Mina"
   --depends
   "tzdata, mina-logproc, curl"
   --githash
   %{env:MINA_COMMIT_SHA1=}
   --buildurl
   %{env:BUILDKITE_BUILD_URL=}
   %{runtime_genesis_ledger}:/usr/local/bin/mina-create-prefork-genesis)))

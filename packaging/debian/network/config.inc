; Included by the directory of each network. The directory sets DEB_NETWORK
; (devnet or mainnet) and DEB_SEED_LIST (the path of the seed list in
; storage.googleapis.com) in its (env) stanza.
;
; The package has no binaries, so it is the same in every build variant, and
; the deb context builds it.

(rule
 (enabled_if
  (= %{context_name} deb))
 (targets mina.service)
 (deps
  (:service %{workspace_root}/scripts/mina.service))
 (action
  (with-stdout-to
   %{targets}
   (run
    sed
    "s%PEERS_LIST_URL_PLACEHOLDER%https://storage.googleapis.com/%{env:DEB_SEED_LIST=}%"
    %{service}))))

(rule
 (enabled_if
  (= %{context_name} deb))
 (alias debs)
 (targets
  mina-%{env:DEB_NETWORK=}-config_%{env:MINA_DEB_VERSION=0.0.0-experimental}_all.deb)
 (deps
  (:mkdeb ../mkdeb.sh)
  (:defaults ../defaults.json)
  (:config %{workspace_root}/genesis_ledgers/%{env:DEB_NETWORK=}.json)
  (:service mina.service)
  (:tarballs ../ledger-tarballs.sh)
  (:require_env ../require-env.sh)
  (env_var LEDGER_TARBALLS_DIR)
  /etc/os-release
  (env_var MINA_COMMIT_SHA1)
  (env_var BUILDKITE_BUILD_URL))
 (action
  (progn
   (run %{require_env} GITHASH_CONFIG)
   (run
    %{tarballs}
    %{config}
    %{mkdeb}
    --output
    %{targets}
    --deb-toolkit
    %{bin:deb-toolkit}
    --defaults
    %{defaults}
    --package
    mina-%{env:DEB_NETWORK=}-config
    --version
    %{env:MINA_DEB_VERSION=0.0.0-experimental}
    --architecture
    all
    --description
    "Mina Protocol Config for daemons running under %{env:DEB_NETWORK=}"
    --replaces
    "mina-%{env:DEB_NETWORK=} (<< @VERSION@)"
    --breaks
    "mina-%{env:DEB_NETWORK=} (<< @VERSION@)"
    --githash
    %{env:MINA_COMMIT_SHA1=}
    --buildurl
    %{env:BUILDKITE_BUILD_URL=}
    %{config}:/var/lib/coda/config_%{env:GITHASH_CONFIG=}.json
    %{config}:/var/lib/coda/%{env:DEB_NETWORK=}.json
    %{service}:/usr/lib/systemd/user/mina.service
    --into
    /var/lib/coda))))

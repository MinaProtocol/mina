; Included by the directory of each network. The directory sets DEB_NETWORK
; (devnet or mainnet) and DEB_SEED_LIST (the path of the seed list in
; storage.googleapis.com) in its (env) stanza.
;
; The config package of a hard fork. It has the same name as the package of
; ../mina-<network>-config, and it takes the place of that package:
;
;   - RUNTIME_CONFIG_JSON is the runtime config of the fork. The package has
;     it as config_<GITHASH_CONFIG>.json and as <network>.json.
;   - LEDGER_TARBALLS is the list of the ledger tarballs of the fork, with a
;     space between them.
;   - genesis_ledgers/<network>.json is in the package as <network>.old.json.
;
; RUNTIME_CONFIG_JSON and each path of LEDGER_TARBALLS must be absolute. Dune
; does not know these files, so the rule runs in every build.
;
; The rule is in the alias hardfork-debs, and not in debs, because a build
; without the fork data cannot make the package.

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
 (targets ledger-tarballs.args)
 (deps
  (env_var LEDGER_TARBALLS))
 (action
  (with-stdout-to
   %{targets}
   (system "for tarball in ${LEDGER_TARBALLS:-}; do echo \"$tarball\"; done"))))

(rule
 (enabled_if
  (= %{context_name} deb))
 (alias hardfork-debs)
 (targets
  mina-%{env:DEB_NETWORK=}-config_%{env:MINA_DEB_VERSION=0.0.0-experimental}_all.deb)
 (deps
  (:mkdeb ../mkdeb.sh)
  (:defaults ../defaults.json)
  (:genesis %{workspace_root}/genesis_ledgers/%{env:DEB_NETWORK=}.json)
  (:service mina.service)
  (:tarballs ledger-tarballs.args)
  (:require_env ../require-env.sh)
  (env_var RUNTIME_CONFIG_JSON)
  (universe)
  /etc/os-release
  (env_var MINA_COMMIT_SHA1)
  (env_var BUILDKITE_BUILD_URL))
 (action
  (progn
   (run %{require_env} GITHASH_CONFIG RUNTIME_CONFIG_JSON LEDGER_TARBALLS)
   (run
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
    "Mina Protocol hardfork config for the %{env:DEB_NETWORK=} Network"
    --replaces
    "mina-%{env:DEB_NETWORK=} (<< @VERSION@)"
    --breaks
    "mina-%{env:DEB_NETWORK=} (<< @VERSION@)"
    --githash
    %{env:MINA_COMMIT_SHA1=}
    --buildurl
    %{env:BUILDKITE_BUILD_URL=}
    %{env:RUNTIME_CONFIG_JSON=}:/var/lib/coda/config_%{env:GITHASH_CONFIG=}.json
    %{env:RUNTIME_CONFIG_JSON=}:/var/lib/coda/%{env:DEB_NETWORK=}.json
    %{genesis}:/var/lib/coda/%{env:DEB_NETWORK=}.old.json
    %{service}:/usr/lib/systemd/user/mina.service
    --into
    /var/lib/coda
    %{read-lines:ledger-tarballs.args}))))

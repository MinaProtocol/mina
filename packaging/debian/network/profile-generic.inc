; Included by the directory of each network. The directory sets DEB_NETWORK
; (devnet or mainnet) in its (env) stanza.
;
; A metapackage that installs the daemon binaries (mina-generic) and the
; profile of the network.

(rule
 (enabled_if
  (= %{context_name} deb))
 (alias debs)
 (targets
  mina-%{env:DEB_NETWORK=}-generic_%{env:MINA_DEB_VERSION=0.0.0-experimental}_%{architecture}.deb)
 (deps
  (:mkdeb ../mkdeb.sh)
  (:defaults ../defaults.json)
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
   mina-%{env:DEB_NETWORK=}-generic
   --version
   %{env:MINA_DEB_VERSION=0.0.0-experimental}
   --architecture
   %{architecture}
   --description
   "Mina Protocol metapackage for %{env:DEB_NETWORK=} (installs generic and profile packages)"
   --depends
   "mina-generic (=@VERSION@), mina-%{env:DEB_NETWORK=}-profile (=@VERSION@)"
   --replaces
   "mina-%{env:DEB_NETWORK=} (<< @VERSION@)"
   --breaks
   "mina-%{env:DEB_NETWORK=} (<< @VERSION@)"
   --githash
   %{env:MINA_COMMIT_SHA1=}
   --buildurl
   %{env:BUILDKITE_BUILD_URL=})))

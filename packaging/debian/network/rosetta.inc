; Included by the directory of each network. The directory sets DEB_NETWORK
; (devnet or mainnet) in its (env) stanza.
;
; A metapackage that installs the Rosetta binaries of this build variant and
; the profile of the network.

(rule
 (enabled_if
  (or
   (= %{context_name} deb)
   (= %{context_name} deb-instrumented)))
 (alias debs)
 (targets
  mina-rosetta-%{env:DEB_NETWORK=}%{env:DEB_SUFFIX=}_%{env:MINA_DEB_VERSION=0.0.0-experimental}_%{architecture}.deb)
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
   mina-rosetta-%{env:DEB_NETWORK=}%{env:DEB_SUFFIX=}
   --version
   %{env:MINA_DEB_VERSION=0.0.0-experimental}
   --architecture
   %{architecture}
   --description
   "Mina Protocol Rosetta Client for %{env:DEB_NETWORK=}"
   --depends
   "mina-rosetta-generic%{env:DEB_SUFFIX=} (=@VERSION@), mina-%{env:DEB_NETWORK=}-profile (=@VERSION@)"
   --githash
   %{env:MINA_COMMIT_SHA1=}
   --buildurl
   %{env:BUILDKITE_BUILD_URL=})))

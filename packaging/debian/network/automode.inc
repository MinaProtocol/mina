; Included by the directory of each network. The directory sets DEB_NETWORK
; (devnet or mainnet) in its (env) stanza.
;
; A metapackage that installs the two runtimes of a hard fork with automatic
; switch (automode), and the config of the network. It takes the place of the
; daemon packages that have the same programs.
;
; PREFORK_LEGACY_VERSION is the version of the prefork package to install.
; When it is not set, that is the version of this build.

(rule
 (enabled_if
  (= %{context_name} deb))
 (targets prefork-version)
 (deps
  (env_var PREFORK_LEGACY_VERSION)
  (env_var MINA_DEB_VERSION))
 (action
  (with-stdout-to
   %{targets}
   (system
    "printf '%s' \"${PREFORK_LEGACY_VERSION:-${MINA_DEB_VERSION:-0.0.0-experimental}}\""))))

(rule
 (enabled_if
  (= %{context_name} deb))
 (alias debs)
 (targets
  mina-%{env:DEB_NETWORK=}-automode_%{env:MINA_DEB_VERSION=0.0.0-experimental}_%{architecture}.deb)
 (deps
  (:mkdeb ../mkdeb.sh)
  (:defaults ../defaults.json)
  prefork-version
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
   mina-%{env:DEB_NETWORK=}-automode
   --version
   %{env:MINA_DEB_VERSION=0.0.0-experimental}
   --architecture
   %{architecture}
   --description
   "Transitional metapackage for Mina %{env:DEB_NETWORK=} automode (installs both prefork and postfork runtimes)"
   --depends
   "mina-%{env:DEB_NETWORK=}-postfork-mesa (=@VERSION@), mina-%{env:DEB_NETWORK=}-prefork-mesa (=%{read:prefork-version}), mina-%{env:DEB_NETWORK=}-config (=@VERSION@)"
   --replaces
   "mina-%{env:DEB_NETWORK=}, mina-generic"
   --breaks
   "mina-%{env:DEB_NETWORK=}, mina-generic"
   --provides
   mina-%{env:DEB_NETWORK=}
   --conflicts
   "mina-%{env:DEB_NETWORK=}, mina-generic"
   --githash
   %{env:MINA_COMMIT_SHA1=}
   --buildurl
   %{env:BUILDKITE_BUILD_URL=})))

; The package as describe-deb.sh prints it, and the comparison of that with
; the file `expected` of the directory. The version of the prefork package is
; printed as @PREFORK_VERSION@, because the environment sets it.

(rule
 (enabled_if
  (= %{context_name} deb))
 (targets listing)
 (deps
  (:describe ../describe-deb.sh)
  (:deb
   (glob_files *.deb))
  prefork-version)
 (action
  (with-stdout-to
   %{targets}
   (run
    %{describe}
    --mask-first
    "mina-%{env:DEB_NETWORK=}-prefork-mesa (= %{read:prefork-version})"
    "mina-%{env:DEB_NETWORK=}-prefork-mesa (= @PREFORK_VERSION@)"
    %{deb}))))

(rule
 (enabled_if
  (= %{context_name} deb))
 (alias deb-check)
 (action
  (diff expected listing)))

; Included by the directory of each profile. The directory sets these
; variables in its (env) stanza:
;
;   - DEB_PROFILE: the profile (devnet, mainnet, lightnet or dev).
;   - DEB_PROFILE_PACKAGE: the name of the package.
;   - DEB_PROFILE_SUPERSEDES: the packages that this one takes the file from,
;     for Replaces and Breaks. It can be empty.
;
; The package has one file, /etc/coda/build_config/PROFILE, which holds the
; name of the profile. The node reads its profile from that file.

(rule
 (enabled_if
  (= %{context_name} deb))
 (targets PROFILE)
 (action
  (write-file %{targets} %{env:DEB_PROFILE=})))

(rule
 (enabled_if
  (= %{context_name} deb))
 (alias debs)
 (targets
  %{env:DEB_PROFILE_PACKAGE=}_%{env:MINA_DEB_VERSION=0.0.0-experimental}_%{architecture}.deb)
 (deps
  (:mkdeb ../mkdeb.sh)
  (:defaults ../defaults.json)
  (:profile PROFILE)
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
   %{env:DEB_PROFILE_PACKAGE=}
   --version
   %{env:MINA_DEB_VERSION=0.0.0-experimental}
   --architecture
   %{architecture}
   --description
   "Mina profile for network %{env:DEB_PROFILE=}"
   --githash
   %{env:MINA_COMMIT_SHA1=}
   --buildurl
   %{env:BUILDKITE_BUILD_URL=}
   %{profile}:/etc/coda/build_config/PROFILE
   --replaces
   %{env:DEB_PROFILE_SUPERSEDES=}
   --breaks
   %{env:DEB_PROFILE_SUPERSEDES=})))

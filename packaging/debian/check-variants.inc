; The package of this directory as describe-deb.sh prints it, and the
; comparison of that with the file `expected` here. `dune promote` copies the
; new output to `expected`.

(rule
 (enabled_if
  (or
   (= %{context_name} deb)
   (= %{context_name} deb-instrumented)))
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
    --mask
    %{env:GITHASH_CONFIG=}
    @GITHASH_CONFIG@
    --mask
    %{env:GITTAG=}
    @GITTAG@
    %{deb}))))

(rule
 (enabled_if
  (or
   (= %{context_name} deb)
   (= %{context_name} deb-instrumented)))
 (alias deb-check)
 (action
  (diff expected%{env:DEB_SUFFIX=} listing)))

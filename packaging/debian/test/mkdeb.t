The files of the packages.

  $ printf '#!/bin/sh\necho hi\n' > script
  $ echo data > data.txt
  $ mkdir -p tree/sub
  $ echo one > tree/one.txt
  $ echo two > tree/sub/two.txt
  $ tar -cf tree.tar -C tree .
  $ cp /bin/true tool
  $ arch=$(dpkg --print-architecture)
  $ mkdeb() { ../mkdeb.sh --deb-toolkit deb-toolkit --defaults ../defaults.json "$@" 2>&1 | sed '/^dpkg-shlibdeps: warning/d'; }

A package of scripts and data. A script has mode 0755, and a data file 0644.
@VERSION@ in a relation is the version of the package.

  $ mkdeb --output mina-x_1.2.3_all.deb --package mina-x --version 1.2.3 \
  >   --architecture all --description "A test package" \
  >   --depends "tzdata, mina-y (=@VERSION@)" --suggests jq \
  >   --replaces "mina-old (<< @VERSION@)" --breaks "mina-old (<< @VERSION@)" \
  >   --conflicts mina-z \
  >   script:/usr/local/bin/script \
  >   --symlink /usr/local/bin/alias:script --dir /var/lib/empty \
  >   --tree tree.tar:/etc/tree --into /etc/x data.txt
  $ ../describe-deb.sh mina-x_1.2.3_all.deb
  Package: mina-x
  Version: @VERSION@
  Architecture: all
  Depends: tzdata, mina-y (= @VERSION@)
  Shared-Libraries: no
  Suggests: jq
  Replaces: mina-old (<< @VERSION@)
  Breaks: mina-old (<< @VERSION@)
  Conflicts: mina-z
  Description: A test package
  Files:
  drwxr-xr-x root/root /
  drwxr-xr-x root/root /etc/
  drwxr-xr-x root/root /etc/tree/
  -rw-r--r-- root/root /etc/tree/one.txt
  drwxr-xr-x root/root /etc/tree/sub/
  -rw-r--r-- root/root /etc/tree/sub/two.txt
  drwxr-xr-x root/root /etc/x/
  -rw-r--r-- root/root /etc/x/data.txt
  drwxr-xr-x root/root /usr/
  drwxr-xr-x root/root /usr/local/
  drwxr-xr-x root/root /usr/local/bin/
  lrwxrwxrwx root/root /usr/local/bin/alias -> script
  -rwxr-xr-x root/root /usr/local/bin/script
  drwxr-xr-x root/root /var/
  drwxr-xr-x root/root /var/lib/
  drwxr-xr-x root/root /var/lib/empty/

The same inputs give the same bytes.

  $ mkdir again
  $ sleep 1
  $ mkdeb --output again/mina-x_1.2.3_all.deb --package mina-x --version 1.2.3 \
  >   --architecture all --description "A test package" \
  >   --depends "tzdata, mina-y (=@VERSION@)" --suggests jq \
  >   --replaces "mina-old (<< @VERSION@)" --breaks "mina-old (<< @VERSION@)" \
  >   --conflicts mina-z \
  >   script:/usr/local/bin/script \
  >   --symlink /usr/local/bin/alias:script --dir /var/lib/empty \
  >   --tree tree.tar:/etc/tree --into /etc/x data.txt
  $ cmp mina-x_1.2.3_all.deb again/mina-x_1.2.3_all.deb

A package with a binary has the architecture of the binary, and depends on the
shared libraries the binary needs. A package with a variant suffix provides
its base name.

  $ mkdeb --output mina-tool-instrumented_1.2.3_${arch}.deb \
  >   --package mina-tool-instrumented --base-name mina-tool --version 1.2.3 \
  >   --architecture ${arch} --description "A tool" --depends tzdata \
  >   tool:/usr/local/bin/tool
  $ ../describe-deb.sh mina-tool-instrumented_1.2.3_${arch}.deb
  Package: mina-tool-instrumented
  Version: @VERSION@
  Architecture: any
  Depends: tzdata
  Shared-Libraries: computed
  Provides: mina-tool (= @VERSION@)
  Description: A tool
  Files:
  drwxr-xr-x root/root /
  drwxr-xr-x root/root /usr/
  drwxr-xr-x root/root /usr/local/
  drwxr-xr-x root/root /usr/local/bin/
  -rwxr-xr-x root/root /usr/local/bin/tool

A package with no files is a metapackage.

  $ mkdeb --output mina-meta_1.2.3_all.deb --package mina-meta --version 1.2.3 \
  >   --architecture all --description "A metapackage" \
  >   --depends "mina-x (=@VERSION@)"
  $ ../describe-deb.sh mina-meta_1.2.3_all.deb
  Package: mina-meta
  Version: @VERSION@
  Architecture: all
  Depends: mina-x (= @VERSION@)
  Shared-Libraries: no
  Description: A metapackage
  Files:
  drwxr-xr-x root/root /

describe-deb.sh can print a text as a label. It can leave a file out, with the
directory that has nothing else in it.

  $ ../describe-deb.sh --mask one.txt @NAME@ --mask "" @EMPTY@ \
  >   --omit /etc/x/data.txt mina-x_1.2.3_all.deb | grep -E 'NAME|EMPTY|/etc/'
  drwxr-xr-x root/root /etc/
  drwxr-xr-x root/root /etc/tree/
  -rw-r--r-- root/root /etc/tree/@NAME@
  drwxr-xr-x root/root /etc/tree/sub/
  -rw-r--r-- root/root /etc/tree/sub/two.txt

A --mask of a text that is part of the version does not change @VERSION@. A
--mask-first applies before the version is printed as @VERSION@.

  $ ../describe-deb.sh --mask 1.2 @TAG@ mina-x_1.2.3_all.deb | grep -E 'VERSION|TAG'
  Version: @VERSION@
  Depends: tzdata, mina-y (= @VERSION@)
  Replaces: mina-old (<< @VERSION@)
  Breaks: mina-old (<< @VERSION@)
  $ ../describe-deb.sh --mask-first "mina-y (= 1.2.3)" "mina-y (= @Y@)" \
  >   mina-x_1.2.3_all.deb | grep Depends
  Depends: tzdata, mina-y (= @Y@)

A binary in a package of architecture `all` stops the build.

  $ mkdeb --output mina-bad_1_all.deb --package mina-bad --version 1 \
  >   --architecture all --description "Bad" tool:/usr/local/bin/tool \
  >   | sed "s/'.*'/'<machine>'/"
  mkdeb: tool is built for '<machine>', not all
  $ test -e mina-bad_1_all.deb
  [1]

So does a file name that is not the name of the package, a path that two
files have, and an option without its program.

  $ mkdeb --output wrong.deb --package mina-bad --version 1 \
  >   --architecture all --description "Bad"
  mkdeb: --output is wrong.deb, but this package is mina-bad_1_all.deb
  $ mkdeb --output mina-bad_1_all.deb --package mina-bad --version 1 \
  >   --architecture all --description "Bad" \
  >   script:/usr/local/bin/x data.txt:/usr/local/bin/x
  mkdeb: /usr/local/bin/x is installed more than once
  $ ../mkdeb.sh --output mina-bad_1_all.deb --package mina-bad --version 1 \
  >   --architecture all --description "Bad"
  mkdeb: --deb-toolkit is required
  [2]

require-env.sh names each variable that is not set.

  $ PRESENT=1 ../require-env.sh PRESENT
  $ PRESENT=1 EMPTY= ../require-env.sh PRESENT EMPTY ABSENT
  require-env: not set: EMPTY ABSENT
  [1]

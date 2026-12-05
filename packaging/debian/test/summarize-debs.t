The overview of a set of packages, from the output of describe-deb.sh for
each package.

  $ cat > daemon <<'END'
  > Package: mina-daemon
  > Version: @VERSION@
  > Architecture: any
  > Depends: tzdata, mina-logproc, mina-missing (= @VERSION@)
  > Shared-Libraries: computed
  > Description: A daemon
  > Files:
  > drwxr-xr-x root/root /
  > drwxr-xr-x root/root /usr/
  > -rwxr-xr-x root/root /usr/bin/mina
  > -rw-r--r-- root/root /etc/shared
  > END
  $ cat > logproc <<'END'
  > Package: mina-logproc-instrumented
  > Version: @VERSION@
  > Architecture: any
  > Shared-Libraries: computed
  > Provides: mina-logproc (= @VERSION@)
  > Description: A log tool
  > Files:
  > drwxr-xr-x root/root /
  > -rwxr-xr-x root/root /usr/bin/mina-logproc
  > END
  $ cat > automode <<'END'
  > Package: mina-automode
  > Version: @VERSION@
  > Architecture: any
  > Shared-Libraries: computed
  > Replaces: mina-daemon
  > Breaks: mina-daemon
  > Description: Another daemon
  > Files:
  > drwxr-xr-x root/root /
  > lrwxrwxrwx root/root /usr/bin/mina -> mina-dispatch
  > -rwxr-xr-x root/root /usr/bin/mina-dispatch
  > END
  $ cat > config <<'END'
  > Package: mina-config
  > Version: @VERSION@
  > Architecture: all
  > Shared-Libraries: no
  > Description: A config
  > Files:
  > drwxr-xr-x root/root /
  > -rw-r--r-- root/root /etc/shared
  > END

mina-logproc is provided, and mina-missing is not. mina-automode and
mina-daemon have the same file, but one replaces the other. mina-config and
mina-daemon have the same file and no relation.

  $ ../summarize-debs.sh daemon logproc automode config
  Packages:
    mina-automode (any): 2 files
    mina-config (all): 1 files
    mina-daemon (any): 2 files
    mina-logproc-instrumented (any): 1 files
  
  Dependencies on a mina package that no package here provides:
    mina-daemon -> mina-missing
  
  Packages that install the same file, with no Conflicts, Replaces or Breaks:
    mina-config and mina-daemon: 1 files, the first is /etc/shared

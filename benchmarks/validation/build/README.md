# Ubuntu 26.04 build validation

## Private sysroot on the reference guest

APT resolved 119 packages from the configured Ubuntu archives. An unprivileged
build extracted those packages, applied the pinned patch series, built both
programs and reported these results.

```text
GNOME Remote Desktop 50.2
RESULT build-grd status=ok build_dir=<build-directory> prefix=<install-prefix>
RESULT build-helper status=ok helper_dir=<helper-directory>
```

After moving the sysroot away, `ldd` resolved dependencies for both the installed
daemon and helper. The test used `env -u LD_LIBRARY_PATH ldd` and rejected
unresolved dependencies and sysroot references.

## Clean-container apt route

[Ubuntu 26.04 build job](https://github.com/tuolaji996/hyperv-linux-amd-gpu-pv/actions/runs/46963946689/job/143759476940).
The job installed the development packages in a clean container. An
unprivileged account built the daemon and helper, checked their runtime links
and ran the daemon's version command. Both builds and the link checks passed.

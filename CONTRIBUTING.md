# Contributing

## Run the checks

Use Python 3.10 or later for tests and mise 2026.10.19 or later for the Lua
backend. Set `MISE_BIN` to test a particular mise executable.

```sh
python3 -m venv .venv
.venv/bin/python -m pip install -r requirements-dev.txt
.venv/bin/python -m unittest discover -s tests -v
.venv/bin/ruff check tests
.venv/bin/ruff format --check tests
mise exec stylua@2.5.2 -- stylua --check lib hooks metadata.lua tests/unit.lua
```

The tests link a copy of the plugin into a temporary mise installation.
They use local XML and ZIP files and run the Lua checks inside mise.
CI runs on Linux and macOS with the minimum and current stable mise versions.

## How installation works

1. The hooks call `lib/android.lua` to select packages and check dependencies.
   `lib/common.lua` validates settings. `lib/catalog.lua` and `lib/xml.lua`
   read Google's package lists.
2. `lib/installer.lua` checks archive sizes and digests, unpacks files and
   writes Android metadata. Preserve Unix permissions and NDK symbolic links.
3. `lib/sdk.lua` assembles the SDK inside mise's installation directory.
   Each installation records its package versions and archive checksums.
   `lib/lock.lua` serializes changes to shared files.
4. Activation reads that installation's record. Use the actual installation
   path for `ANDROID_HOME` and stable paths for commands. mise can redirect
   version-based shortcuts when another project selects the same API level.

Google's launchers locate their SDK relative to their own directory. Keep
the launchers in each SDK and share the libraries. The links under
`android/paths` give each installation a stable command path and let removal
check which packages other installations still use.

While holding the lock, the plugin saves the packages it plans to change in
`android/staging`. After an interruption, the next install or removal checks
those packages against live installations before cleaning up. Keep recovery
inside the lock and out of activation.

## Test changes

For package selection, test host architecture, release channels, missing
versions and minimum dependencies. Resolve conflicts before downloading ZIPs.
For installation changes, test two projects with different options for the
same API. Keep both environments active, remove one installation and run
commands from the other.

Include the OS, mise version, relevant configuration and command output in
bug reports. Remove private paths and credentials before sharing logs.

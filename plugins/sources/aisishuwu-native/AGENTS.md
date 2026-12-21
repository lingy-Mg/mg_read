# Alice native source boundary

This directory owns the portable Alice source core, native C ABI adapter,
fixture tests, and deterministic `.mgplugin` packaging. `src/parsing.rs` owns
pure HTML and URL projection; `src/source.rs` owns source routing and public
result projection for the legacy site. `src/current.rs` owns the current visitor
API, public book and chapter numbers, and pagination. The categories endpoint
must return HTTP 404 before a discovery or search request falls back to legacy
HTML. `src/lib.rs` owns the single ABI v3 initialization entry and async source handler.
The SDK owns HTTP requests, disconnect cancellation, cache and resources. The native runtime's public ABI is owned by
`packages/mg_read_native_runtime/abi` and must be consumed as-is.

The plugin is a Rust `cdylib` and `rlib`; it does not use Node.js, WASI, or
retain host pointers. Cache values are complete public source values with
resource descriptors, never Runtime-generated proxy URLs. `cargo test --locked`
is the direct portable parsing/cache fixture test entry point. `tools/package.ps1`
requires NanaZip 7.0 version 2609.2 on PATH and builds one reproducible
high-compression Deflate ZIP with Windows x64 and Android arm64
libraries. Both platforms import the same archive; LAN transfer filters it to
the receiver's platform and recomputes the transfer descriptor.

`tools/package.ps1` owns the canonical `sourceUrl` in `manifest.json`; it must
be an absolute normalized HTTP(S) source homepage with no credentials, query,
or fragment. The native Runtime validates the URL before installation.

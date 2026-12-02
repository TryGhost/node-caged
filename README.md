# node-caged

Node.js built with V8 pointer compression ("caged" Node, after
[platformatic/node-caged](https://github.com/platformatic/node-caged)), as
Docker images and tarballs.

Pointer compression stores heap references as 32-bit offsets into a 4 GB
"cage" instead of 64-bit pointers, so pointer-heavy objects take about half
the memory. It's a compile-time option (there is no runtime flag), so it
needs its own Node build.

## Images

```
ghcr.io/tryghost/node-caged:<version>-trixie-slim   # e.g. 24.23.0-trixie-slim
ghcr.io/tryghost/node-caged:<major>-trixie-slim     # e.g. 24-trixie-slim
```

`linux/amd64` and `linux/arm64`. A drop-in for the official
`node:<version>-trixie-slim`: same `node` user (uid/gid 1000), `NODE_VERSION`
env, entrypoint and `CMD`. Two differences:

- Corepack is installed at a pinned version on every Node (Node 25+ no longer
  bundles it).
- Yarn is not installed. Use Corepack.

## Tarballs

Each version has a `v<version>` release with
`node-v<version>-caged-linux-{x64,arm64}.tar.xz`, in the same layout as the
nodejs.org tarballs (no Corepack pin), plus `SHASUMS256.txt`.

Images and tarballs carry build provenance attestations:

```sh
gh attestation verify oci://ghcr.io/tryghost/node-caged:24.23.0-trixie-slim --repo TryGhost/node-caged
gh attestation verify node-v24.23.0-caged-linux-x64.tar.xz --repo TryGhost/node-caged
```

## How it's built

[`Dockerfile`](Dockerfile) downloads the release source from nodejs.org,
verifies it against `SHASUMS256.txt` signed by a Node.js releaser key
([`keys/node.keys`](keys/node.keys), from nodejs/docker-node), and builds it on
Debian trixie with `--experimental-enable-pointer-compression`. Rust is
installed so Node 26+ includes Temporal, as the official binaries do.

[`versions.env`](versions.env) lists the release built for each supported
major (24 and 26), and Renovate bumps it as Node releases.
[`build.yml`](.github/workflows/build.yml) builds natively on amd64 and arm64
runners, the org's 16-core larger runners (about half an hour per build)
except for pull requests from forks, which use the standard free ones:

- On a pull request it only validates, building the versions it changes
  (all of them if it changes the build itself) without pushing anything.
- When a `versions.env` change merges to `main`, it publishes any listed
  version that isn't published yet.
- Dispatch it by hand with `versions` to build specific releases, or `force`
  to rebuild one that's published (for example after a Dockerfile change).

## Caveats

- Each isolate's heap is limited to 4 GB.
- The flag also turns on 31-bit Smis, so integers above about 1e9 are stored as
  heap numbers.
- Pointer compression is still `[Experimental]` in Node's build options.
  From Node 24.22.0 and 26.9.0, without
  `--experimental-pointer-compression-shared-cage` (as here), each isolate gets
  its own cage and V8's sandbox stays off, as it is in the official Node builds;
  Node describes that as following V8's own defaults. Earlier 24.x and 26.x
  releases differ: the first 24.x releases turned the sandbox on with pointer
  compression, and the ones after them, up to 24.21 and 26.8, forced it off and
  warned that pointer compression without it is unsupported by V8. A build's
  `process.config.variables.v8_enable_sandbox` shows which it has.
- Native addons built against the V8 API directly (rather than N-API) crash,
  and prebuilt binaries for those won't work. N-API addons (sharp, bcrypt, ...)
  are fine.

## License

[MIT](LICENSE)

# RGB Lib Bare bindings

This project builds [Bare] packages for the [rgb-lib] Rust library, which is
included as a git submodule. The bindings are created using [napi-rs], from the
same Rust code as the Node.js package [rgb-lib][rgb-lib-nodejs]: Bare bundles
[libnapi], so the Rust code compiles directly into a native Bare addon
(`.bare` file) with no C layer.

The API is the same as the Node.js package's, so code can be written once and
run in either runtime. TypeScript declarations are included out of the box.

## Platform-specific packages

Bindings are platform-specific and are published into dedicated packages (under
the @rgb-tools namespace). The main package is a thin layer that depends on the
correct platform-specific package for the platform where it's being installed:
Linux (x64, arm64), macOS (x64, arm64) or Windows (x64).

Android and iOS bindings are in `@rgb-tools/rgb-lib-bare-android` (arm64 and
x64) and `@rgb-tools/rgb-lib-bare-ios` (arm64 devices and simulators), which
mobile apps need to install themselves (see [Mobile apps](#mobile-apps)).

## Requirements

- Bare 1.37 or later
- on Linux, glibc 2.34 or later (e.g. Ubuntu 22.04, Debian 12 or RHEL 9)
- on Android, Android 10 (API level 29) or later
- on iOS, iOS 15 or later

## Installation

Install the package with npm:

```sh
npm install @rgb-tools/rgb-lib-bare
```

### Mobile apps

npm installs the platform-specific package for the machine it runs on, not for
the devices an app targets, so mobile apps need to install the ones they need,
at the same version as the main package:

```sh
npm install @rgb-tools/rgb-lib-bare-android @rgb-tools/rgb-lib-bare-ios
```

The app build then links the addon for the hosts it targets with [bare-link],
e.g.:

```sh
npx bare-link --host android-arm64 --host android-x64 --out jniLibs app.js
npx bare-link --host ios-arm64 --host ios-arm64-simulator --xcframework --out frameworks app.js
```

## Usage

Import the package with:

```javascript
const rgblib = require("@rgb-tools/rgb-lib-bare");
```

or, from an ES module or TypeScript:

```typescript
import * as rgblib from "@rgb-tools/rgb-lib-bare";
// or import only what's needed, e.g.
import { generateKeys, Wallet } from "@rgb-tools/rgb-lib-bare";
```

Then call its exported functions. As an example, from an ES module (in
CommonJS, `await` has to be inside an `async` function):

```javascript
const keys = await rgblib.generateKeys("Regtest", "Taproot");
console.log(keys);
```

All the functions and the wallet methods are async: they return a `Promise`
and run rgb-lib on another thread, so they don't block the event loop. The
calls on the same wallet run one at a time, in the order they were made. The
other classes (e.g. `Invoice` and `Address`) are sync, as they only parse their
data. Wallets are created with `await Wallet.create(walletData, keys)` (or
`await MultisigWallet.create(walletData, keys)`) and loaded from their data
directory with `await Wallet.load(...)`:

```javascript
const wallet = await rgblib.Wallet.create(walletData, singlesigKeys);
const address = await wallet.getAddress();
await wallet.close();
```

All integers (amounts, fee rates, timestamps, indexes, etc.) are `BigInt`
values (e.g. `1000n`). A wallet keeps its data directory locked while it's
open, so call `await wallet.close()` to release it, or declare it with
`await using` to close it when leaving its scope. Errors have the rgb-lib error
variant name as `code`.

See [`example/example.js`](example/example.js) for a full example against
regtest.

[Bare]: https://github.com/holepunchto/bare
[bare-link]: https://github.com/holepunchto/bare-link
[libnapi]: https://github.com/holepunchto/libnapi
[napi-rs]: https://napi.rs
[rgb-lib]: https://github.com/RGB-Tools/rgb-lib
[rgb-lib-nodejs]: https://github.com/RGB-Tools/rgb-lib-nodejs

// import the package under test as an ES module, which only sees the
// CommonJS exports Bare detects by reading index.js: this repository, or the
// package named by the first argument (as in smoke-test.js)
const rgblibNs = await import(Bare.argv[2] || "../../index.js");
const rgblib = rgblibNs.default;

// every export of the addon must be importable by name
const missing = Object.keys(rgblib).filter((name) => !(name in rgblibNs));
if (missing.length) {
    throw new Error(
        `exports not importable by name from an ES module: ${missing.join(", ")}` +
            " (build the host platform package to list them in index.js)",
    );
}

// and every name listed in index.js must be exported by the addon (a name it
// no longer exports would be undefined)
const undefinedExports = Object.keys(rgblibNs).filter(
    (name) => rgblibNs[name] === undefined,
);
if (undefinedExports.length) {
    throw new Error(
        `exports undefined: ${undefinedExports.join(", ")}` +
            " (build the host platform package to update the list in index.js)",
    );
}

if (typeof rgblibNs.Wallet !== "function") {
    throw new Error("the named import of Wallet is not a class");
}

const keys = await rgblibNs.generateKeys("Regtest", "Taproot");
if (!keys.mnemonic) {
    throw new Error("generateKeys returned no mnemonic");
}
console.log(
    `[smoke] addon imported as an ES module, ${Object.keys(rgblib).length} named exports`,
);

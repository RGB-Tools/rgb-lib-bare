#!/usr/bin/env bare
"use strict";

// the package under test: this repository, or the package named by the first
// argument, resolved from the script's directory (CI copies the script into a
// project where the packed packages are installed)
const rgblib = Bare.argv[2] ? require(Bare.argv[2]) : require("../..");
const fs = require("bare-fs");
const os = require("bare-os");

const TEST_MNEMONIC =
    "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about";

function ensure(condition, message) {
    if (!condition) throw new Error(message);
}

async function main() {
    ensure(
        typeof rgblib.generateKeys === "function",
        "generateKeys export missing",
    );
    ensure(
        typeof rgblib.restoreKeys === "function",
        "restoreKeys export missing",
    );
    ensure(typeof rgblib.Wallet === "function", "Wallet export missing");
    ensure(
        typeof rgblib.WitnessVersion === "object",
        "WitnessVersion export missing",
    );

    const generated = await rgblib.generateKeys(
        "Regtest",
        rgblib.WitnessVersion.Taproot,
    );
    ensure(
        generated && typeof generated === "object",
        "generateKeys returned non-object",
    );
    ensure(
        typeof generated.mnemonic === "string" && generated.mnemonic.length > 0,
        "mnemonic missing",
    );
    ensure(
        typeof generated.accountXpubVanilla === "string" &&
            generated.accountXpubVanilla.length > 0,
        "accountXpubVanilla missing",
    );

    const restored = await rgblib.restoreKeys(
        "Regtest",
        TEST_MNEMONIC,
        rgblib.WitnessVersion.Taproot,
    );
    ensure(
        restored && typeof restored === "object",
        "restoreKeys returned non-object",
    );
    ensure(restored.mnemonic === TEST_MNEMONIC, "restored mnemonic mismatch");

    // call an async function, which runs rgb-lib on another thread, and check
    // it rejects with the rgb-lib error code (an invalid PSBT fails before any
    // I/O)
    let error = null;
    try {
        await rgblib.inspectFascia(
            "invalid",
            "missing",
            null,
            1n,
            1n,
            "Regtest",
            {},
        );
    } catch (e) {
        error = e;
    }
    ensure(error !== null, "inspectFascia of an invalid PSBT resolved");
    ensure(
        error.code === "InvalidPsbt",
        `inspectFascia rejected with code ${error.code}: ${error}`,
    );

    // create an offline wallet in a temporary directory, get an address and
    // close it, to check async calls that succeed, on a wallet too
    const dataDir = fs.mkdtempSync(`${os.tmpdir()}/rgb-lib-bare-smoke-`);
    try {
        const wallet = await rgblib.Wallet.create(
            {
                dataDir,
                bitcoinNetwork: "Regtest",
                databaseType: "Sqlite",
                maxAllocationsPerUtxo: 1n,
                supportedSchemas: ["Nia"],
                allowRecklessSchemas: false,
                addressReuseVanilla: false,
                addressReuseColoredAuto: false,
            },
            {
                accountXpubVanilla: restored.accountXpubVanilla,
                accountXpubColored: restored.accountXpubColored,
                vanillaKeychain: null,
                masterFingerprint: restored.masterFingerprint,
                mnemonic: restored.mnemonic,
                witnessVersion: restored.witnessVersion,
            },
        );
        ensure(
            wallet instanceof rgblib.Wallet,
            "Wallet.create returned no Wallet",
        );
        const address = await wallet.getAddress();
        ensure(
            typeof address === "string" && address.startsWith("bcrt1p"),
            `getAddress returned ${address}`,
        );
        await wallet.close();
    } finally {
        fs.rmSync(dataDir, { recursive: true, force: true });
    }

    console.log("[smoke] rgb-lib-bare smoke test passed.");
}

main().catch((e) => {
    console.error(e);
    Bare.exit(1);
});

"use strict";

// Set the versions of the platform packages to the package version (run by
// `npm version`, via the version script, which runs before npm commits and
// tags the new version, so the change is part of it). The desktop ones are in
// optionalDependencies, which npm installs for the platform it runs on; the
// mobile ones in peerDependencies, marked optional in peerDependenciesMeta, as
// apps install them explicitly, on the platform they're built on.
//
// With --check, change nothing: fail if any of them doesn't match the package
// version, if a peer isn't optional, or if the platform packages in the
// dependencies and the ones in the "#binding" entry of "imports" differ.

const fs = require("fs");
const path = require("path");

const PLATFORM_PREFIX = "@rgb-tools/rgb-lib-bare-";

const checkOnly = process.argv.includes("--check");
const packagePath = path.join(__dirname, "..", "package.json");
const pkg = JSON.parse(fs.readFileSync(packagePath, "utf8"));
const groups = ["optionalDependencies", "peerDependencies"];

const mismatched = [];
for (const group of groups) {
    const deps = pkg[group] || {};
    for (const dep of Object.keys(deps)) {
        if (!dep.startsWith(PLATFORM_PREFIX)) continue;
        if (deps[dep] !== pkg.version)
            mismatched.push(`${dep}@${deps[dep]} (${group})`);
        deps[dep] = pkg.version;
    }
}

if (!checkOnly) {
    fs.writeFileSync(packagePath, JSON.stringify(pkg, null, 2) + "\n");
    console.log(`Updated the platform packages to version ${pkg.version}`);
    process.exit(0);
}

// the package names at the leaves of the "#binding" conditions
function targets(entry) {
    if (typeof entry === "string") return [entry];
    return Object.values(entry || {}).flatMap(targets);
}

function platformDeps(group) {
    return Object.keys(pkg[group] || {}).filter((dep) =>
        dep.startsWith(PLATFORM_PREFIX),
    );
}

const imported = new Set(targets(pkg.imports && pkg.imports["#binding"]));
const optional = platformDeps("optionalDependencies");
const peers = platformDeps("peerDependencies");
const depended = new Set([...optional, ...peers]);
const notDepended = [...imported].filter((name) => !depended.has(name));
const notImported = [...depended].filter((name) => !imported.has(name));
const both = optional.filter((name) => peers.includes(name));
const meta = pkg.peerDependenciesMeta || {};
const required = peers.filter(
    (name) => !(meta[name] && meta[name].optional === true),
);

let ok = true;
function fail(message) {
    console.error(message);
    ok = false;
}
if (mismatched.length) {
    fail(
        `platform packages not matching version ${pkg.version}: ${mismatched.join(", ")}\n` +
            "run `node scripts/update-platform-versions.js` to fix",
    );
}
if (notDepended.length) {
    fail(
        `in "imports" but not in optionalDependencies or peerDependencies: ${notDepended.join(", ")}`,
    );
}
if (notImported.length)
    fail(`in the dependencies but not in "imports": ${notImported.join(", ")}`);
if (both.length)
    fail(
        `in both optionalDependencies and peerDependencies: ${both.join(", ")}`,
    );
if (required.length)
    fail(
        `peerDependencies not optional in peerDependenciesMeta: ${required.join(", ")}`,
    );
if (!ok) process.exit(1);
console.log(`platform packages match version ${pkg.version} and "imports"`);

// regenerate the list of named exports in index.js from the addon of the
// current platform, which must be built (the build of the host platform runs
// this script). Run with Bare: `bare scripts/update-index-exports.js`
//
// Bare only exposes to ES modules the CommonJS exports it detects by reading
// the source, so each export of the addon has to be listed explicitly
const fs = require("bare-fs");

const BEGIN = "// BEGIN GENERATED EXPORTS";
const END = "// END GENERATED EXPORTS";

const indexPath = `${__dirname}/../index.js`;
// read the names from the addon itself, not from index.js: its assignments
// would add a name the addon no longer exports, with value undefined
const names = Object.keys(require("#binding")).sort();

const index = fs.readFileSync(indexPath, "utf8");
// keep the line endings of the checkout (CRLF on Windows, with autocrlf)
const eol = index.includes("\r\n") ? "\r\n" : "\n";
const begin = index.indexOf(BEGIN + eol);
const end = index.indexOf(END + eol);
if (begin === -1 || end === -1 || end < begin) {
    console.error("generated exports markers not found in index.js");
    Bare.exit(1);
}

const exportsList = names
    .map((name) => `module.exports.${name} = binding.${name};${eol}`)
    .join("");
fs.writeFileSync(
    indexPath,
    index.slice(0, begin + BEGIN.length + eol.length) +
        exportsList +
        index.slice(end),
);
console.log(`Listed ${names.length} exports in index.js`);

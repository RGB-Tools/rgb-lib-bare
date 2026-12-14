// the module-scoped variables of CommonJS modules in Bare, which the type
// definitions of Bare don't declare
declare const __dirname: string;
declare const __filename: string;

// Bare's global setTimeout, which its type definitions don't declare either
declare function setTimeout(
    callback: (...args: any[]) => void,
    ms?: number,
): unknown;

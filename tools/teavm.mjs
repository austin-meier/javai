import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";

const root = join(import.meta.dirname, "..");
const library = join(root, "src", "lib");
const indexFile = join(root, "src", "library.zig");
const licenses = join(root, "licenses", "teavm");
const manifestFile = join(import.meta.dirname, "teavm.json");
const classlib = "classlib/src/main/java/org/teavm/classlib";

const git = (cwd, ...args) => execFileSync("git", args, { cwd, stdio: ["ignore", "pipe", "inherit"] }).toString();

const checkout = ({ repository, commit }) => {
  const folder = join(process.env.XDG_CACHE_HOME ?? join(homedir(), ".cache"), "javai", "teavm", commit);
  if (existsSync(join(folder, classlib))) return folder;
  mkdirSync(folder, { recursive: true });
  git(folder, "init", "--quiet");
  git(folder, "sparse-checkout", "set", "--no-cone", `/${classlib}/`, "/LICENSE", "/NOTICE");
  git(folder, "fetch", "--quiet", "--depth", "1", repository, commit);
  git(folder, "checkout", "--quiet", "FETCH_HEAD");
  return folder;
};

const walk = (folder) =>
  readdirSync(folder, { withFileTypes: true }).flatMap((entry) =>
    entry.isDirectory() ? walk(join(folder, entry.name)) : entry.name.endsWith(".java") ? [join(folder, entry.name)] : [],
  );

export const classNameOf = (relative) => {
  const parts = relative.replace(/\.java$/, "").split("/");
  const simple = parts.at(-1);
  if (parts[0] === "java" && /^T[A-Z]/.test(simple)) return [...parts.slice(0, -1), simple.slice(1)].join(".");
  if (parts[0] === "impl") return ["org.teavm.classlib", ...parts].join(".");
  return undefined;
};

const sourcesIn = (folder) => {
  const base = join(folder, classlib);
  const files = walk(join(base, "java")).concat(walk(join(base, "impl")));
  return new Map(files.map((file) => [classNameOf(file.slice(base.length + 1)), file]).filter(([name]) => name !== undefined));
};

const tokens = /("""[\s\S]*?(?<!\\)"""|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|\/\/[^\n]*|\/\*[\s\S]*?\*\/)/;

const kindOf = (piece, position) => (position % 2 === 0 ? "code" : piece.startsWith("/") ? "comment" : "literal");

const pieces = (text) => text.split(tokens).map((piece, position) => ({ kind: kindOf(piece, position), text: piece }));

const codeOf = (text) =>
  pieces(text)
    .filter((piece) => piece.kind === "code")
    .map((piece) => piece.text)
    .join(" ");

const isLicense = (piece) => piece?.kind === "comment" && piece.text.includes("Licensed under the Apache License");

const declaredTypes = (code) => new Set([...code.matchAll(/\b(?:class|interface|enum|record)\s+([A-Z]\w*)/g)].map(([, name]) => name));

const stripPrefixes = (code, prefixed, declared) =>
  code.replaceAll("org.teavm.classlib.java.", "java.").replace(/\bT[A-Z]\w*\b/g, (word, offset, whole) => {
    const name = prefixed.get(word);
    if (name === undefined) return word;
    const simple = word.slice(1);
    return declared.has(simple) && whole[offset - 1] !== "." ? name : simple;
  });

const renameMethods = (text) => text.replace(/@Rename\("(\w+)"\)\s*([^(;{}=]*?)\w+\s*\(/g, "$2$1(");

const dropHints = (text) =>
  text.replace(/^import org\.teavm\.interop\.(?:NoSideEffects|Rename);\n/gm, "").replace(/@NoSideEffects\s+/g, "");

const isDroppableBlank = (line, position, lines) =>
  line === "" && (lines[position - 1] === "" || lines[position - 1]?.endsWith("{") || lines[position + 1]?.trimStart().startsWith("}"));

const tidy = (text) =>
  text
    .split("\n")
    .map((line) => line.trimEnd())
    .filter((line, position, lines) => !isDroppableBlank(line, position, lines))
    .join("\n")
    .trim()
    .concat("\n");

const dropped = "\u0000";

const closeGaps = (text) => text.replace(/^([ \t]*)\u0000[ \t]*/gm, "$1").replace(/[ \t]*\u0000[ \t]*/g, " ");

export const translate = (text, prefixed) => {
  const all = pieces(text);
  const declared = declaredTypes(codeOf(text));
  const header = all.find((piece) => piece.kind === "comment");
  const kept = all.map((piece) => {
    if (piece.kind === "code") return stripPrefixes(piece.text, prefixed, declared);
    if (piece.kind === "literal") return piece.text;
    return piece === header && isLicense(piece) ? `${piece.text}\n` : dropped;
  });
  return tidy(dropHints(renameMethods(closeGaps(kept.join("")))));
};

export const platformReferences = (text) => [
  ...new Set(
    codeOf(text).match(
      /\borg\.teavm\.(?!classlib\.impl\.)[\w.]+|@(?:JSBody|Import|Unmanaged|GeneratedBy|PluggableDependency|DelegateTo|InjectedBy|Intrinsified|Async)\b/g,
    ) ?? [],
  ),
];

const packageOf = (name) => name.slice(0, name.lastIndexOf("."));

export const references = (name, text, known) => {
  const code = codeOf(text);
  const imports = [...code.matchAll(/\bimport\s+(static\s+)?([\w.]+?)(\.\*)?\s*;/g)];
  const named = imports.filter(([, , , star]) => !star).map(([, isStatic, path]) => (isStatic ? packageOf(path) : path));
  const wildcards = imports.filter(([, isStatic, , star]) => star && !isStatic).map(([, , path]) => path);
  const scopes = [packageOf(name), "java.lang", ...wildcards];
  const words = new Set(code.match(/(?<!@)\b[A-Z]\w*\b/g) ?? []);
  const inScope = [...words].flatMap((word) => scopes.map((scope) => `${scope}.${word}`));
  return [...new Set([...named, ...inScope])].filter((other) => other !== name && known.has(other));
};

const fileFor = (name) => `${join(library, ...name.split("."))}.java`;

const isHandWritten = (name, manifest) => existsSync(fileFor(name)) && !manifest.classes.includes(name);

export const applyEdits = (name, text, edits = []) =>
  edits.reduce((edited, [from, to]) => {
    if (!edited.includes(from)) throw new Error(`The edit to ${name} no longer applies: ${from}`);
    return edited.replaceAll(from, to);
  }, text);

const translateAll = (names, sources, prefixed, edits) =>
  new Map(
    names.map((name) => {
      const file = sources.get(name);
      return [name, applyEdits(name, translate(readFileSync(file, "utf8"), prefixed), edits[name])];
    }),
  );

export const withIndexed = (zig, names) => {
  const opening = "index(&.{\n";
  const start = zig.indexOf(opening) + opening.length;
  const end = zig.indexOf("});\n", start);
  const existing = zig.slice(start, end).match(/"[^"]+"/g).map((quoted) => quoted.slice(1, -1));
  const listed = [...new Set([...existing, ...names])].sort().map((name) => `    "${name}",\n`);
  return zig.slice(0, start) + listed.join("") + zig.slice(end);
};

const write = (file, text) => {
  mkdirSync(dirname(file), { recursive: true });
  writeFileSync(file, text);
};

const main = (wanted) => {
  const manifest = JSON.parse(readFileSync(manifestFile, "utf8"));
  const folder = checkout(manifest);
  const sources = sourcesIn(folder);
  const javaNames = [...sources.keys()].filter((name) => name.startsWith("java."));
  const prefixed = new Map(javaNames.map((name) => [`T${name.slice(name.lastIndexOf(".") + 1)}`, name]));
  const refused = wanted.filter((name) => isHandWritten(name, manifest));
  if (refused.length > 0) {
    console.error(`Nothing imported. These are hand-written in javai: ${refused.join(", ")}`);
    process.exit(1);
  }
  const unknown = wanted.filter((name) => !sources.has(name));
  if (unknown.length > 0) {
    console.error(`Nothing imported. TeaVM doesn't have ${unknown.join(", ")}`);
    process.exit(1);
  }
  const imported = translateAll([...new Set([...manifest.classes, ...wanted])], sources, prefixed, manifest.edits ?? {});
  const problems = [...imported].flatMap(([name, text]) => platformReferences(text).map((reference) => `${name} uses ${reference}`));
  if (problems.length > 0) {
    console.error(`Nothing imported. These need TeaVM platform code:\n  ${problems.join("\n  ")}`);
    process.exit(1);
  }
  imported.forEach((text, name) => write(fileFor(name), text));
  ["LICENSE", "NOTICE"].forEach((file) => write(join(licenses, file), readFileSync(join(folder, file), "utf8")));
  const classes = [...imported.keys()].sort();
  writeFileSync(manifestFile, `${JSON.stringify({ ...manifest, classes }, undefined, 2)}\n`);
  writeFileSync(indexFile, withIndexed(readFileSync(indexFile, "utf8"), classes));
  const added = classes.filter((name) => !manifest.classes.includes(name));
  const missing = [...new Set([...imported].flatMap(([name, text]) => references(name, text, sources)))]
    .filter((name) => !existsSync(fileFor(name)))
    .sort();
  console.log(`${classes.length} classes from TeaVM ${manifest.commit.slice(0, 10)}${added.length > 0 ? `, new: ${added.join(", ")}` : ""}`);
  if (missing.length > 0) console.log(`They mention these TeaVM classes javai doesn't have yet:\n  ${missing.join("\n  ")}`);
};

if (import.meta.main) main(process.argv.slice(2));

import assert from "node:assert/strict";
import { test } from "node:test";
import { applyEdits, classNameOf, platformReferences, references, translate, withIndexed } from "./teavm.mjs";

const license = "/*\n *  Copyright 2015 Alexey Andreev.\n *  Licensed under the Apache License, Version 2.0 (the \"License\");\n */\n";

test("class names lose TeaVM's prefix, helpers keep their package", () => {
  assert.equal(classNameOf("java/util/TTreeMap.java"), "java.util.TreeMap");
  assert.equal(classNameOf("impl/text/DoubleAnalyzer.java"), "org.teavm.classlib.impl.text.DoubleAnalyzer");
  assert.equal(classNameOf("java/util/package-info.java"), undefined);
});

test("translation keeps the license and drops every other comment", () => {
  const source = `${license}package org.teavm.classlib.java.util;

import org.teavm.classlib.java.lang.TCloneable;
import org.teavm.interop.Rename;

/** A set. */
public class TTreeSet implements TCloneable {
    // TODO: faster
    private String text = "TTreeSet // not a comment";

    @Rename("clone")
    public TObject clone0() { return new TTreeSet(); /* inline */ }
}
`;
  const expected = `${license}
package java.util;

import java.lang.Cloneable;

public class TreeSet implements Cloneable {
    private String text = "TTreeSet // not a comment";

    public Object clone() { return new TreeSet(); }
}
`;
  const prefixed = new Map([["TCloneable", "java.lang.Cloneable"], ["TObject", "java.lang.Object"], ["TTreeSet", "java.util.TreeSet"]]);
  assert.equal(translate(source, prefixed), expected);
});

test("a stripped name that a nested class shadows stays qualified", () => {
  const source = "package org.teavm.classlib.java.util;\nimport org.teavm.classlib.java.util.TRandomAccess;\nclass TReversedList {\n    static class RandomAccess extends TReversedList implements TRandomAccess {}\n}\n";
  const prefixed = new Map([["TRandomAccess", "java.util.RandomAccess"], ["TReversedList", "java.util.ReversedList"]]);
  assert.equal(
    translate(source, prefixed),
    "package java.util;\nimport java.util.RandomAccess;\nclass ReversedList {\n    static class RandomAccess extends ReversedList implements java.util.RandomAccess {}\n}\n",
  );
});

test("platform code is reported, helpers aren't", () => {
  const text = "import org.teavm.classlib.impl.text.DoubleAnalyzer;\nimport org.teavm.jso.JSBody;\n@JSBody(script = \"x\")\n// org.teavm.ignored\n";
  assert.deepEqual(platformReferences(text), ["org.teavm.jso.JSBody", "@JSBody"]);
});

test("references follow imports, the package, java.lang and wildcards", () => {
  const known = new Set(["java.util.Map", "java.util.TreeMap", "java.lang.Math", "java.util.function.Function", "java.io.Serializable", "java.util.Set"]);
  const text = "package java.util;\nimport java.io.Serializable;\nimport java.util.function.*;\nclass TreeMap { Map m; Function f; int x = Math.max(1, 2); String s = \"Set\"; }";
  assert.deepEqual(references("java.util.TreeMap", text, known).sort(), ["java.io.Serializable", "java.lang.Math", "java.util.Map", "java.util.function.Function"]);
});

test("the library index stays sorted and unique", () => {
  const zig = 'pub const classes = index(&.{\n    "java.util.Map",\n    "java.lang.Object",\n});\n\nconst rest = 1;\n';
  assert.equal(withIndexed(zig, ["java.util.Deque", "java.util.Map"]), 'pub const classes = index(&.{\n    "java.lang.Object",\n    "java.util.Deque",\n    "java.util.Map",\n});\n\nconst rest = 1;\n');
});

test("edits apply everywhere, and a stale one is an error", () => {
  assert.equal(applyEdits("A", "x(); x();", [["x()", "y()"]]), "y(); y();");
  assert.throws(() => applyEdits("A", "z();", [["x()", "y()"]]), /The edit to A no longer applies: x\(\)/);
});

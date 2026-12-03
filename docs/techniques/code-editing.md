# Editing source code as a document

<a id="one-splice"></a>
## An edit is one splice, read again

`CodeEditor` edits a Lisp file, and `SwiftSyntaxEditor` a Swift one, through an
XML view of it: choose a node with XPath, then replace it, insert beside it or
delete it. The view is never written back out. An edit becomes one splice of
the text, at the node's place. Then the new text is read again, and the edit
stands only if everything outside it is found where it was and the file is no
more broken than before. Otherwise nothing changes.

So only the characters of an edit are new, and comments, spacing and line ends
are the file's own. A node that an edit does not touch keeps its identity, so a
caller can hold on to it across edits.

### Prior art

Keeping the identity of what an edit leaves alone is from incremental parsing:
Tim A. Wagner and Susan L. Graham, "Incremental Analysis of Real Programming
Languages", PLDI 1997, <https://doi.org/10.1145/258915.258920>. This does not
parse incrementally: it reads the whole text again and matches the two trees.

### Where it is

- `Sources/CodeDOM/CodeEditor.swift`: `CodeEditor`, `NodeID`, `TextSplice`
- `Sources/CodeDOM/CodeSpans.swift`
- `Sources/CodeDOM/StructureEditor.swift`: `StructureEditor`
- `Sources/SwiftSyntaxDOM/SwiftSyntaxEditor.swift`: `SwiftSyntaxEditor`
- `Tests/CodeDOMTests/CodeEditorTests.swift`

### Measured

Reading again is what it costs. The reader takes 1.45 ms for a Lisp file at the
median and 0.25 s for the largest in the engine, 2 MB, on an Apple silicon Mac;
`tools/codedom-bench` measures it. The editor was not compared with an
incremental one.

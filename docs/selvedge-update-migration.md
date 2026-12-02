# Selvedge's replace call, moved to `XQueryUpdate`

cl plan-0516, decision 848. This note is for whoever moves Selvedge's writes onto
this port. David makes the Selvedge change himself. Nothing in this repository
calls Selvedge.

## What Selvedge does now

Selvedge evaluates one updating form, `replace value of node L with E`. Its
`<assign>` and a binding's write (`src/scxml.js`) and the inspector field
(`src/shell.js`) send it through fontoxpath's two calls: evaluate to a pending
update list, then apply it to the live document. `src/scxml.js` builds the query
text by interpolation:

```js
`replace value of node ${location} with string(${expr})`
```

`src/shell.js` already passes its value as the external variable `$value`.
(This is cl plan-0477 F5, read from Selvedge's tree without changing it.)

## The Swift call

```swift
// once per binding: the location is the host's own path, never data
let update = try XQueryUpdate.replacingValue(at: location)

// per write: the value is ALWAYS $value, bound as an external variable
let list = try update.replaceValue(in: liveDocument, with: text)
// inspect list.primitives here if you need to; nothing is edited yet
try list.apply()   // all or nothing
```

- `liveDocument` is the document node of a `PieceDocument`, made with
  `PieceDocument.editable(tree)`. Set its URI when you open it:
  `liveDocument.document.documentURI = url.absoluteString`. `editable` keeps
  the URI of a tree that already has one. `fn:document-uri` and `fn:base-uri`
  read it (plan-0516, decision 847).
- The value never becomes query text. An apostrophe, `}`, `<` or a quote in it
  reaches the document as characters.
- `apply()` refuses (`XUDY0017`) two writes to one node in one list. It also
  refuses a target that is in no live document, and any call made while an
  evaluation is still reading the document. After a refusal every document is
  as it was before the call.
- An `<assign>` whose `expr` is an expression, not text, still needs no
  interpolation: compile `replace value of node (LOCATION) with string(EXPR)`
  with `XQueryUpdate(text, externalVariables: [...])` and bind each datum the
  expression reads as an external variable. Do this once per binding, not once
  per write.
- Untyped only (decision 796): `xml:id` is an ID by its name, and nothing else
  carries a type.
- Lists are made in skip mode unless the host sets
  `XQueryStaticContext.revalidation` (plan-0520, decision 861). The device has
  no channel to CL, so a strict or lax list is not received: `apply(handed:)`
  and `apply()` refuse it by name, `xquf-owed-unreceived`, before any edit
  (plan-0529, decision 865), until the scene runtime's sync carries what it
  owes to CL and back. Keep Selvedge's modules in skip mode.

`copy … modify … return` and `… transform with { … }` now evaluate too
(plan-0516). They edit fresh copies only, never the live document. Insert,
delete, `replace node` and rename are still refused by name.

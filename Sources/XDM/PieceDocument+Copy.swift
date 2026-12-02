// cl plan-0516 (decision 846): the copy an XQuery Update copy modify
// expression makes (XQUF 3.0 §5.6 Step 1) — `A new copy is made of $node
// and all nodes that have $node as an ancestor … The parent property of the
// copy of $node is set to empty' — as a piece document the pending update
// list's apply can edit.

extension PieceDocument {
    /// A COPY of NODE — a document, element, attribute, text, comment or
    /// processing instruction — in a FRESH piece document, every node a new
    /// identity. A document is copied as the document node; any other node
    /// is copied under it and then DETACHED, a record whose parent is none
    /// (the state a deletion leaves, which §4.8 keeps readable), so the
    /// copy is parentless. An attribute is copied onto a holder element
    /// that is detached in its turn. The copy's namespaces are as
    /// PRESERVINGNAMESPACES says (copy-namespaces preserve or no-preserve);
    /// no ID or IDREFS property is carried (an attribute named xml:id is an
    /// ID by its name). The document is marked a fresh copy
    /// (`withEditsToFreshCopies') and is in edit mode. Nil for a namespace
    /// node, which no piece document holds, and for an empty text node.
    public static func freshCopy(of node: any XDMNode, preservingNamespaces: Bool = true) -> PieceNode? {
        let builder = PieceBuilder()
        let document = builder.document
        document.isFreshCopy = true
        switch node.nodeKind {
        case .namespace:
            return nil
        case .document:
            for child in node.children {
                let before = builder.openLastChild
                builder.appendCopy(of: child, preservingNamespaces: preservingNamespaces)
                let after = builder.openLastChild
                if after != before, preservingNamespaces {
                    document.carryNamespaces(into: Int(after), from: child, under: document.root)
                }
            }
            document.enterEditMode()
            return document.root
        case .attribute:
            builder.startElement(QName(localName: "holder"))
            builder.addAttribute(node.nodeName ?? QName(localName: ""), node.stringValue)
            builder.endElement()
            document.enterEditMode()
            let holder = Int(document.firstChildren[0])
            let attribute = holder + 1
            document.setChildren(0, [])
            document.detach(holder)
            document.parents[attribute] = -1
            document.noteCard(0)
            document.edited()
            return document.node(at: attribute)
        case .element, .text, .comment, .processingInstruction:
            builder.appendCopy(of: node, preservingNamespaces: preservingNamespaces)
            // an empty text node is no node a builder keeps
            guard document.firstChildren[0] != -1 else { return nil }
            let record = Int(document.firstChildren[0])
            if node.nodeKind == .element, preservingNamespaces {
                document.carryNamespaces(into: record, from: node, under: document.root)
            }
            document.enterEditMode()
            document.setChildren(0, [])
            document.detach(record)
            document.noteCard(0)
            document.edited()
            return document.node(at: record)
        }
    }
}

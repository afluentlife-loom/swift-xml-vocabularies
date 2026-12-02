<?xml version="1.0" encoding="UTF-8"?>
<!--
  src/schematron/include.xsl — Schematron stage 1 of 3: every sch:include,
  and every sch:extends that names a document (@href), replaced by what it
  references. Nested references resolve against the document they sit in:
  each included element carries its own base URI as xml:base (the XInclude
  1.1 §4.7.5 fixup the conformance suite's *-baseuri-fixup cases cite).
  A reference cycle is a schema error; a nested reference is not.

  Language fixup (2025, proposal #35 — the XInclude 1.1 rule, as for the
  base URI): an included element whose in-scope language differs from that
  of the place it is included into carries its own as xml:lang — '' when it
  had none — so a fragment keeps the language its document gave it.
-->
<xsl:stylesheet version="3.0"
    xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
    xmlns:xs="http://www.w3.org/2001/XMLSchema"
    xmlns:sch="http://purl.oclc.org/dsdl/schematron"
    xmlns:schx="urn:x-cl-xml-vocabularies:schematron"
    exclude-result-prefixes="xs schx">

  <xsl:mode on-no-match="shallow-copy"/>

  <!-- the in-scope language of N: its nearest xml:lang, '' when none -->
  <xsl:function name="schx:lang" as="xs:string">
    <xsl:param name="n" as="node()"/>
    <xsl:sequence select="string(($n/ancestor-or-self::*/@xml:lang)[last()])"/>
  </xsl:function>

  <xsl:mode name="included" on-no-match="shallow-copy"/>

  <!-- The element a reference names: the document element, or the element
       whose @id is the fragment identifier. -->
  <xsl:function name="schx:target" as="element()">
    <xsl:param name="uri" as="xs:string"/>
    <xsl:variable name="doc" select="doc(substring-before($uri || '#', '#'))"/>
    <xsl:variable name="fragment" select="substring-after($uri, '#')"/>
    <xsl:variable name="found"
        select="if ($fragment) then ($doc//*[@id = $fragment])[1] else $doc/*"/>
    <xsl:sequence select="if (exists($found)) then $found
                          else error(xs:QName('schx:SCHX0001'), 'no element at ' || $uri)"/>
  </xsl:function>

  <!-- the schema's own base URI survives the stage boundary too -->
  <xsl:template match="/*">
    <xsl:copy>
      <xsl:attribute name="xml:base" select="base-uri(.)"/>
      <xsl:apply-templates select="@* except @xml:base, node()"/>
    </xsl:copy>
  </xsl:template>

  <xsl:template match="sch:include | sch:extends[@href]">
    <xsl:param name="seen" as="xs:string*" tunnel="yes" select="()"/>
    <xsl:variable name="uri" select="string(resolve-uri(@href, base-uri(.)))"/>
    <xsl:if test="$uri = $seen">
      <xsl:sequence select="error(xs:QName('schx:SCHX0002'), 'reference cycle through ' || $uri)"/>
    </xsl:if>
    <xsl:variable name="target" select="schx:target($uri)"/>
    <!-- include: the element itself; extends: the referenced rule's content -->
    <xsl:apply-templates select="if (self::sch:include) then $target else $target/node()" mode="included">
      <xsl:with-param name="seen" select="($seen, $uri)" tunnel="yes"/>
      <xsl:with-param name="context-lang" select="schx:lang(..)" tunnel="yes"/>
    </xsl:apply-templates>
  </xsl:template>

  <!-- a reference inside referenced content resolves in its turn -->
  <xsl:template match="sch:include | sch:extends[@href]" mode="included">
    <xsl:apply-templates select="."/>
  </xsl:template>

  <xsl:template match="*" mode="included">
    <xsl:param name="context-lang" as="xs:string" tunnel="yes" select="''"/>
    <xsl:copy>
      <xsl:attribute name="xml:base" select="base-uri(.)"/>
      <xsl:if test="not(@xml:lang) and schx:lang(.) ne $context-lang">
        <xsl:attribute name="xml:lang" select="schx:lang(.)"/>
      </xsl:if>
      <xsl:apply-templates select="@* except @xml:base, node()"/>
    </xsl:copy>
  </xsl:template>

</xsl:stylesheet>

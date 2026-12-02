<?xml version="1.0" encoding="UTF-8"?>
<!--
  src/schematron/compile.xsl — Schematron stage 3 of 3: an expanded schema
  (no includes, no abstract patterns or rules) compiled to an XSLT 3.0
  stylesheet whose output is SVRL.

  THE SHAPE OF THE OUTPUT.
  - Each ACTIVE pattern is a mode. The instance (or, with @documents, each
    subordinate document) is walked in it once: every element's attributes
    and children are visited, and a node takes the FIRST rule whose context
    matches it — rule templates get descending priorities in document
    order, so XSLT's conflict resolution is Schematron's rule order.
  - Variables. A rule's lets are local to its template. Every other let —
    the schema's, the active phase's, each active pattern's — is evaluated
    at the instance root, which is XSLT's global context, so they are
    global variables. That is also what lets a rule context (a match
    pattern) refer to them. The active phase's lets OVERRIDE the schema's
    (let-scope-phase-01); any other two lets with one name — in one scope,
    or a pattern's against any global — are a schema error
    (let-name-collision-error-01..06).
  - A let with content binds the nodes themselves, not a document node
    wrapping them (the suite's 2023 "don't expect wrapped element content").
  - An undefined variable, a malformed query: the ENGINE refuses the
    generated stylesheet, and that refusal is the schema error.
  - Foreign xsl:key / xsl:function children of the schema are copied as
    declarations; xsl:* inside message content (e.g. xsl:copy-of in a
    property) is copied as an instruction.

  2025 constructs (src/schematron/deltas.xml names each with its evidence):
  - group: a pattern whose rules do NOT act as if-then-else — a rule
    template ends in xsl:next-match instead of descending, so every rule
    that matches a node fires, in rule order, and the walk still happens
    once (reported as svrl:active-group).
  - schema-level param: an xsl:param, so a value passed at validation time
    overrides the schema's (proposal #34).
  - phase/@when: the phase's patterns run only when it is true of the
    instance; phase/@from: they start from the nodes it selects, not /.
  - rule/@visit-each: when its value is non-empty, each item in turn is the
    context of the rule's assertions; lets stay at the rule's context, and
    the location reported is the rule context's.
  - subject (#55): where an assertion's location POINTS — never what is
    validated. Evaluated at the rule's context; assert/report @subject over
    rule/@subject over the context itself.
  - language (#35): a message's svrl:text carries the IN-SCOPE xml:lang of
    the assert, report, diagnostic or property it comes from.
  - severity, rule/title (fired-rule/@name), pattern and group @role,
    diagnostic/@role, schematronEdition and fired-rule/@document reach SVRL.

  Parameter: phase — '' or '#DEFAULT' (the schema's defaultPhase, else
  #ALL), '#ALL', or a phase id.
-->
<xsl:stylesheet version="3.0"
    xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
    xmlns:gen="urn:x-cl-xml-vocabularies:schematron-alias"
    xmlns:xs="http://www.w3.org/2001/XMLSchema"
    xmlns:sch="http://purl.oclc.org/dsdl/schematron"
    xmlns:svrl="http://purl.oclc.org/dsdl/svrl"
    xmlns:schx="urn:x-cl-xml-vocabularies:schematron"
    exclude-result-prefixes="xs sch schx">

  <xsl:namespace-alias stylesheet-prefix="gen" result-prefix="xsl"/>

  <xsl:param name="phase" as="xs:string" select="''"/>

  <!-- an XPath string literal whose value is S -->
  <xsl:function name="schx:literal" as="xs:string">
    <xsl:param name="s" as="xs:string"/>
    <xsl:sequence select="&quot;'&quot; || replace($s, &quot;'&quot;, &quot;''&quot;) || &quot;'&quot;"/>
  </xsl:function>

  <xsl:function name="schx:mode" as="xs:string">
    <xsl:param name="pattern" as="element()"/>
    <!-- an NCName: the generated stylesheet declares no prefix for it -->
    <xsl:sequence select="'schx-p' || count($pattern/(preceding-sibling::sch:pattern | preceding-sibling::sch:group))"/>
  </xsl:function>

  <xsl:template match="/sch:schema">
    <xsl:variable name="phase-id" as="xs:string"
        select="if ($phase = ('', '#DEFAULT')) then (@defaultPhase, '#ALL')[1] else $phase"/>
    <xsl:variable name="the-phase" select="sch:phase[@id = $phase-id]"/>
    <xsl:if test="$phase-id ne '#ALL' and empty($the-phase)">
      <xsl:sequence select="error(xs:QName('schx:SCHX0005'), 'no phase ' || $phase-id)"/>
    </xsl:if>
    <xsl:variable name="active" as="element()*"
        select="if ($phase-id = '#ALL') then (sch:pattern | sch:group)
                else (sch:pattern | sch:group)[@id = $the-phase/sch:active/@pattern]"/>
    <xsl:for-each select="sch:let | $the-phase/sch:let">
      <xsl:if test="../sch:let[@name = current()/@name] except .">
        <xsl:sequence select="error(xs:QName('schx:SCHX0006'), 'variable defined twice: ' || @name)"/>
      </xsl:if>
    </xsl:for-each>
    <xsl:variable name="globals"
        select="sch:param, sch:let[not(@name = $the-phase/sch:let/@name)], $the-phase/sch:let, $active/sch:let"/>
    <xsl:for-each-group select="$globals" group-by="@name">
      <xsl:if test="count(current-group()) gt 1">
        <xsl:sequence select="error(xs:QName('schx:SCHX0006'), 'variable defined twice: ' || current-grouping-key())"/>
      </xsl:if>
    </xsl:for-each-group>
    <xsl:for-each select="$active/sch:rule">
      <xsl:for-each-group select="sch:let" group-by="@name">
        <xsl:if test="count(current-group()) gt 1">
          <xsl:sequence select="error(xs:QName('schx:SCHX0006'), 'variable defined twice in a rule: ' || current-grouping-key())"/>
        </xsl:if>
      </xsl:for-each-group>
    </xsl:for-each>

    <gen:stylesheet version="3.0">
      <xsl:for-each select="sch:ns">
        <xsl:namespace name="{@prefix}" select="string(@uri)"/>
      </xsl:for-each>
      <xsl:namespace name="schx" select="'urn:x-cl-xml-vocabularies:schematron'"/>
      <xsl:copy-of select="xsl:key | xsl:function"/>
      <xsl:apply-templates select="$globals" mode="let"/>

      <gen:template match="/">
        <svrl:schematron-output>
          <xsl:if test="sch:title">
            <gen:attribute name="title" select="{schx:literal(normalize-space(sch:title))}"/>
          </xsl:if>
          <xsl:if test="$phase-id ne '#ALL'">
            <gen:attribute name="phase" select="{schx:literal($phase-id)}"/>
          </xsl:if>
          <xsl:for-each select="@schemaVersion, @schematronEdition">
            <gen:attribute name="{local-name()}" select="{schx:literal(.)}"/>
          </xsl:for-each>
          <xsl:for-each select="sch:ns">
            <svrl:ns-prefix-in-attribute-values uri="{@uri}" prefix="{@prefix}"/>
          </xsl:for-each>
          <xsl:variable name="runs">
            <xsl:for-each select="$active">
              <xsl:element name="{if (self::sch:group) then 'svrl:active-group' else 'svrl:active-pattern'}"
                  namespace="http://purl.oclc.org/dsdl/svrl">
                <xsl:for-each select="@id, @documents, @role">
                  <gen:attribute name="{local-name()}" select="{schx:literal(.)}"/>
                </xsl:for-each>
                <xsl:for-each select="sch:title">
                  <gen:attribute name="name" select="{schx:literal(normalize-space(.))}"/>
                </xsl:for-each>
              </xsl:element>
              <gen:apply-templates mode="{schx:mode(.)}"
                  select="{if (@documents) then 'document((' || @documents || '))'
                           else if ($the-phase/@from) then '(' || $the-phase/@from || ')'
                           else '/'}"/>
            </xsl:for-each>
          </xsl:variable>
          <xsl:choose>
            <xsl:when test="$the-phase/@when">
              <gen:if test="{$the-phase/@when}"><xsl:sequence select="$runs"/></gen:if>
            </xsl:when>
            <xsl:otherwise><xsl:sequence select="$runs"/></xsl:otherwise>
          </xsl:choose>
        </svrl:schematron-output>
      </gen:template>

      <xsl:apply-templates select="$active"/>
    </gen:stylesheet>
  </xsl:template>

  <!-- ==== variables ==== -->

  <xsl:template match="sch:param" mode="let">
    <gen:param name="{@name}" select="{@value}"/>
  </xsl:template>

  <xsl:template match="sch:let[@value]" mode="let">
    <gen:variable name="{@name}" select="{@value}">
      <xsl:copy-of select="@as"/>
    </gen:variable>
  </xsl:template>

  <xsl:template match="sch:let" mode="let">
    <gen:variable name="{@name}" as="{(@as, 'node()*')[1]}">
      <xsl:copy-of select="node()"/>
    </gen:variable>
  </xsl:template>

  <!-- ==== patterns and rules ==== -->

  <xsl:template match="sch:pattern | sch:group">
    <xsl:variable name="mode" select="schx:mode(.)"/>
    <!-- the walk: elements and the document node pass on to attributes
         and children; nothing else does anything -->
    <gen:template match="document-node() | *" mode="{$mode}" priority="-1000">
      <gen:apply-templates select="@* | node()" mode="{$mode}"/>
    </gen:template>
    <gen:template match="@* | node()" mode="{$mode}" priority="-2000"/>
    <xsl:apply-templates select="sch:rule">
      <xsl:with-param name="mode" select="$mode"/>
    </xsl:apply-templates>
  </xsl:template>

  <xsl:template match="sch:rule">
    <xsl:param name="mode" as="xs:string"/>
    <gen:template match="{@context}" mode="{$mode}"
        priority="{count(following-sibling::sch:rule) + 1}">
      <xsl:apply-templates select="sch:let" mode="let"/>
      <gen:variable name="schx:context" select="."/>
      <gen:variable name="schx:location" select="path()"/>
      <svrl:fired-rule>
        <gen:attribute name="context" select="{schx:literal(@context)}"/>
        <xsl:for-each select="@id, @role, @flag, @visit-each">
          <gen:attribute name="{local-name()}" select="{schx:literal(.)}"/>
        </xsl:for-each>
        <xsl:for-each select="sch:title">
          <gen:attribute name="name" select="{schx:literal(normalize-space(.))}"/>
        </xsl:for-each>
        <gen:if test="exists(document-uri(root()))">
          <gen:attribute name="document" select="document-uri(root())"/>
        </gen:if>
      </svrl:fired-rule>
      <xsl:choose>
        <xsl:when test="@visit-each">
          <gen:for-each select="{'let $schx:items := (' || @visit-each || ') return if (empty($schx:items)) then . else $schx:items'}">
            <xsl:apply-templates select="sch:assert | sch:report"/>
          </gen:for-each>
        </xsl:when>
        <xsl:otherwise>
          <xsl:apply-templates select="sch:assert | sch:report"/>
        </xsl:otherwise>
      </xsl:choose>
      <xsl:choose>
        <!-- a group: every matching rule fires; the lowest-priority match is the walk -->
        <xsl:when test="parent::sch:group"><gen:next-match/></xsl:when>
        <xsl:otherwise><gen:apply-templates select="@* | node()" mode="{$mode}"/></xsl:otherwise>
      </xsl:choose>
    </gen:template>
  </xsl:template>

  <xsl:template match="sch:assert | sch:report">
    <gen:if test="{if (self::sch:assert) then 'not((' || @test || '))' else '(' || @test || ')'}">
      <xsl:element name="{if (self::sch:assert) then 'svrl:failed-assert' else 'svrl:successful-report'}"
          namespace="http://purl.oclc.org/dsdl/svrl">
        <gen:attribute name="test" select="{schx:literal(@test)}"/>
        <xsl:variable name="subject" select="(@subject, parent::sch:rule/@subject)[1]"/>
        <gen:attribute name="location"
            select="{if ($subject) then '(path(($schx:context ! (' || $subject || '))[1]), $schx:location)[1]'
                     else '$schx:location'}"/>
        <xsl:for-each select="@id, @role, @flag, @severity">
          <gen:attribute name="{local-name()}" select="{schx:literal(.)}"/>
        </xsl:for-each>
        <xsl:variable name="schema" select="/sch:schema"/>
        <xsl:for-each select="tokenize(@diagnostics)">
          <xsl:variable name="d" select="$schema/sch:diagnostics/sch:diagnostic[@id = current()]"/>
          <xsl:if test="empty($d)">
            <xsl:sequence select="error(xs:QName('schx:SCHX0007'), 'no diagnostic ' || .)"/>
          </xsl:if>
          <svrl:diagnostic-reference diagnostic="{.}">
            <xsl:for-each select="$d/@role">
              <gen:attribute name="role" select="{schx:literal(.)}"/>
            </xsl:for-each>
            <svrl:text><xsl:call-template name="schx:lang-of"><xsl:with-param name="n" select="$d"/></xsl:call-template><xsl:copy-of select="$d/(@xml:space, @see, @icon, @fpi)"/><xsl:apply-templates select="$d/node()" mode="text"/></svrl:text>
          </svrl:diagnostic-reference>
        </xsl:for-each>
        <xsl:for-each select="tokenize(@properties)">
          <xsl:variable name="p" select="$schema/sch:properties/sch:property[@id = current()]"/>
          <xsl:if test="empty($p)">
            <xsl:sequence select="error(xs:QName('schx:SCHX0007'), 'no property ' || .)"/>
          </xsl:if>
          <svrl:property-reference property="{.}">
            <xsl:for-each select="$p/@role, $p/@scheme">
              <gen:attribute name="{local-name()}" select="{schx:literal(.)}"/>
            </xsl:for-each>
            <svrl:text><xsl:call-template name="schx:lang-of"><xsl:with-param name="n" select="$p"/></xsl:call-template><xsl:copy-of select="$p/(@xml:space, @see, @icon, @fpi)"/><xsl:apply-templates select="$p/node()" mode="text"/></svrl:text>
          </svrl:property-reference>
        </xsl:for-each>
        <svrl:text><xsl:call-template name="schx:lang-of"><xsl:with-param name="n" select="."/></xsl:call-template><xsl:copy-of select="@xml:space, @see, @icon, @fpi"/><xsl:apply-templates select="node()" mode="text"/></svrl:text>
      </xsl:element>
    </gen:if>
  </xsl:template>

  <!-- the in-scope language of N, as an xml:lang on the element being built -->
  <xsl:template name="schx:lang-of">
    <xsl:param name="n" as="element()"/>
    <xsl:for-each select="($n/ancestor-or-self::*/@xml:lang)[last()][. != '']">
      <xsl:attribute name="xml:lang" select="."/>
    </xsl:for-each>
  </xsl:template>

  <!-- ==== message content ==== -->

  <xsl:template match="text()" mode="text">
    <gen:text><xsl:value-of select="."/></gen:text>
  </xsl:template>

  <!-- name: the context's name; with @path, the conformance suite's reading
       (svrl-name-path-01, citing 2016 5.4.6 and Annex C clause 4) is the
       VALUE the path selects, not its name. -->
  <xsl:template match="sch:name" mode="text">
    <gen:value-of select="{if (@path) then @path else 'name()'}"/>
  </xsl:template>

  <xsl:template match="sch:value-of" mode="text">
    <gen:value-of select="{@select}"/>
  </xsl:template>

  <xsl:template match="sch:emph | sch:dir | sch:span" mode="text">
    <xsl:apply-templates select="node()" mode="text"/>
  </xsl:template>

  <xsl:template match="xsl:*" mode="text">
    <xsl:copy-of select="."/>
  </xsl:template>

  <xsl:template match="*" mode="text">
    <xsl:copy>
      <xsl:copy-of select="@*"/>
      <xsl:apply-templates select="node()" mode="text"/>
    </xsl:copy>
  </xsl:template>

  <xsl:template match="comment() | processing-instruction()" mode="text"/>

</xsl:stylesheet>

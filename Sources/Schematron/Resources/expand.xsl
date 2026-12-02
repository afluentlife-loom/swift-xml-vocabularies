<?xml version="1.0" encoding="UTF-8"?>
<!--
  src/schematron/expand.xsl — Schematron stage 2 of 3: abstract patterns
  instantiated, abstract rules inlined, both then dropped. Content moved by
  either keeps its language: where its in-scope xml:lang differs from the
  place it lands, it carries it (2025, proposal #35).

  instantiate: a pattern with @is-a becomes a copy of the abstract pattern
  it names, each sch:param's $name replaced by its value in every attribute
  (the query expressions); longest names first, so $ab is not read as $a.
  extends: sch:extends/@rule is replaced by the content of the abstract rule
  with that id — in the same pattern, or in an sch:rules group — which may
  itself extend others. An id naming no such rule is a schema error.
-->
<xsl:stylesheet version="3.0"
    xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
    xmlns:xs="http://www.w3.org/2001/XMLSchema"
    xmlns:sch="http://purl.oclc.org/dsdl/schematron"
    xmlns:schx="urn:x-cl-xml-vocabularies:schematron"
    exclude-result-prefixes="xs schx">

  <xsl:mode name="instantiate" on-no-match="shallow-copy"/>
  <xsl:mode name="extends" on-no-match="shallow-copy"/>

  <!-- the in-scope language of N: its nearest xml:lang, '' when none -->
  <xsl:function name="schx:lang" as="xs:string">
    <xsl:param name="n" as="node()"/>
    <xsl:sequence select="string(($n/ancestor-or-self::*/@xml:lang)[last()])"/>
  </xsl:function>

  <!-- NODES carried to where CONTEXT stands, processed in MODE: each element
       whose language differs from CONTEXT's gets its own as xml:lang -->
  <xsl:template name="schx:carry">
    <xsl:param name="nodes" as="node()*"/>
    <xsl:param name="context" as="node()"/>
    <xsl:param name="mode" as="xs:string"/>
    <xsl:for-each select="$nodes">
      <xsl:choose>
        <xsl:when test="self::*[not(self::sch:extends)][not(@xml:lang)] and schx:lang(.) ne schx:lang($context)">
          <xsl:copy>
            <xsl:attribute name="xml:lang" select="schx:lang(.)"/>
            <xsl:choose>
              <xsl:when test="$mode = 'instantiate'"><xsl:apply-templates select="@* | node()" mode="instantiate"/></xsl:when>
              <xsl:otherwise><xsl:apply-templates select="@* | node()" mode="extends"/></xsl:otherwise>
            </xsl:choose>
          </xsl:copy>
        </xsl:when>
        <xsl:when test="$mode = 'instantiate'"><xsl:apply-templates select="." mode="instantiate"/></xsl:when>
        <xsl:otherwise><xsl:apply-templates select="." mode="extends"/></xsl:otherwise>
      </xsl:choose>
    </xsl:for-each>
  </xsl:template>

  <xsl:template match="/">
    <xsl:variable name="instantiated">
      <xsl:apply-templates mode="instantiate"/>
    </xsl:variable>
    <xsl:apply-templates select="$instantiated" mode="extends"/>
  </xsl:template>

  <!-- ==== instantiate ==== -->

  <xsl:key name="abstract-pattern" match="sch:pattern[@abstract = 'true'] | sch:group[@abstract = 'true']" use="@id"/>

  <xsl:template match="sch:pattern[@abstract = 'true'] | sch:group[@abstract = 'true']" mode="instantiate"/>

  <!-- 2025 (proposal #8): an abstract pattern may DECLARE its parameters.
       When it does, an instance may supply only declared ones, and must
       supply each declared without a value; a declared value is the
       default (this implementation's reading — the thread leaves defaults
       open). -->
  <xsl:template match="sch:pattern[@is-a] | sch:group[@is-a]" mode="instantiate">
    <xsl:variable name="abstract" select="key('abstract-pattern', @is-a)"/>
    <xsl:if test="empty($abstract)">
      <xsl:sequence select="error(xs:QName('schx:SCHX0003'), 'is-a names no abstract pattern: ' || @is-a)"/>
    </xsl:if>
    <xsl:variable name="declared" select="$abstract/sch:param"/>
    <xsl:variable name="given" select="sch:param"/>
    <xsl:if test="exists($declared)">
      <xsl:for-each select="$given[not(@name = $declared/@name)]">
        <xsl:sequence select="error(xs:QName('schx:SCHX0008'), 'parameter not declared by ' || ../@is-a || ': ' || @name)"/>
      </xsl:for-each>
      <xsl:for-each select="$declared[not(@value)][not(@name = $given/@name)]">
        <xsl:sequence select="error(xs:QName('schx:SCHX0009'), 'parameter required by ' || ../@id || ' not supplied: ' || @name)"/>
      </xsl:for-each>
    </xsl:if>
    <xsl:variable name="params" as="element(sch:param)*">
      <xsl:perform-sort select="$given, $declared[@value][not(@name = $given/@name)]">
        <xsl:sort select="string-length(@name)" order="descending"/>
      </xsl:perform-sort>
    </xsl:variable>
    <xsl:copy>
      <xsl:copy-of select="@* except (@is-a, @abstract)"/>
      <xsl:call-template name="schx:carry">
        <xsl:with-param name="nodes" select="$abstract/node() except $declared"/>
        <xsl:with-param name="context" select="."/>
        <xsl:with-param name="mode" select="'instantiate'"/>
        <xsl:with-param name="params" select="$params" tunnel="yes"/>
      </xsl:call-template>
    </xsl:copy>
  </xsl:template>

  <xsl:template match="@*" mode="instantiate">
    <xsl:param name="params" as="element(sch:param)*" tunnel="yes" select="()"/>
    <xsl:attribute name="{name()}" namespace="{namespace-uri()}"
        select="fold-left($params, string(.), schx:substitute#2)"/>
  </xsl:template>

  <!-- $NAME, not followed by a name character, becomes the param's value -->
  <xsl:function name="schx:substitute" as="xs:string">
    <xsl:param name="text" as="xs:string"/>
    <xsl:param name="param" as="element(sch:param)"/>
    <xsl:variable name="name" select="replace($param/@name, '([.\-])', '\\$1')"/>
    <xsl:variable name="value" select="replace($param/@value, '([\\$])', '\\$1')"/>
    <xsl:sequence select="replace($text, '\$' || $name || '([^\c]|$)', $value || '$1')"/>
  </xsl:function>

  <!-- ==== extends ==== -->

  <xsl:template match="sch:rule[@abstract = 'true'] | sch:rules" mode="extends"/>

  <xsl:template match="sch:extends[@rule]" mode="extends">
    <xsl:param name="chain" as="xs:string*" tunnel="yes" select="()"/>
    <xsl:variable name="id" select="string(@rule)"/>
    <xsl:variable name="abstract"
        select="(ancestor::*[self::sch:pattern or self::sch:group][1]/sch:rule[@abstract = 'true'][@id = $id],
                 /sch:schema/sch:rules/sch:rule[@id = $id])[1]"/>
    <xsl:if test="empty($abstract)">
      <xsl:sequence select="error(xs:QName('schx:SCHX0004'),
                                  'extends names no abstract rule in its pattern: ' || $id)"/>
    </xsl:if>
    <xsl:if test="$id = $chain">
      <xsl:sequence select="error(xs:QName('schx:SCHX0002'), 'extends cycle through ' || $id)"/>
    </xsl:if>
    <xsl:call-template name="schx:carry">
      <xsl:with-param name="nodes" select="$abstract/node()"/>
      <xsl:with-param name="context" select="."/>
      <xsl:with-param name="mode" select="'extends'"/>
      <xsl:with-param name="chain" select="($chain, $id)" tunnel="yes"/>
    </xsl:call-template>
  </xsl:template>

</xsl:stylesheet>

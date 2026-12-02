<?xml version="1.0" encoding="UTF-8"?>
<!--
  Benchmarks/workload/outline.xsl - the real-workload benchmark's
  stylesheet, over the document make-workload.swift writes.

  An "outline fix" of the kind a person maintaining a long manual
  writes: copy the package through, and on the way normalise heading
  styles, renumber list runs, embolden schedule headings and drop
  editing debris. It is written to exercise what such stylesheets
  actually lean on - many small templates over an identity copy,
  xsl:for-each-group (starting-with and adjacent), an xsl:function
  called from match patterns, xsl:copy / xsl:copy-of, positional
  predicates, and one predicate that is quadratic in the stylesheet
  rather than in the engine (see Benchmarks/README.md).
-->
<xsl:stylesheet version="3.0"
    xmlns:xsl="http://www.w3.org/1999/XSL/Transform"
    xmlns:xs="http://www.w3.org/2001/XMLSchema"
    xmlns:pkg="http://schemas.microsoft.com/office/2006/xmlPackage"
    xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"
    xmlns:dc="http://purl.org/dc/elements/1.1/"
    xmlns:f="urn:x-workload:functions"
    exclude-result-prefixes="xs f">

  <xsl:output method="xml" encoding="UTF-8" standalone="yes"/>

  <!-- The outline level a paragraph's style gives it; 0 for body text. -->
  <xsl:function name="f:level" as="xs:integer">
    <xsl:param name="p" as="element()"/>
    <xsl:variable name="style" select="string($p/w:pPr/w:pStyle/@w:val)"/>
    <xsl:sequence select="
        if (starts-with($style, 'Heading')) then xs:integer(substring-after($style, 'Heading'))
        else if ($style = 'ScheduleHeading') then 1
        else 0"/>
  </xsl:function>

  <!-- 1. Identity. -->
  <xsl:template match="@* | node()">
    <xsl:copy>
      <xsl:apply-templates select="@* | node()"/>
    </xsl:copy>
  </xsl:template>

  <!-- 2. The body: grouped by top-level heading, and within each group,
       adjacent numbered paragraphs share the first one's list. -->
  <xsl:template match="w:body">
    <xsl:copy>
      <xsl:for-each-group select="*" group-starting-with="w:p[f:level(.) = 1]">
        <xsl:for-each-group select="current-group()"
                            group-adjacent="exists(self::w:p/w:pPr/w:numPr)">
          <xsl:apply-templates select="current-group()">
            <xsl:with-param name="list" tunnel="yes"
                select="if (current-grouping-key())
                        then string(current-group()[1]/w:pPr/w:numPr/w:numId/@w:val)
                        else ''"/>
          </xsl:apply-templates>
        </xsl:for-each-group>
      </xsl:for-each-group>
    </xsl:copy>
  </xsl:template>

  <!-- 3. A list run takes its first member's numbering. -->
  <xsl:template match="w:numPr/w:numId">
    <xsl:param name="list" tunnel="yes" select="''"/>
    <w:numId w:val="{if ($list) then $list else @w:val}"/>
  </xsl:template>

  <!-- 4-6. Heading styles: schedule headings become Heading1; a level
       2 or 3 heading keeps with the paragraph after it. -->
  <xsl:template match="w:pStyle[@w:val = 'ScheduleHeading']">
    <w:pStyle w:val="Heading1"/>
  </xsl:template>
  <xsl:template match="w:p[f:level(.) = 2]/w:pPr | w:p[f:level(.) = 3]/w:pPr">
    <xsl:copy>
      <xsl:apply-templates select="@* | w:pStyle"/>
      <w:keepNext/>
      <xsl:apply-templates select="node() except (w:pStyle | w:keepNext)"/>
    </xsl:copy>
  </xsl:template>
  <xsl:template match="w:p[f:level(.) = 4]/w:pPr/w:pStyle">
    <w:pStyle w:val="Heading3"/>
  </xsl:template>

  <!-- 7. The long tail of one-off body styles folds into three. -->
  <xsl:template match="w:pStyle[starts-with(@w:val, 'Body')]">
    <xsl:variable name="n" select="xs:integer(substring-after(@w:val, 'Body'))"/>
    <xsl:choose>
      <xsl:when test="$n le 24"><w:pStyle w:val="Normal"/></xsl:when>
      <xsl:when test="$n le 48"><w:pStyle w:val="Note"/></xsl:when>
      <xsl:otherwise><w:pStyle w:val="ListParagraph"/></xsl:otherwise>
    </xsl:choose>
  </xsl:template>

  <!-- 8. Schedules 4 to 7 open with a bold run - except in the one
       paragraph near the end that the predicate excludes. The
       predicate re-reads the whole sibling list for every paragraph:
       quadratic, as written. -->
  <xsl:template priority="3"
      match="w:body/w:p[not(. = ../w:p[4646])]/w:r[1][matches(string(.), '^Schedule [4-7]')]">
    <xsl:copy>
      <xsl:apply-templates select="@*"/>
      <w:rPr><w:b/><xsl:apply-templates select="w:rPr/node() except w:rPr/w:b"/></w:rPr>
      <xsl:apply-templates select="node() except w:rPr"/>
    </xsl:copy>
  </xsl:template>

  <!-- 9-10. Schedules 8 and 9: the first two runs are italic. -->
  <xsl:template priority="2" match="w:body/w:p/w:r[matches(string(.), '^Schedule 9')]">
    <w:r><w:rPr><w:i/></w:rPr><xsl:copy-of select="w:t"/></w:r>
  </xsl:template>
  <xsl:template priority="2"
      match="w:body/w:p[matches(string(.), '^Schedule 8')]/(w:r[1] | w:r[2])">
    <w:r><w:rPr><w:i/></w:rPr><xsl:copy-of select="w:t"/></w:r>
  </xsl:template>

  <!-- 11. Four paragraphs near the end are named by position. -->
  <xsl:template priority="2"
      match="(w:p[4642] | w:p[4643] | w:p[4645] | w:p[4646])/w:pPr/w:pStyle">
    <w:pStyle w:val="Note"/>
  </xsl:template>

  <!-- 12-13. Tables: the header row's runs are bold; a table with no
       numbering inside is otherwise copied whole. -->
  <xsl:template match="w:tr[1]/w:tc/w:p/w:r/w:rPr">
    <xsl:copy><w:b/><xsl:apply-templates select="node() except w:b"/></xsl:copy>
  </xsl:template>
  <xsl:template match="w:tr[position() gt 1]">
    <xsl:copy-of select="."/>
  </xsl:template>

  <!-- 14-18. Editing debris: proofing marks, default language tags,
       zero spacing, and bookmarks Word made for its own references. -->
  <xsl:template match="w:proofErr"/>
  <xsl:template match="w:rPr/w:lang[@w:val = 'en-AU']"/>
  <xsl:template match="w:spacing[@w:before = '0'][@w:after = '120']">
    <w:spacing w:after="120"/>
  </xsl:template>
  <xsl:template match="w:bookmarkStart[starts-with(@w:name, '_Ref')]"/>
  <xsl:template match="w:bookmarkEnd"/>

  <!-- 19-21. Tabs-only runs, empty paragraphs, and trailing spaces. -->
  <xsl:template match="w:r[w:tab][not(w:t)]">
    <w:r><w:tab/></w:r>
  </xsl:template>
  <xsl:template match="w:body/w:p[not(w:r)][not(w:pPr/w:numPr)]">
    <w:p><w:pPr><w:pStyle w:val="Normal"/></w:pPr></w:p>
  </xsl:template>
  <xsl:template match="w:t[ends-with(., ' ')][not(../following-sibling::w:r)]/text()">
    <xsl:value-of select="replace(., '\s+$', '')"/>
  </xsl:template>

  <!-- 22-24. Styles part: headings keep with next, Note is italic,
       and every style's priority is reset. -->
  <xsl:template match="w:style[starts-with(@w:styleId, 'Heading')]/w:pPr[not(w:keepNext)]">
    <xsl:copy><w:keepNext/><xsl:apply-templates select="node()"/></xsl:copy>
  </xsl:template>
  <xsl:template match="w:style[@w:styleId = 'Note']/w:rPr">
    <xsl:copy><w:i/><xsl:apply-templates select="node()"/></xsl:copy>
  </xsl:template>
  <xsl:template match="w:style/w:uiPriority">
    <w:uiPriority w:val="{if (../@w:styleId = ('Normal', 'Note')) then 1 else 99}"/>
  </xsl:template>

  <!-- 25-26. Numbering: every level's indent on a 720 grid. -->
  <xsl:template match="w:lvl/w:pPr/w:ind">
    <w:ind w:left="{720 * (xs:integer(../../@w:ilvl) + 1)}" w:hanging="360"/>
  </xsl:template>
  <xsl:template match="w:lvl/w:lvlJc"/>

  <!-- 27-28. Package metadata: the title records the fix. -->
  <xsl:template match="dc:title">
    <xsl:copy><xsl:value-of select="concat(., ' (outline fixed)')"/></xsl:copy>
  </xsl:template>
  <xsl:template match="pkg:part/@pkg:padding"/>

  <!-- 29. Section properties are copied unchanged. -->
  <xsl:template match="w:sectPr">
    <xsl:choose>
      <xsl:when test="w:pgSz"><xsl:copy-of select="."/></xsl:when>
      <xsl:otherwise><xsl:next-match/></xsl:otherwise>
    </xsl:choose>
  </xsl:template>

</xsl:stylesheet>

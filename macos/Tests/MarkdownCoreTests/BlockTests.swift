import Foundation
import Testing
@testable import MarkdownCore

private func check(_ cases: [(String, String)], _ at: SourceLocation = #_sourceLocation) {
    for (a, b) in cases { let got = html(text(a)); #expect(got == text(b), "\(a.debugDescription)", sourceLocation: at) }
}

/// Written by ourselves from the description of CommonMark 0.31.2, one group for each of its chapters.
struct BlockTests {
    @Test func tabs() { check([
        ("→code→here", "<pre><code>code→here\n</code></pre>\n"),
        ("  →code", "<pre><code>code\n</code></pre>\n"),
        ("    a→a\n    ὐ→a", "<pre><code>a→a\nὐ→a\n</code></pre>\n"),
        ("- one\n\n→two", "<ul>\n<li>\n<p>one</p>\n<p>two</p>\n</li>\n</ul>\n"),
        ("- one\n\n→→two", "<ul>\n<li>\n<p>one</p>\n<pre><code>  two\n</code></pre>\n</li>\n</ul>\n"),
        (">→→one", "<blockquote>\n<pre><code>  one\n</code></pre>\n</blockquote>\n"),
        ("-→→one", "<ul>\n<li>\n<pre><code>  one\n</code></pre>\n</li>\n</ul>\n"),
        ("    one\n→two", "<pre><code>one\ntwo\n</code></pre>\n"),
        (" - a\n   - b\n→ - c", "<ul>\n<li>a\n<ul>\n<li>b\n<ul>\n<li>c</li>\n</ul>\n</li>\n</ul>\n</li>\n</ul>\n"),
        ("#→Title", "<h1>Title</h1>\n"),
        ("*→*→*→", "<hr />\n"),
    ]) }

    @Test func rules() { check([
        ("***\n---\n___", "<hr />\n<hr />\n<hr />\n"),
        ("+++", "<p>+++</p>\n"), ("===", "<p>===</p>\n"),
        ("--\n**\n__", "<p>--\n**\n__</p>\n"),
        (" ***\n  ***\n   ***", "<hr />\n<hr />\n<hr />\n"),
        ("    ***", "<pre><code>***\n</code></pre>\n"),
        ("Word\n    ***", "<p>Word\n***</p>\n"),
        ("_____________________", "<hr />\n"), (" - - -", "<hr />\n"), (" **  * ** * ** * **", "<hr />\n"), ("- - - -    ", "<hr />\n"),
        ("_ _ _ _ a\n\na------\n\n---a---", "<p>_ _ _ _ a</p>\n<p>a------</p>\n<p>---a---</p>\n"),
        (" *-*", "<p><em>-</em></p>\n"),
        ("- one\n***\n- two", "<ul>\n<li>one</li>\n</ul>\n<hr />\n<ul>\n<li>two</li>\n</ul>\n"),
        ("Word\n***\nmore", "<p>Word</p>\n<hr />\n<p>more</p>\n"),
        ("Word\n---\nmore", "<h2>Word</h2>\n<p>more</p>\n"),
        ("* A\n* * *\n* B", "<ul>\n<li>A</li>\n</ul>\n<hr />\n<ul>\n<li>B</li>\n</ul>\n"),
        ("- A\n- * * *", "<ul>\n<li>A</li>\n<li>\n<hr />\n</li>\n</ul>\n"),
    ]) }

    @Test func headingsWithSigns() { check([
        ("# a\n## a\n### a\n#### a\n##### a\n###### a", (1...6).map { "<h\($0)>a</h\($0)>\n" }.joined()),
        ("####### a", "<p>####### a</p>\n"),
        ("#5 bolt\n\n#tag", "<p>#5 bolt</p>\n<p>#tag</p>\n"),
        ("\\## a", "<p>## a</p>\n"),
        ("# a *b* \\*c\\*", "<h1>a <em>b</em> *c*</h1>\n"),
        ("#                  a          ", "<h1>a</h1>\n"),
        (" ### a\n  ## a\n   # a", "<h3>a</h3>\n<h2>a</h2>\n<h1>a</h1>\n"),
        ("    # a", "<pre><code># a\n</code></pre>\n"),
        ("a\n    # b", "<p>a\n# b</p>\n"),
        ("## a ##\n  ###   b    ###", "<h2>a</h2>\n<h3>b</h3>\n"),
        ("# a ##################################\n##### a ##", "<h1>a</h1>\n<h5>a</h5>\n"),
        ("### a ###     ", "<h3>a</h3>\n"), ("### a ### b", "<h3>a ### b</h3>\n"), ("# a#", "<h1>a#</h1>\n"),
        ("### a \\###\n## a #\\##\n# a \\#", "<h3>a ###</h3>\n<h2>a ###</h2>\n<h1>a #</h1>\n"),
        ("****\n## a\n****", "<hr />\n<h2>a</h2>\n<hr />\n"),
        ("Word\n# a\nmore", "<p>Word</p>\n<h1>a</h1>\n<p>more</p>\n"),
        ("## \n#\n### ###", "<h2></h2>\n<h1></h1>\n<h3></h3>\n"),
    ]) }

    @Test func headingsWithLines() { check([
        ("a *b*\n=========\n\na *b*\n---------", "<h1>a <em>b</em></h1>\n<h2>a <em>b</em></h2>\n"),
        ("a *b\nc*\n====", "<h1>a <em>b\nc</em></h1>\n"),
        ("  a *b\nc*→\n====", "<h1>a <em>b\nc</em></h1>\n"),
        ("a\n-------------------------\n\na\n=", "<h2>a</h2>\n<h1>a</h1>\n"),
        ("   a\n---\n\n  a\n-----\n\n  a\n  ===", "<h2>a</h2>\n<h2>a</h2>\n<h1>a</h1>\n"),
        ("    a\n    ---\n\n    a\n---", "<pre><code>a\n---\n\na\n</code></pre>\n<hr />\n"),
        ("a\n   ----      ", "<h2>a</h2>\n"), ("a\n    ---", "<p>a\n---</p>\n"),
        ("a\n= =\n\na\n--- -", "<p>a\n= =</p>\n<p>a</p>\n<hr />\n"),
        ("a  \n-----", "<h2>a</h2>\n"), ("a\\\n----", "<h2>a\\</h2>\n"),
        ("`a\n----\n`", "<h2>`a</h2>\n<p>`</p>\n"),
        ("> a\n---", "<blockquote>\n<p>a</p>\n</blockquote>\n<hr />\n"),
        ("> a\nb\n===", "<blockquote>\n<p>a\nb\n===</p>\n</blockquote>\n"),
        ("- a\n---", "<ul>\n<li>a</li>\n</ul>\n<hr />\n"),
        ("a\nb\n---", "<h2>a\nb</h2>\n"),
        ("\n====", "<p>====</p>\n"), ("---\n---", "<hr />\n<hr />\n"),
        ("- a\n-----", "<ul>\n<li>a</li>\n</ul>\n<hr />\n"),
        ("    a\n---", "<pre><code>a\n</code></pre>\n<hr />\n"),
        ("> a\n-----", "<blockquote>\n<p>a</p>\n</blockquote>\n<hr />\n"),
        ("\\> a\n------", "<h2>&gt; a</h2>\n"),
        ("a\n\nb\n---\nc", "<p>a</p>\n<h2>b</h2>\n<p>c</p>\n"),
        ("a\nb\n\\---\nc", "<p>a\nb\n---\nc</p>\n"),
    ]) }

    @Test func codeByIndentation() { check([
        ("    a simple\n      block", "<pre><code>a simple\n  block\n</code></pre>\n"),
        ("  - a\n\n    b", "<ul>\n<li>\n<p>a</p>\n<p>b</p>\n</li>\n</ul>\n"),
        ("1.  a\n\n    - b", "<ol>\n<li>\n<p>a</p>\n<ul>\n<li>b</li>\n</ul>\n</li>\n</ol>\n"),
        ("    <a/>\n    *hi*\n\n    - one", "<pre><code>&lt;a/&gt;\n*hi*\n\n- one\n</code></pre>\n"),
        ("    c1\n\n    c2\n  \n \n \n    c3", "<pre><code>c1\n\nc2\n\n\n\nc3\n</code></pre>\n"),
        ("    c1\n      \n      c2", "<pre><code>c1\n  \n  c2\n</code></pre>\n"),
        ("a\n    b", "<p>a\nb</p>\n"), ("    a\nb", "<pre><code>a\n</code></pre>\n<p>b</p>\n"),
        ("# H\n    a\nH\n------\n    a\n----", "<h1>H</h1>\n<pre><code>a\n</code></pre>\n<h2>H</h2>\n<pre><code>a\n</code></pre>\n<hr />\n"),
        ("        a\n    b", "<pre><code>    a\nb\n</code></pre>\n"),
        ("\n    \n    a\n    ", "<pre><code>a\n</code></pre>\n"),
        ("    a  ", "<pre><code>a  \n</code></pre>\n"),
    ]) }

    @Test func codeWithFences() { check([
        ("```\n<\n >\n```", "<pre><code>&lt;\n &gt;\n</code></pre>\n"),
        ("~~~\n<\n~~~", "<pre><code>&lt;\n</code></pre>\n"),
        ("``\na\n``", "<p><code>a</code></p>\n"),
        ("```\na\n~~~\n```", "<pre><code>a\n~~~\n</code></pre>\n"), ("~~~\na\n```\n~~~", "<pre><code>a\n```\n</code></pre>\n"),
        ("````\na\n```\n``````", "<pre><code>a\n```\n</code></pre>\n"), ("~~~~\na\n~~~\n~~~~", "<pre><code>a\n~~~\n</code></pre>\n"),
        ("```", "<pre><code></code></pre>\n"), ("`````\n\n```\na", "<pre><code>\n```\na\n</code></pre>\n"),
        ("> ```\n> a\n\nb", "<blockquote>\n<pre><code>a\n</code></pre>\n</blockquote>\n<p>b</p>\n"),
        ("```\n\n  \n```", "<pre><code>\n  \n</code></pre>\n"), ("```\n```", "<pre><code></code></pre>\n"),
        (" ```\n a\na\n```", "<pre><code>a\na\n</code></pre>\n"),
        ("  ```\na\n  a\na\n  ```", "<pre><code>a\na\na\n</code></pre>\n"),
        ("   ```\n   a\n    a\n  a\n   ```", "<pre><code>a\n a\na\n</code></pre>\n"),
        ("    ```\n    a\n    ```", "<pre><code>```\na\n```\n</code></pre>\n"),
        ("```\na\n  ```", "<pre><code>a\n</code></pre>\n"), ("   ```\na\n  ```", "<pre><code>a\n</code></pre>\n"), ("```\na\n    ```", "<pre><code>a\n    ```\n</code></pre>\n"),
        ("``` ```\na", "<p><code> </code>\na</p>\n"),
        ("~~~~~~\na\n~~~ ~~", "<pre><code>a\n~~~ ~~\n</code></pre>\n"),
        ("a\n```\nb\n```\nc", "<p>a</p>\n<pre><code>b\n</code></pre>\n<p>c</p>\n"),
        ("a\n---\n~~~\nb\n~~~\n# c", "<h2>a</h2>\n<pre><code>b\n</code></pre>\n<h1>c</h1>\n"),
        ("```ruby\ndef a(x)\nend\n```", "<pre><code class=\"language-ruby\">def a(x)\nend\n</code></pre>\n"),
        ("~~~~    ruby startline=3 $%@#$\nx\n~~~~~~~", "<pre><code class=\"language-ruby\">x\n</code></pre>\n"),
        ("````;\n````", "<pre><code class=\"language-;\"></code></pre>\n"),
        ("``` aa ```\nb", "<p><code>aa</code>\nb</p>\n"),
        ("~~~ aa ``` ~~~\nb\n~~~", "<pre><code class=\"language-aa\">b\n</code></pre>\n"),
        ("```\n``` a\n```", "<pre><code>``` a\n</code></pre>\n"),
        ("``` a\\+b&amp;c\n```", "<pre><code class=\"language-a+b&amp;c\"></code></pre>\n"),
    ]) }

    @Test func htmlBlocks() { check([
        ("<table><tr><td>\n<pre>\n**a**,\n\n_b_.\n</pre>\n</td></tr></table>", "<table><tr><td>\n<pre>\n**a**,\n<p><em>b</em>.\n</pre></p>\n</td></tr></table>\n"),
        (" <div>\n  *a*\n         <b><i>", " <div>\n  *a*\n         <b><i>\n"),
        ("</div>\n*a*", "</div>\n*a*\n"),
        ("<DIV CLASS=\"a\">\n\n*b*\n\n</DIV>", "<DIV CLASS=\"a\">\n<p><em>b</em></p>\n</DIV>\n"),
        ("<div id=\"a\"\n  class=\"b\">\n</div>", "<div id=\"a\"\n  class=\"b\">\n</div>\n"),
        ("<div>\n*a*\n\n*b*", "<div>\n*a*\n<p><em>b</em></p>\n"),
        ("<div *???-&&&-<---\n*a*", "<div *???-&&&-<---\n*a*\n"),
        ("<div></div>\n``` c\nint x;\n```", "<div></div>\n``` c\nint x;\n```\n"),
        ("<a href=\"b\">\n*c*\n</a>", "<a href=\"b\">\n*c*\n</a>\n"),
        ("<Warning>\n*a*\n</Warning>", "<Warning>\n*a*\n</Warning>\n"),
        ("</ins>\n*a*", "</ins>\n*a*\n"),
        ("<del>\n\n*a*\n\n</del>", "<del>\n<p><em>a</em></p>\n</del>\n"),
        ("<del>*a*</del>", "<p><del><em>a</em></del></p>\n"),
        ("<pre language=\"x\"><code>\na\n\nb :: c\n</code></pre>\nd", "<pre language=\"x\"><code>\na\n\nb :: c\n</code></pre>\n<p>d</p>\n"),
        ("<script type=\"x\">\n// a\n\nb();\n</script>\nc", "<script type=\"x\">\n// a\n\nb();\n</script>\n<p>c</p>\n"),
        ("<textarea>\n\n*a*\n\n_b_\n\n</textarea>", "<textarea>\n\n*a*\n\n_b_\n\n</textarea>\n"),
        ("<style\n  type=\"x\">\n\na", "<style\n  type=\"x\">\n\na\n"),
        ("> <div>\n> a\n\nb", "<blockquote>\n<div>\na\n</blockquote>\n<p>b</p>\n"),
        ("- <div>\n- a", "<ul>\n<li>\n<div>\n</li>\n<li>a</li>\n</ul>\n"),
        ("<style>p{}</style>\n*a*", "<style>p{}</style>\n<p><em>a</em></p>\n"),
        ("<!-- a -->*b*\n*c*", "<!-- a -->*b*\n<p><em>c</em></p>\n"),
        ("<script>\na\n</script>1. *b*", "<script>\na\n</script>1. *b*\n"),
        ("<!-- a\n\nb\n   c -->\nd", "<!-- a\n\nb\n   c -->\n<p>d</p>\n"),
        ("<?php\n\n  a\n\n?>\nb", "<?php\n\n  a\n\n?>\n<p>b</p>\n"),
        ("<!DOCTYPE html>", "<!DOCTYPE html>\n"),
        ("<![CDATA[\na\n\nb\n]]>\nc", "<![CDATA[\na\n\nb\n]]>\n<p>c</p>\n"),
        ("  <!-- a -->\n\n    <!-- a -->", "  <!-- a -->\n<pre><code>&lt;!-- a --&gt;\n</code></pre>\n"),
        ("a\n<div>\nb\n</div>", "<p>a</p>\n<div>\nb\n</div>\n"),
        ("<div>\na\n</div>\n*b*", "<div>\na\n</div>\n*b*\n"),
        ("a\n<a href=\"b\">\nc", "<p>a\n<a href=\"b\">\nc</p>\n"),
    ]) }

    @Test func definitions() { check([
        ("[a]: /url \"t\"\n\n[a]", "<p><a href=\"/url\" title=\"t\">a</a></p>\n"),
        ("   [a]: \n      /url  \n           'the t'  \n\n[a]", "<p><a href=\"/url\" title=\"the t\">a</a></p>\n"),
        ("[A*b\\]]:my_(u) 't (x)'\n\n[A*b\\]]", "<p><a href=\"my_(u)\" title=\"t (x)\">A*b]</a></p>\n"),
        ("[A b]:\n<my url>\n't'\n\n[A b]", "<p><a href=\"my%20url\" title=\"t\">A b</a></p>\n"),
        ("[a]: /url '\nt\n1\n2\n'\n\n[a]", "<p><a href=\"/url\" title=\"\nt\n1\n2\n\">a</a></p>\n"),
        ("[a]: /url 't\n\nwith'\n\n[a]", "<p>[a]: /url 't</p>\n<p>with'</p>\n<p>[a]</p>\n"),
        ("[a]:\n/url\n\n[a]", "<p><a href=\"/url\">a</a></p>\n"), ("[a]:\n\n[a]", "<p>[a]:</p>\n<p>[a]</p>\n"),
        ("[a]: <>\n\n[a]", "<p><a href=\"\">a</a></p>\n"), ("[a]: <b>(c)\n\n[a]", "<p>[a]: <b>(c)</p>\n<p>[a]</p>\n"),
        ("[a]: /u\\b\\*c \"d\\\"e\\f\"\n\n[a]", "<p><a href=\"/u%5Cb*c\" title=\"d&quot;e\\f\">a</a></p>\n"),
        ("[a]\n\n[a]: url", "<p><a href=\"url\">a</a></p>\n"),
        ("[a]\n\n[a]: first\n[a]: second", "<p><a href=\"first\">a</a></p>\n"),
        ("[AB]: /url\n\n[ab]", "<p><a href=\"/url\">ab</a></p>\n"), ("[ΑΓΩ]: /φ\n\n[αγω]", "<p><a href=\"/%CF%86\">αγω</a></p>\n"),
        ("[a]: /url", ""), ("[\na\n]: /url\nb", "<p>b</p>\n"),
        ("[a]: /url \"t\" ok", "<p>[a]: /url &quot;t&quot; ok</p>\n"), ("[a]: /url\n\"t\" ok", "<p>&quot;t&quot; ok</p>\n"),
        ("    [a]: /url \"t\"\n\n[a]", "<pre><code>[a]: /url &quot;t&quot;\n</code></pre>\n<p>[a]</p>\n"),
        ("```\n[a]: /url\n```\n\n[a]", "<pre><code>[a]: /url\n</code></pre>\n<p>[a]</p>\n"),
        ("b\n[a]: /c\n\n[a]", "<p>b\n[a]: /c</p>\n<p>[a]</p>\n"),
        ("# [a]\n[a]: /url\n> b", "<h1><a href=\"/url\">a</a></h1>\n<blockquote>\n<p>b</p>\n</blockquote>\n"),
        ("[a]: /url\nb\n===\n[a]", "<h1>b</h1>\n<p><a href=\"/url\">a</a></p>\n"), ("[a]: /url\n===\n[a]", "<p>===\n<a href=\"/url\">a</a></p>\n"),
        ("[a]: /a \"a\"\n[b]: /b\n  \"b\"\n[c]: /c\n\n[a],\n[b],\n[c]", "<p><a href=\"/a\" title=\"a\">a</a>,\n<a href=\"/b\" title=\"b\">b</a>,\n<a href=\"/c\">c</a></p>\n"),
        ("[a]\n\n> [a]: /url", "<p><a href=\"/url\">a</a></p>\n<blockquote>\n</blockquote>\n"),
        ("[a]: /url\n---", "<hr />\n"),
    ]) }

    @Test func paragraphs() { check([
        ("a\n\nb", "<p>a</p>\n<p>b</p>\n"), ("a\nb\n\nc\nd", "<p>a\nb</p>\n<p>c\nd</p>\n"), ("a\n\n\nb", "<p>a</p>\n<p>b</p>\n"),
        ("  a\n b", "<p>a\nb</p>\n"), ("a\n             b\n                       c", "<p>a\nb\nc</p>\n"),
        ("   a\nb", "<p>a\nb</p>\n"), ("a     \nb     ", "<p>a<br />\nb</p>\n"),
        ("  \n\na\n  \n\n# b\n\n  ", "<p>a</p>\n<h1>b</h1>\n"), ("", ""), ("\n\n", ""),
        ("a\r\nb\r\rc\rd", "<p>a\nb</p>\n<p>c\nd</p>\n"),
    ]) }

    @Test func quotes() { check([
        ("> # a\n> b\n> c", "<blockquote>\n<h1>a</h1>\n<p>b\nc</p>\n</blockquote>\n"),
        ("># a\n>b\n> c", "<blockquote>\n<h1>a</h1>\n<p>b\nc</p>\n</blockquote>\n"),
        ("   > # a\n   > b\n > c", "<blockquote>\n<h1>a</h1>\n<p>b\nc</p>\n</blockquote>\n"),
        ("    > a", "<pre><code>&gt; a\n</code></pre>\n"),
        ("> a\nb\n> c", "<blockquote>\n<p>a\nb\nc</p>\n</blockquote>\n"),
        ("> - a\n- b", "<blockquote>\n<ul>\n<li>a</li>\n</ul>\n</blockquote>\n<ul>\n<li>b</li>\n</ul>\n"),
        (">     a\n    b", "<blockquote>\n<pre><code>a\n</code></pre>\n</blockquote>\n<pre><code>b\n</code></pre>\n"),
        ("> ```\na\n```", "<blockquote>\n<pre><code></code></pre>\n</blockquote>\n<p>a</p>\n<pre><code></code></pre>\n"),
        ("> a\n    - b", "<blockquote>\n<p>a\n- b</p>\n</blockquote>\n"),
        (">", "<blockquote>\n</blockquote>\n"), (">\n>  \n> ", "<blockquote>\n</blockquote>\n"), (">\n> a\n>  ", "<blockquote>\n<p>a</p>\n</blockquote>\n"),
        ("> a\n\n> b", "<blockquote>\n<p>a</p>\n</blockquote>\n<blockquote>\n<p>b</p>\n</blockquote>\n"),
        ("> a\n>\n> b", "<blockquote>\n<p>a</p>\n<p>b</p>\n</blockquote>\n"),
        ("a\n> b", "<p>a</p>\n<blockquote>\n<p>b</p>\n</blockquote>\n"),
        ("> a\n***\n> b", "<blockquote>\n<p>a</p>\n</blockquote>\n<hr />\n<blockquote>\n<p>b</p>\n</blockquote>\n"),
        ("> a\n\nb", "<blockquote>\n<p>a</p>\n</blockquote>\n<p>b</p>\n"), ("> a\n>\nb", "<blockquote>\n<p>a</p>\n</blockquote>\n<p>b</p>\n"),
        ("> > > a\nb", "<blockquote>\n<blockquote>\n<blockquote>\n<p>a\nb</p>\n</blockquote>\n</blockquote>\n</blockquote>\n"),
        (">>> a\n> b\n>>c", "<blockquote>\n<blockquote>\n<blockquote>\n<p>a\nb\nc</p>\n</blockquote>\n</blockquote>\n</blockquote>\n"),
        (">     a\n\n>    b", "<blockquote>\n<pre><code>a\n</code></pre>\n</blockquote>\n<blockquote>\n<p>b</p>\n</blockquote>\n"),
    ]) }

    @Test func points() { check([
        ("1.  a\n    b\n\n        c\n\n    > d", "<ol>\n<li>\n<p>a\nb</p>\n<pre><code>c\n</code></pre>\n<blockquote>\n<p>d</p>\n</blockquote>\n</li>\n</ol>\n"),
        ("- a\n\n b", "<ul>\n<li>a</li>\n</ul>\n<p>b</p>\n"), ("- a\n\n  b", "<ul>\n<li>\n<p>a</p>\n<p>b</p>\n</li>\n</ul>\n"),
        (" -    a\n\n     b", "<ul>\n<li>a</li>\n</ul>\n<pre><code> b\n</code></pre>\n"), (" -    a\n\n      b", "<ul>\n<li>\n<p>a</p>\n<p>b</p>\n</li>\n</ul>\n"),
        ("   > > 1.  a\n>>\n>>     b", "<blockquote>\n<blockquote>\n<ol>\n<li>\n<p>a</p>\n<p>b</p>\n</li>\n</ol>\n</blockquote>\n</blockquote>\n"),
        (">>- a\n>>\n  >  > b", "<blockquote>\n<blockquote>\n<ul>\n<li>a</li>\n</ul>\n<p>b</p>\n</blockquote>\n</blockquote>\n"),
        ("-a\n\n2.b", "<p>-a</p>\n<p>2.b</p>\n"), ("- a\n\n\n  b", "<ul>\n<li>\n<p>a</p>\n<p>b</p>\n</li>\n</ul>\n"),
        ("- a\n\n      b\n\n\n      c", "<ul>\n<li>\n<p>a</p>\n<pre><code>b\n\n\nc\n</code></pre>\n</li>\n</ul>\n"),
        ("123456789. ok", "<ol start=\"123456789\">\n<li>ok</li>\n</ol>\n"), ("1234567890. no", "<p>1234567890. no</p>\n"),
        ("0. ok", "<ol start=\"0\">\n<li>ok</li>\n</ol>\n"), ("003. ok", "<ol start=\"3\">\n<li>ok</li>\n</ol>\n"), ("-1. no", "<p>-1. no</p>\n"),
        ("  10.  a\n\n           b", "<ol start=\"10\">\n<li>\n<p>a</p>\n<pre><code>b\n</code></pre>\n</li>\n</ol>\n"),
        ("1.     a\n\n   b\n\n       c", "<ol>\n<li>\n<pre><code>a\n</code></pre>\n<p>b</p>\n<pre><code>c\n</code></pre>\n</li>\n</ol>\n"),
        ("1.      a\n\n   b", "<ol>\n<li>\n<pre><code> a\n</code></pre>\n<p>b</p>\n</li>\n</ol>\n"),
        ("-    a\n\n  b", "<ul>\n<li>a</li>\n</ul>\n<p>b</p>\n"),
        ("-\n  a\n-\n  ```\n  b\n  ```\n-\n      c", "<ul>\n<li>a</li>\n<li>\n<pre><code>b\n</code></pre>\n</li>\n<li>\n<pre><code>c\n</code></pre>\n</li>\n</ul>\n"),
        ("-   \n  a", "<ul>\n<li>a</li>\n</ul>\n"), ("-\n\n  a", "<ul>\n<li></li>\n</ul>\n<p>a</p>\n"),
        ("- a\n-\n- b", "<ul>\n<li>a</li>\n<li></li>\n<li>b</li>\n</ul>\n"), ("1. a\n2.\n3. b", "<ol>\n<li>a</li>\n<li></li>\n<li>b</li>\n</ol>\n"), ("*", "<ul>\n<li></li>\n</ul>\n"),
        ("a\n*\n\na\n1.", "<p>a\n*</p>\n<p>a\n1.</p>\n"),
        ("    1.  a\n\n        > b", "<pre><code>1.  a\n\n    &gt; b\n</code></pre>\n"),
        ("  1.  a\nb\n\n          c\n\n      > d", "<ol>\n<li>\n<p>a\nb</p>\n<pre><code>c\n</code></pre>\n<blockquote>\n<p>d</p>\n</blockquote>\n</li>\n</ol>\n"),
        ("> 1. > a\nb", "<blockquote>\n<ol>\n<li>\n<blockquote>\n<p>a\nb</p>\n</blockquote>\n</li>\n</ol>\n</blockquote>\n"),
        ("- a\n  - b\n    - c\n      - d", "<ul>\n<li>a\n<ul>\n<li>b\n<ul>\n<li>c\n<ul>\n<li>d</li>\n</ul>\n</li>\n</ul>\n</li>\n</ul>\n</li>\n</ul>\n"),
        ("- a\n - b\n  - c\n   - d", "<ul>\n<li>a</li>\n<li>b</li>\n<li>c</li>\n<li>d</li>\n</ul>\n"),
        ("10) a\n    - b", "<ol start=\"10\">\n<li>a\n<ul>\n<li>b</li>\n</ul>\n</li>\n</ol>\n"), ("10) a\n   - b", "<ol start=\"10\">\n<li>a</li>\n</ol>\n<ul>\n<li>b</li>\n</ul>\n"),
        ("- - a", "<ul>\n<li>\n<ul>\n<li>a</li>\n</ul>\n</li>\n</ul>\n"), ("1. - 2. a", "<ol>\n<li>\n<ul>\n<li>\n<ol start=\"2\">\n<li>a</li>\n</ol>\n</li>\n</ul>\n</li>\n</ol>\n"),
        ("- # a\n- b\n  ---\n  c", "<ul>\n<li>\n<h1>a</h1>\n</li>\n<li>\n<h2>b</h2>\nc</li>\n</ul>\n"),
    ]) }

    @Test func lists() { check([
        ("- a\n- b\n+ c", "<ul>\n<li>a</li>\n<li>b</li>\n</ul>\n<ul>\n<li>c</li>\n</ul>\n"),
        ("1. a\n2. b\n3) c", "<ol>\n<li>a</li>\n<li>b</li>\n</ol>\n<ol start=\"3\">\n<li>c</li>\n</ol>\n"),
        ("a\n- b\n- c", "<p>a</p>\n<ul>\n<li>b</li>\n<li>c</li>\n</ul>\n"),
        ("The number is\n14.  a", "<p>The number is\n14.  a</p>\n"), ("The number is\n1.  a", "<p>The number is</p>\n<ol>\n<li>a</li>\n</ol>\n"),
        ("- a\n\n- b\n\n\n- c", "<ul>\n<li>\n<p>a</p>\n</li>\n<li>\n<p>b</p>\n</li>\n<li>\n<p>c</p>\n</li>\n</ul>\n"),
        ("- a\n  - b\n    - c\n\n\n      d", "<ul>\n<li>a\n<ul>\n<li>b\n<ul>\n<li>\n<p>c</p>\n<p>d</p>\n</li>\n</ul>\n</li>\n</ul>\n</li>\n</ul>\n"),
        ("- a\n- b\n\n<!-- -->\n\n- c", "<ul>\n<li>a</li>\n<li>b</li>\n</ul>\n<!-- -->\n<ul>\n<li>c</li>\n</ul>\n"),
        ("- a\n - b\n  - c\n   - d\n    - e", "<ul>\n<li>a</li>\n<li>b</li>\n<li>c</li>\n<li>d\n- e</li>\n</ul>\n"),
        ("1. a\n\n  2. b\n\n    3. c", "<ol>\n<li>\n<p>a</p>\n</li>\n<li>\n<p>b</p>\n</li>\n</ol>\n<pre><code>3. c\n</code></pre>\n"),
        ("- a\n- b\n\n- c", "<ul>\n<li>\n<p>a</p>\n</li>\n<li>\n<p>b</p>\n</li>\n<li>\n<p>c</p>\n</li>\n</ul>\n"),
        ("* a\n*\n\n* c", "<ul>\n<li>\n<p>a</p>\n</li>\n<li></li>\n<li>\n<p>c</p>\n</li>\n</ul>\n"),
        ("- a\n- b\n\n  [r]: /u\n- d", "<ul>\n<li>\n<p>a</p>\n</li>\n<li>\n<p>b</p>\n</li>\n<li>\n<p>d</p>\n</li>\n</ul>\n"),
        ("- a\n- ```\n  b\n\n\n  ```\n- c", "<ul>\n<li>a</li>\n<li>\n<pre><code>b\n\n\n</code></pre>\n</li>\n<li>c</li>\n</ul>\n"),
        ("- a\n  - b\n\n    c\n- d", "<ul>\n<li>a\n<ul>\n<li>\n<p>b</p>\n<p>c</p>\n</li>\n</ul>\n</li>\n<li>d</li>\n</ul>\n"),
        ("* a\n  > b\n  >\n* c", "<ul>\n<li>a\n<blockquote>\n<p>b</p>\n</blockquote>\n</li>\n<li>c</li>\n</ul>\n"),
        ("- a\n  > b\n  ```\n  c\n  ```\n- d", "<ul>\n<li>a\n<blockquote>\n<p>b</p>\n</blockquote>\n<pre><code>c\n</code></pre>\n</li>\n<li>d</li>\n</ul>\n"),
        ("1. ```\n   a\n   ```\n\n   b", "<ol>\n<li>\n<pre><code>a\n</code></pre>\n<p>b</p>\n</li>\n</ol>\n"),
        ("* a\n  * b\n\n  c", "<ul>\n<li>\n<p>a</p>\n<ul>\n<li>b</li>\n</ul>\n<p>c</p>\n</li>\n</ul>\n"),
        ("- a\n  - b\n  - c\n\n- d\n  - e", "<ul>\n<li>\n<p>a</p>\n<ul>\n<li>b</li>\n<li>c</li>\n</ul>\n</li>\n<li>\n<p>d</p>\n<ul>\n<li>e</li>\n</ul>\n</li>\n</ul>\n"),
    ]) }

    @Test func tables() { check([
        ("| a | b |\n| --- | --- |\n| c | d |", "<table>\n<thead>\n<tr>\n<th>a</th>\n<th>b</th>\n</tr>\n</thead>\n<tbody>\n<tr>\n<td>c</td>\n<td>d</td>\n</tr>\n</tbody>\n</table>\n"),
        ("| a | b |\n:-: | -----------:\nc | d", "<table>\n<thead>\n<tr>\n<th align=\"center\">a</th>\n<th align=\"right\">b</th>\n</tr>\n</thead>\n<tbody>\n<tr>\n<td align=\"center\">c</td>\n<td align=\"right\">d</td>\n</tr>\n</tbody>\n</table>\n"),
        ("| f\\|o |\n| - |\n| b `\\|` a |\n| b **\\|** i |", "<table>\n<thead>\n<tr>\n<th>f|o</th>\n</tr>\n</thead>\n<tbody>\n<tr>\n<td>b <code>|</code> a</td>\n</tr>\n<tr>\n<td>b <strong>|</strong> i</td>\n</tr>\n</tbody>\n</table>\n"),
        ("| a | b |\n| - | - |\n| c | d |\n> e", "<table>\n<thead>\n<tr>\n<th>a</th>\n<th>b</th>\n</tr>\n</thead>\n<tbody>\n<tr>\n<td>c</td>\n<td>d</td>\n</tr>\n</tbody>\n</table>\n<blockquote>\n<p>e</p>\n</blockquote>\n"),
        ("| a | b |\n| - | - |\n| c |\nd\n\ne", "<table>\n<thead>\n<tr>\n<th>a</th>\n<th>b</th>\n</tr>\n</thead>\n<tbody>\n<tr>\n<td>c</td>\n<td></td>\n</tr>\n<tr>\n<td>d</td>\n<td></td>\n</tr>\n</tbody>\n</table>\n<p>e</p>\n"),
        ("| a | b |\n| --- |\n| c |", "<p>| a | b |\n| --- |\n| c |</p>\n"),
        ("| a |\n| - |\n| b | c |", "<table>\n<thead>\n<tr>\n<th>a</th>\n</tr>\n</thead>\n<tbody>\n<tr>\n<td>b</td>\n</tr>\n</tbody>\n</table>\n"),
        ("| a | b |\n| - | - |", "<table>\n<thead>\n<tr>\n<th>a</th>\n<th>b</th>\n</tr>\n</thead>\n</table>\n"),
        ("Word\n| a | b |\n| - | - |", "<p>Word</p>\n<table>\n<thead>\n<tr>\n<th>a</th>\n<th>b</th>\n</tr>\n</thead>\n</table>\n"),
        ("- | a | b |\n  | - | - |\n  | c | d |", "<ul>\n<li>\n<table>\n<thead>\n<tr>\n<th>a</th>\n<th>b</th>\n</tr>\n</thead>\n<tbody>\n<tr>\n<td>c</td>\n<td>d</td>\n</tr>\n</tbody>\n</table>\n</li>\n</ul>\n"),
        ("| a |\n\\| - |", "<p>| a |\n| - |</p>\n"),
    ]) }

    @Test func tasksAndNotes() { check([
        ("- [ ] a\n- [x] b\n- [X] c\n- [] d\n- [ ]e", "<ul>\n<li><input type=\"checkbox\" disabled=\"\" /> a</li>\n<li><input type=\"checkbox\" checked=\"\" disabled=\"\" /> b</li>\n<li><input type=\"checkbox\" checked=\"\" disabled=\"\" /> c</li>\n<li>[] d</li>\n<li>[ ]e</li>\n</ul>\n"),
        ("a[^1] b[^n] c[^1] d[^x]\n\n[^1]: One\n[^n]: Two\n\n    more", "<p>a<sup class=\"footnote-ref\"><a href=\"#fn-1\" id=\"fnref-1\">1</a></sup> b<sup class=\"footnote-ref\"><a href=\"#fn-2\" id=\"fnref-2\">2</a></sup> c<sup class=\"footnote-ref\"><a href=\"#fn-1\">1</a></sup> d[^x]</p>\n<section class=\"footnotes\">\n<ol>\n<li id=\"fn-1\">\n<p>One <a href=\"#fnref-1\" class=\"back\">↩</a></p>\n</li>\n<li id=\"fn-2\">\n<p>Two</p>\n<p>more <a href=\"#fnref-2\" class=\"back\">↩</a></p>\n</li>\n</ol>\n</section>\n"),
    ]) }

    @Test func settingsAtTheTop() {
        let s = "---\ntitle: Tea\ntags: [a]\n---\n# Hi\n"
        #expect(html(s) == "<h1>Hi</h1>\n")
        #expect(Paper(s).tops.first?.blocks.first?.kind == .settings)
        // Not settings: no key, not at the top, no end
        #expect(html("---\n\nfoo\n\n---\n") == "<hr />\n<p>foo</p>\n<hr />\n")
        #expect(html("a\n\n---\nb: c\n---") == "<p>a</p>\n<hr />\n<h2>b: c</h2>\n")
        #expect(html("---\nb: c") == "<hr />\n<p>b: c</p>\n")
    }
}
